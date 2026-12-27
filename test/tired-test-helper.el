;;; tired-test-helper.el --- Shared ERT fixtures and helpers for Tired  -*- lexical-binding: t -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is free software: you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;; This file is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU Affero General Public License for more details.

;; You should have received a copy of the GNU Affero General Public
;; License along with this file.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Shared fixtures, helpers and setup for the Tired ERT suites.
;; Every test builds its own directory tree under a temporary
;; directory, so no test depends on the state of the working tree.
;;
;; The suite splits like the library: `tired-core-test' tests the
;; listing, `tired-sections-test' the file section handlers,
;; `tired-file-ops-test' the file and shell commands, and
;; `tired-evil-test' the evil bindings.  The `test/*-test.el' glob in
;; the flake `checkPhase' loads them all.

;;; Code:

(require 'ert)

(require 'seq)

(require 'tired)

(declare-function treesit-ready-p "treesit" (language &optional quiet))

;; Keep unrelated tests free of real file notification watches and
;; pending timers.  The auto-revert tests bind this to t themselves.
(setq tired-auto-revert nil)

;; The Nix check passes the directory that holds the tree-sitter
;; grammars.  A developer machine without the Rust grammar skips the
;; Rust test instead of failing.
(let ((directory (getenv "TREESIT_EXTRA_LOAD_PATH")))
  (when (and directory (locate-library "treesit"))
    (require 'treesit)
    (setq treesit-extra-load-path
          (cons directory treesit-extra-load-path))))

(defmacro tired-test--with-fixture (&rest body)
  "Run BODY inside a fresh directory that holds test entries."
  (declare (indent 0) (debug t))
  `(let* ((root (file-name-as-directory (make-temp-file "tired-test-" t)))
          (default-directory root)
          ;; The size table is global.  Bind a private one, so a test
          ;; never sees a total that another test computed.  Batch
          ;; Emacs shows no window, so a walk needs the override and
          ;; no budget.
          (tired--size-cache (make-hash-table :test #'equal))
          (tired--size-cache-permanent (make-hash-table :test #'equal))
          (tired--size-cache-rules nil)
          ;; The session table of `tired-persistent-files' and its
          ;; compiled matcher are global too.  Empty them, so a rule
          ;; from one test reaches no walk of the next.
          (tired--persistent-file-cache (make-hash-table :test #'equal))
          (tired--persistent-file-rules :none)
          (tired--persistent-file-regexp nil)
          (tired-persistent-files nil)
          (tired--size-always t)
          (tired-persistent-directories nil)
          (tired-directory-size-budget nil)
          ;; The fixture tree fits a window, so a test that opens a
          ;; listing would expand it.  A test of that expansion binds
          ;; the option to t.
          (tired-expand-all-if-fits nil)
          ;; A deletion that waits would outlive the test, so the
          ;; suite deletes at once unless a test asks for the delay.
          (tired-delete-delay nil)
          ;; The element cache and the idle queue are global too.
          ;; Stub the two schedulers, because batch Emacs runs no idle
          ;; timer and a test flushes the queue itself.
          (tired--queue-jobs nil)
          (tired--queue-index (make-hash-table :test #'equal))
          (tired--queue-dirty nil)
          (tired--elements-cache (make-hash-table :test #'equal))
          (tired--elements-cache-permanent (make-hash-table :test #'equal))
          (tired--elements-cache-rules nil)
          (tired--magic-handler-cache (make-hash-table :test #'equal))
          (tired--magic-handler-rules :none)
          (tired--elements-always t)
          (tired-elements-budget nil))
     (cl-letf (((symbol-function 'tired--queue-schedule) #'ignore)
               ((symbol-function 'tired--queue-reprint-schedule) #'ignore))
       (unwind-protect
           (progn
             (with-temp-file (expand-file-name "alpha.txt") (insert "abc"))
             (with-temp-file (expand-file-name "beta.txt")
               (insert (make-string 40 ?x)))
             (with-temp-file (expand-file-name ".hidden") (insert "h"))
             (make-directory (expand-file-name "sub/deep") t)
             (with-temp-file (expand-file-name "sub/inner.txt")
               (insert "inner"))
             (with-temp-file (expand-file-name "sub/deep/leaf.txt")
               (insert "leaf"))
             (make-symbolic-link "alpha.txt" (expand-file-name "link"))
             ;; A directory symlink that points back at the root.  The
             ;; listing guard must not recurse through it.
             (make-symbolic-link root (expand-file-name "sub/loop"))
             ,@body)
         (dolist (buffer (buffer-list))
           (with-current-buffer buffer
             (when (and (string-prefix-p "*Tired Export " (buffer-name))
                        (string-prefix-p root (or default-directory "")))
               (kill-buffer buffer))
             (when (and (derived-mode-p 'tired-mode)
                        tired--directory
                        (string-prefix-p root tired--directory))
               (kill-buffer buffer))))
         (delete-directory root t)))))

(defun tired-test--flush-sizes ()
  "Finish every queued idle job and repaint the listing."
  (tired--queue-run)
  (tired--queue-reprint))

(defun tired-test--flush-elements ()
  "Finish every queued idle job and repaint the listing."
  (tired-test--flush-sizes))

(defun tired-test--queued-jobs (kind)
  "Return the queued idle jobs of KIND."
  (seq-filter (lambda (job) (eq kind (tired--job-kind job)))
              tired--queue-jobs))

(defvar tired-test--window-shown nil
  "When non-nil, the size gate reads the listing as shown.")

(defmacro tired-test--with-deferred-sizes (&rest body)
  "Run BODY with the size walk gated as a hidden listing gates it."
  (declare (indent 0) (debug t))
  `(let ((tired-test--window-shown nil)
         (tired--size-always nil)
         (tired-directory-size-budget 0.2))
     (cl-letf (((symbol-function 'tired--size-window-p)
                (lambda () tired-test--window-shown)))
       ,@body)))

(defun tired-test--click (type position)
  "Return a mouse click event of TYPE at buffer POSITION."
  (list type (list (selected-window) position)))

(defun tired-test--names ()
  "Return the names of the visible entries in display order."
  (mapcar #'tired-entry-name (tired--visible-entries)))

(defun tired-test--printed-name-face (name)
  "Return the `face' that the printed row of NAME shows, or nil."
  (save-excursion
    (goto-char (point-min))
    (let (found)
      (while (and (not (eobp)) (null found))
        (when (equal name
                     (ignore-errors
                       (tired-entry-name (tabulated-list-get-id))))
          (setq found (get-text-property (line-beginning-position) 'face)))
        (forward-line 1))
      found)))

(defun tired-test--printed-size (name)
  "Return the printed size cell of the row that shows NAME, or nil."
  (let ((offset 0)
        (width nil)
        (columns (append tabulated-list-format nil)))
    (while (and columns (null width))
      (if (string-prefix-p "Size" (nth 0 (car columns)))
          (setq width (nth 1 (car columns)))
        (setq offset (+ offset 1 (nth 1 (car columns))))
        (setq columns (cdr columns))))
    (when width
      (save-excursion
        (goto-char (point-min))
        (let (line)
          (while (and (not line) (not (eobp)))
            (when (equal name
                         (ignore-errors
                           (tired-entry-name (tabulated-list-get-id))))
              (setq line (buffer-substring-no-properties
                          (line-beginning-position) (line-end-position))))
            (forward-line 1))
          (when line
            (string-trim (substring line offset (+ offset width)))))))))

(defun tired-test--rendered-width (start end)
  "Return the display width of the printed line from START to END."
  (let ((position start)
        (width 0))
    (while (< position end)
      (let* ((display (get-text-property position 'display))
             (next (or (next-single-property-change position 'display
                                                   nil end)
                       end)))
        (cond
         ((and (consp display) (eq (car display) 'space))
          (setq width (or (plist-get (cdr display) :align-to) width)))
         ((stringp display)
          (setq width (+ width (string-width display))))
         (t
          (setq width (+ width (- next position)))))
        (setq position next)))
    width))

(defun tired-test--header-string ()
  "Return the header line of the current listing as one string."
  (or (seq-find (lambda (string)
                  (and (stringp string)
                       (> (length string) 0)
                       (text-property-not-all
                        0 (length string) 'tabulated-list-column-name
                        nil string)))
                (flatten-list header-line-format))
      ""))

(defun tired-test--click-header (label)
  "Run the header click command of the column named LABEL."
  (let* ((string (tired-test--header-string))
         (position (string-match (regexp-quote label) string))
         (map (and position (get-text-property position 'keymap string))))
    (unless (keymapp map)
      (error "No header key map on %s" label))
    (call-interactively (lookup-key map [header-line mouse-1]))))

(defun tired-test--goto (name &optional occurrence)
  "Move point to the line of NAME, picking OCCURRENCE when several match."
  (goto-char (point-min))
  (let ((left (or occurrence 1))
        (found nil))
    (while (and (not found) (not (eobp)))
      (let ((entry (tired--row-at-point)))
        (if (and (tired-entry-p entry)
                 (equal (tired-entry-name entry) name)
                 (zerop (setq left (1- left))))
            (setq found t)
          (forward-line 1))))
    (unless found
      (error "Entry not listed: %s" name))))

(defun tired-test--row-occurrence (position)
  "Return which printed row of its name POSITION stands on."
  (save-excursion
    (goto-char position)
    (let ((name (tired-entry-name (tired--row-at-point)))
          (limit (line-beginning-position))
          (count 0))
      (goto-char (point-min))
      (while (< (point) limit)
        (let ((entry (tired--row-at-point)))
          (when (and (tired-entry-p entry)
                     (equal (tired-entry-name entry) name))
            (setq count (1+ count))))
        (forward-line 1))
      (1+ count))))

(defun tired-test--line-start (name)
  "Return the start of the line whose entry is NAME."
  (save-excursion
    (tired-test--goto name)
    (point)))

(defun tired-test--edit-name (name new)
  "Replace the editable name NAME with NEW in the current listing."
  (tired-test--goto name)
  (let ((region (tired--rename-region)))
    (unless region
      (error "No editable name on %s" name))
    (delete-region (car region) (cdr region))
    (goto-char (car region))
    (insert new)))

(defun tired-test--goto-section (label)
  "Move point to the section row whose label is LABEL."
  (goto-char (point-min))
  (let ((found nil))
    (while (and (not found) (not (eobp)))
      (let ((row (tired--row-at-point)))
        (if (and (tired-section-p row)
                 (equal (tired-section-label row) label))
            (setq found t)
          (forward-line 1))))
    (unless found
      (error "Section not listed: %s" label))))

(defun tired-test--sections ()
  "Return (LABEL . DEPTH) conses for the section rows in the listing."
  (delq nil
        (mapcar (lambda (row)
                  (let ((entry (car row)))
                    (when (tired-section-p entry)
                      (cons (tired-section-label entry) (cdr row)))))
                (tired--display-rows t))))

(defmacro tired-test--write (name content)
  "Write the file NAME with CONTENT inside `root'."
  (declare (indent 1) (debug t))
  `(with-temp-file (expand-file-name ,name root)
     (insert ,content)))

(defun tired-test--overlay-count (property)
  "Return the number of overlays in the buffer that carry PROPERTY."
  (length (seq-filter (lambda (overlay)
                        (overlay-get overlay property))
                      (overlays-in (point-min) (point-max)))))

(defun tired-test--entry (name)
  "Return the listed entry called NAME, or nil."
  (when-let* ((row (seq-find (lambda (row)
                               (equal (tired-entry-name
                                       (tired-sort-row-entry row))
                                      name))
                             (tired--sorted-directory-rows
                              tired--directory nil))))
    (tired-sort-row-entry row)))

(defmacro tired-test--with-trash (&rest body)
  "Run BODY with a private trash directory and empty undo and redo stacks."
  (declare (indent 0) (debug t))
  `(let ((tired-trash-directory
          (file-name-as-directory (make-temp-file "tired-test-trash-" t)))
         (tired-undo-push-functions nil)
         (tired--undo-actions nil)
         (tired--redo-actions nil)
         (tired--trash-counter 0))
     (unwind-protect
         (progn ,@body)
       (delete-directory tired-trash-directory t))))

(defun tired-test--trash-entries ()
  "Return the names inside `tired-trash-directory'."
  (directory-files tired-trash-directory nil "\\`[^.]"))

(defmacro tired-test--with-delete-timers (&rest body)
  "Run BODY with a stubbed deletion scheduler."
  (declare (indent 0) (debug t))
  `(let ((timer (run-at-time 100 nil #'ignore))
         (scheduled nil)
         (cancelled nil))
     (unwind-protect
         (cl-letf (((symbol-function 'run-at-time)
                    (lambda (delay _repeat function &rest arguments)
                      (push (list delay function arguments) scheduled)
                      timer))
                   ((symbol-function 'cancel-timer)
                    (lambda (value)
                      (push value cancelled))))
           ,@body)
       (cancel-timer timer))))

(defun tired-test--delete-countdowns (scheduled)
  "Return the deletion countdowns of SCHEDULED, in call order."
  (seq-filter (lambda (call) (eq (nth 1 call) #'tired--delete-flagged))
              (reverse scheduled)))

(defun tired-test--contents (path)
  "Return the text inside PATH."
  (with-temp-buffer
    (insert-file-contents path)
    (buffer-string)))

(defmacro tired-test--with-messages (&rest body)
  "Run BODY and return the lines that it prints, in order."
  (declare (indent 0) (debug t))
  `(let ((lines nil))
     (cl-letf (((symbol-function 'message)
                (lambda (format-string &rest arguments)
                  (push (apply #'format-message format-string arguments) lines)
                  format-string)))
       ,@body)
     (nreverse lines)))

(defmacro tired-test--with-other-window (directory &rest body)
  "Show DIRECTORY in another window and run BODY."
  (declare (indent 1) (debug t))
  (let ((window (make-symbol "window"))
        (other (make-symbol "other")))
    `(let* ((,window (selected-window))
            (,other (split-window)))
       (unwind-protect
           (progn
             (set-window-buffer ,other (tired-noselect ,directory))
             (select-window ,window)
             ,@body)
         (delete-window ,other)))))

(defun tired-test--shell-run (command)
  "Run `tired-do-shell-command' with COMMAND and report what it did."
  (let ((lines nil)
        (refreshes 0))
    (cl-letf (((symbol-function 'shell-command)
               (lambda (line &optional _buffer _error) (push line lines)))
              ((symbol-function 'tired-refresh)
               (lambda (&rest _) (setq refreshes (1+ refreshes)))))
      (tired-do-shell-command command))
    (cons (nreverse lines) refreshes)))

(defun tired-test--shell-mark-fills (command text)
  "Return COMMAND with each substitution mark replaced by TEXT."
  (tired--shell-fill-marks command text))

(defun tired-test--cell-face (entry)
  "Return the face of the name column of ENTRY."
  (get-text-property 0 'face (tired--name-cell entry)))

(defun tired-test--mark-row-range (first last)
  "Activate a region that covers the rows FIRST through LAST."
  (transient-mark-mode 1)
  (tired-test--goto first)
  (beginning-of-line)
  (push-mark (point) t t)
  (tired-test--goto last)
  (beginning-of-line))

(defun tired-test--target-names ()
  "Return the names of the current targets."
  (mapcar #'tired-entry-name (tired--selection-targets)))

(defun tired-test--tar-put (header start text)
  "Fill the tar HEADER from START with TEXT, and return HEADER."
  (let ((index 0))
    (while (< index (length text))
      (aset header (+ start index) (aref text index))
      (setq index (1+ index))))
  header)

(defun tired-test--tar-header (name size type &optional link prefix)
  "Return a 512-byte tar header for NAME, SIZE, TYPE, LINK and PREFIX."
  (let ((header (make-string 512 ?\0)))
    (tired-test--tar-put header 0 name)
    (tired-test--tar-put header 100 "0000644\0")
    (tired-test--tar-put header 108 "0000000\0")
    (tired-test--tar-put header 116 "0000000\0")
    (tired-test--tar-put header 124 (format "%011o\0" size))
    (tired-test--tar-put header 136 "00000000000\0")
    (tired-test--tar-put header 148 "        ")
    (aset header 156 type)
    (when link (tired-test--tar-put header 157 link))
    (tired-test--tar-put header 257 "ustar\0")
    (tired-test--tar-put header 263 "00")
    (tired-test--tar-put header 265 "tester")
    (tired-test--tar-put header 297 "tester")
    (when prefix (tired-test--tar-put header 345 prefix))
    header))

(defun tired-test--tar-member (name content &optional type link)
  "Return a tar member for NAME and CONTENT, with TYPE and LINK."
  (let ((type (or type ?0))
        (content (or content ""))
        (padded (* 512 (/ (+ (length content) 511) 512))))
    (concat (tired-test--tar-header name (length content) type link)
            content
            (make-string (- padded (length content)) ?\0))))

(defun tired-test--tar-bytes (&rest members)
  "Return the bytes of a tar archive that holds MEMBERS."
  (concat (mapconcat (lambda (member)
                       (apply #'tired-test--tar-member member))
                     members "")
          (make-string 1024 ?\0)))

(defun tired-test--tar-write-to (archive &rest members)
  "Write a tar archive at ARCHIVE from MEMBERS."
  (let ((plain (concat archive ".plain.tar")))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert (apply #'tired-test--tar-bytes members))
      (write-region (point-min) (point-max) plain))
    (if (string-suffix-p ".tar" archive)
        (rename-file plain archive)
      (let ((program (if (string-suffix-p ".gz" archive) "gzip" "zstd")))
        (with-temp-buffer
          (set-buffer-multibyte nil)
          (call-process program nil t nil "-c" plain)
          ;; Write the compressed bytes as they are, so the jka-compr
          ;; handler does not compress the archive a second time.
          (let ((file-name-handler-alist nil)
                (coding-system-for-write 'no-conversion))
            (write-region (point-min) (point-max) archive)))
        (delete-file plain)))))

(defmacro tired-test--tar-write (name &rest members)
  "Write a tar archive called NAME inside `root' from MEMBERS."
  (declare (indent 1) (debug t))
  `(tired-test--tar-write-to (expand-file-name ,name root) ,@members))

(defun tired-test--pax-record (key value)
  "Return one pax extended header record for KEY and VALUE."
  (let* ((body (concat " " key "=" value "\n"))
         (length (+ (length body) 1)))
    (while (/= length (+ (length body) (length (number-to-string length))))
      (setq length (+ (length body) (length (number-to-string length)))))
    (concat (number-to-string length) body)))

;;; ELF

(defun tired-test--elf-put (string offset value size endian)
  "Write bytes into STRING at OFFSET from VALUE with SIZE and ENDIAN."
  (dotimes (index size)
    (aset string (+ offset (if (eq endian 'little) index (- size index 1)))
          (logand (ash value (* -8 index)) #xff))))

(defun tired-test--elf-content (&rest args)
  "Return ELF bytes from ARGS.
ARGS accepts :sections, a list of section plists that leaves out the
null and name table sections; :class, 32 or 64; :endian, `little' or
`big'; and :extended, non-nil for extended section numbering."
  (let* ((class (or (plist-get args :class) 64))
         (endian (or (plist-get args :endian) 'little))
         (wide (= class 64))
         (little (eq endian 'little))
         (header-length (if wide 64 52))
         (entry-length (if wide 64 40))
         (user (plist-get args :sections))
         (extended (plist-get args :extended))
         (count (+ 2 (length user)))
         (shstrndx (1- count))
         (names (unibyte-string 0))
         (name-indices (list 0)))
    (dolist (section user)
      (let ((name (or (plist-get section :name) "")))
        (if (string-empty-p name)
            (push 0 name-indices)
          (push (length names) name-indices)
          (setq names (concat names name (unibyte-string 0))))))
    (push (length names) name-indices)
    (setq names (concat names ".shstrtab" (unibyte-string 0))
          name-indices (nreverse name-indices))
    (let* ((shoff header-length)
           (names-offset (+ shoff (* count entry-length)))
           (sections
            (append
             (list (list :name "" :type 0 :flags 0
                         :size (if extended count 0)
                         :link (if extended shstrndx 0)))
             user
             (list (list :name ".shstrtab" :type 3 :flags 0
                         :offset names-offset :size (length names)))))
           (content (make-string (+ names-offset (length names)) ?\0))
           (offset shoff)
           (indices name-indices))
      (dotimes (i 4)
        (aset content i (aref "\177ELF" i)))
      (aset content 4 (if wide 2 1))
      (aset content 5 (if little 1 2))
      (aset content 6 1)
      (tired-test--elf-put content 16 2 2 endian)
      (tired-test--elf-put content 18 62 2 endian)
      (tired-test--elf-put content 20 1 4 endian)
      (if wide
          (progn
            (tired-test--elf-put content #x28 shoff 8 endian)
            (tired-test--elf-put content #x34 header-length 2 endian)
            (tired-test--elf-put content #x3a entry-length 2 endian)
            (tired-test--elf-put content #x3c (if extended 0 count) 2 endian)
            (tired-test--elf-put content #x3e
                                 (if extended #xffff shstrndx) 2 endian))
        (tired-test--elf-put content #x20 shoff 4 endian)
        (tired-test--elf-put content #x28 header-length 2 endian)
        (tired-test--elf-put content #x2e entry-length 2 endian)
        (tired-test--elf-put content #x30 (if extended 0 count) 2 endian)
        (tired-test--elf-put content #x32
                             (if extended #xffff shstrndx) 2 endian))
      (dolist (section sections)
        (let ((name-index (car indices))
              (type (or (plist-get section :type) 0))
              (flags (or (plist-get section :flags) 0))
              (address (or (plist-get section :address) 0))
              (section-offset (or (plist-get section :offset) 0))
              (size (or (plist-get section :size) 0))
              (link (or (plist-get section :link) 0))
              (info (or (plist-get section :info) 0))
              (align (or (plist-get section :align) 0))
              (entsize (or (plist-get section :entsize) 0)))
          (if wide
              (progn
                (tired-test--elf-put content offset name-index 4 endian)
                (tired-test--elf-put content (+ offset 4) type 4 endian)
                (tired-test--elf-put content (+ offset 8) flags 8 endian)
                (tired-test--elf-put content (+ offset 16) address 8 endian)
                (tired-test--elf-put content (+ offset 24) section-offset 8
                                     endian)
                (tired-test--elf-put content (+ offset 32) size 8 endian)
                (tired-test--elf-put content (+ offset 40) link 4 endian)
                (tired-test--elf-put content (+ offset 44) info 4 endian)
                (tired-test--elf-put content (+ offset 48) align 8 endian)
                (tired-test--elf-put content (+ offset 56) entsize 8 endian))
            (tired-test--elf-put content offset name-index 4 endian)
            (tired-test--elf-put content (+ offset 4) type 4 endian)
            (tired-test--elf-put content (+ offset 8) flags 4 endian)
            (tired-test--elf-put content (+ offset 12) address 4 endian)
            (tired-test--elf-put content (+ offset 16) section-offset 4 endian)
            (tired-test--elf-put content (+ offset 20) size 4 endian)
            (tired-test--elf-put content (+ offset 24) link 4 endian)
            (tired-test--elf-put content (+ offset 28) info 4 endian)
            (tired-test--elf-put content (+ offset 32) align 4 endian)
            (tired-test--elf-put content (+ offset 36) entsize 4 endian))
          (setq indices (cdr indices)
                offset (+ offset entry-length))))
      (dotimes (i (length names))
        (aset content (+ names-offset i) (aref names i)))
      content)))

(defmacro tired-test--elf-write (name &rest args)
  "Write ELF NAME inside `root' from ARGS."
  (declare (indent 1) (debug t))
  `(tired-test--write-bytes ,name (tired-test--elf-content ,@args)))

;;; WebAssembly

(defun tired-test--wasm-uleb (value)
  "Return VALUE encoded as an unsigned LEB128 byte string."
  (let (bytes)
    (while (>= value 128)
      (push (logior 128 (logand value 127)) bytes)
      (setq value (ash value -7)))
    (push value bytes)
    (apply #'unibyte-string (nreverse bytes))))

(defun tired-test--wasm-content (&rest sections)
  "Return WebAssembly bytes from SECTIONS.
Each section is a plist with :id and an optional :payload string.
A :name adds the name prefix of a custom section, and :count prepends
the ULEB vector count of the payload."
  (apply #'concat
         (unibyte-string 0 ?a ?s ?m 1 0 0 0)
         (mapcar
          (lambda (section)
            (let ((payload (or (plist-get section :payload) ""))
                  (name (plist-get section :name))
                  (count (plist-get section :count)))
              (when name
                (setq payload
                      (concat (tired-test--wasm-uleb (length name))
                              name payload)))
              (when count
                (setq payload
                      (concat (tired-test--wasm-uleb count) payload)))
              (concat (unibyte-string (plist-get section :id))
                      (tired-test--wasm-uleb (length payload))
                      payload)))
          sections)))

(defmacro tired-test--wasm-write (name &rest sections)
  "Write WebAssembly NAME inside `root' from SECTIONS."
  (declare (indent 1) (debug t))
  `(tired-test--write-bytes ,name (tired-test--wasm-content ,@sections)))

;;; PMTiles

(defun tired-test--pmtiles-le64 (value)
  "Return VALUE as eight little-endian bytes."
  (let (bytes)
    (dotimes (_ 8)
      (push (logand value #xff) bytes)
      (setq value (ash value -8)))
    (nreverse bytes)))

(defun tired-test--pmtiles-content (metadata &optional compression offset)
  "Return a PMTiles archive with METADATA, COMPRESSION and OFFSET."
  (let* ((compression (or compression 1))
         (offset (or offset 127))
         (header (make-vector 127 0))
         (meta-offset (tired-test--pmtiles-le64 offset))
         (meta-length (tired-test--pmtiles-le64 (length metadata))))
    (dotimes (index 7)
      (aset header index (aref "PMTiles" index)))
    (aset header 7 3)
    (dotimes (index 8)
      (aset header (+ 24 index) (nth index meta-offset))
      (aset header (+ 32 index) (nth index meta-length)))
    (aset header 97 compression)
    (apply #'unibyte-string
           (append (seq-into header 'list)
                   (make-list (- offset 127) 0)
                   (string-to-list metadata)))))

(defmacro tired-test--pmtiles-write (name metadata &optional compression offset)
  "Write PMTiles NAME with METADATA, COMPRESSION and OFFSET under `root'."
  (declare (indent 2) (debug t))
  `(tired-test--write-bytes ,name
     (tired-test--pmtiles-content
      (encode-coding-string ,metadata 'utf-8)
      ,compression ,offset)))

;;; Parquet

(defun tired-test--leb128 (value)
  "Return VALUE as a list of unsigned LEB128 bytes."
  (let (bytes)
    (while (> value 127)
      (push (logior 128 (logand value 127)) bytes)
      (setq value (ash value -7)))
    (nreverse (push value bytes))))

(defun tired-test--zigzag (value)
  "Return VALUE as a list of zigzag-encoded LEB128 bytes."
  (tired-test--leb128 (if (>= value 0)
                          (ash value 1)
                        (1- (ash (- value) 1)))))

(defun tired-test--thrift-header (previous field type)
  "Return, after PREVIOUS, the field header of FIELD with TYPE."
  (let ((delta (- field previous)))
    (if (and (> delta 0) (< delta 16))
        (list (logior (ash delta 4) type))
      (append (list type) (tired-test--zigzag field)))))

(defun tired-test--thrift-int (previous field value &optional type)
  "Return the compact integer after PREVIOUS for FIELD and VALUE with TYPE."
  (append (tired-test--thrift-header previous field (or type 5))
          (tired-test--zigzag value)))

(defun tired-test--thrift-string (previous field text)
  "Return, after PREVIOUS, the binary field FIELD with TEXT."
  (append (tired-test--thrift-header previous field 8)
          (tired-test--leb128 (length text))
          (string-to-list text)))

(defun tired-test--thrift-list-header (count element)
  "Return the header of a Thrift list of COUNT values of ELEMENT."
  (if (< count 15)
      (list (logior (ash count 4) element))
    (append (list (logior (ash 15 4) element))
            (tired-test--leb128 count))))

(defun tired-test--parquet-logical (tag)
  "Return the bytes of a `LogicalType' union that names TAG."
  (append (tired-test--thrift-header 0 tag 12) (list 0 0)))

(defun tired-test--parquet-element (name &rest args)
  "Return a Thrift `SchemaElement' for NAME with ARGS."
  (let ((fields (list (cons 1 (plist-get args :type))
                      (cons 3 (plist-get args :repetition))
                      (cons 4 name)
                      (cons 5 (plist-get args :children))
                      (cons 6 (plist-get args :converted))
                      (cons 7 (plist-get args :scale))
                      (cons 8 (plist-get args :precision))
                      (cons 9 (plist-get args :field-id))
                      (cons 10 (plist-get args :logical))))
        (previous 0)
        bytes)
    (dolist (field fields)
      (when (cdr field)
        (setq bytes (append bytes
                            (pcase (car field)
                              ;; A union takes a struct field, and the
                              ;; member below it an empty payload.
                              (10 (append (tired-test--thrift-header
                                           previous (car field) 12)
                                          (tired-test--parquet-logical
                                           (cdr field))))
                              (4 (tired-test--thrift-string
                                  previous (car field) (cdr field)))
                              (_ (tired-test--thrift-int
                                  previous (car field) (cdr field)))))
              previous (car field))))
    (append bytes (list 0))))

(defun tired-test--parquet-footer (&optional rows &rest args)
  "Return a Thrift `FileMetaData' footer for ROWS with ARGS."
  (let* ((version (or (plist-get args :version) 1))
         (groups (or (plist-get args :row-groups) 1))
         (schema (or (plist-get args :schema)
                     (list (tired-test--parquet-element "x")))))
    (apply #'unibyte-string
           (append
            (tired-test--thrift-int 0 1 version)   ; field 1, version
            (tired-test--thrift-header 1 2 9)      ; field 2, schema
            (tired-test--thrift-list-header (length schema) 12)
            (apply #'append schema)
            (tired-test--thrift-int 2 3 (or rows 42) 6)  ; field 3, rows
            (tired-test--thrift-header 3 4 9)      ; field 4, row groups
            (tired-test--thrift-list-header groups 12)
            ;; Every row group stays empty: a reader that walks them
            ;; reads one STOP byte each, and nothing else needs to
            ;; exist below them.
            (make-list groups 0)
            (list 0)))))

(defun tired-test--parquet-content (footer &optional tail-magic)
  "Return a Parquet file body with FOOTER and TAIL-MAGIC."
  (let ((length (length footer)))
    (concat "PAR1" footer
            (unibyte-string (logand length #xff)
                            (logand (ash length -8) #xff) 0 0)
            (or tail-magic "PAR1"))))

(defmacro tired-test--parquet-write (name schema &rest args)
  "Write Parquet NAME under `root' with SCHEMA and ARGS."
  (declare (indent 2) (debug t))
  `(tired-test--write-bytes ,name
     (tired-test--parquet-content
      (apply #'tired-test--parquet-footer
             (plist-get (list ,@args) :rows)
             :schema ,schema
             (list ,@args)))))

(defmacro tired-test--write-bytes (name content)
  "Write NAME with CONTENT, a unibyte string, inside `root'."
  (declare (indent 1) (debug t))
  `(let ((coding-system-for-write 'no-conversion))
     (with-temp-file (expand-file-name ,name root)
       (set-buffer-multibyte nil)
       (insert ,content))))

(provide 'tired-test-helper)

(provide 'tired-test-helper)

;;; tired-test-helper.el ends here
