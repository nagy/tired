;;; tired-elements.el --- Element counts for Tired rows  -*- lexical-binding: t -*-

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

;; The Elements column counts the items that a listing row holds.
;; A redraw prints the count that `tired--elements-cache' holds and
;; queues the rest, so a redraw reads no file.  One global idle queue
;; runs one dissector per path in small steps, and
;; `tired-elements-functions' holds the dissectors, so a user extends
;; the column with `add-hook'.
;;
;; Design notes for a change in this file:
;;
;; - A cached count keys on the path, the modification time, the size and
;;   the hook value, and `tired-elements-cache-ttl' drops an entry that
;;   no buffer read inside that window.  The path reaches
;;   `tired--path-key', the one identity that `tired-core' holds, so a
;;   count and a size memo of one file meet under one key.  A cached nil
;;   count is a hit, not a miss: an unreadable file and a file without a
;;   dissector both store nil.  One entry is a `tired--elements-record',
;;   never a positional list, because a redraw mutates its access time
;;   while every field around it must stay put.
;; - A dissector returns nil, an integer or a job, and the library wraps
;;   a job in the `elements' kind of the shared queue, so one queue
;;   serves sizes and counts.  A dissector that hands its own job over
;;   costs one extra step, because the next pass advances the new one.
;; - The prune drops a count that another hook value produced and
;;   returns non-nil, so a refresh queues those rows again.  A path that
;;   `tired-persistent-directories' matches keeps its count in
;;   `tired--elements-cache-permanent'.
;; - A listing that no window shows queues nothing and sets
;;   `tired--elements-deferred', so the next display walks the counts.
;; - One option bounds every dissector that holds a whole file in one
;;   step: `tired-elements-sync-limit'.  The JSON parser, the Parquet
;;   footer and the section fallback all read it.
;; - The JSON dissector parses with `json-parse-buffer' in one C call.
;;   Do not write a byte-at-a-time JSON scanner: one 21 MB index file
;;   cost 20 s of Elisp scanning.  It reads arrays as vectors and objects
;;   as hash tables, because `length' of a scalar root reads the
;;   characters of a JSON string.  `json-parse-buffer' reads null and
;;   false as a symbol, so a nil value names no container and an empty
;;   container keeps its zero.
;; - `tired--csv-scan' feeds one byte back to itself when a closing quote
;;   ends a field, so it drops its index only on `:consumed'.  A quote
;;   opens a field at a record start or after a comma alone, and a
;;   comment record ignores every quote up to its newline.
;; - `tired--markdown-scan' keeps the partial last line in its state, and
;;   a fence, a string and an escape all carry over a chunk boundary.  It
;;   copies `(match-end 0)' into its own binding before it calls a
;;   function, because that function runs its own regexp match.
;; - The Parquet footer holds `num_rows' before `row_groups', so
;;   `tired--parquet-count' of `tired-parquet' stops at field 3.  A footer
;;   larger than one chunk grows its buffer and parses again from the
;;   start, so the Thrift reader needs no resumable state.  The tail magic
;;   `PARE' marks an encrypted footer that the dissector refuses.
;; - A range read passes BEG first and END second.
;;   `tired--elements-read-range' wraps the call.
;; - A PMTiles archive counts its vector layers by reading the 127-byte
;;   header and the metadata range alone.  A dedicated dissector avoids
;;   the whole-file size gate of the section fallback, which would reject
;;   a 503 MB archive that costs a few hundred bytes to read.  A
;;   recognized `.pmtiles' path returns a job even when its metadata has
;;   no layers, so the hook stops and the section fallback does not parse
;;   the archive again.
;; - The count follows the section tree: the first section or heading
;;   sets the top level, so the number equals the rows that print at
;;   depth zero.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'seq)
(require 'subr-x)

(require 'tired-core)
(require 'tired-parquet)
(require 'tired-pmtiles)

(defcustom tired-elements-functions
  '(tired-elements-directory
    tired-elements-json
    tired-elements-markdown
    tired-elements-csv
    tired-elements-parquet
    tired-elements-pmtiles
    tired-elements-sections)
  "Abnormal hook that counts the elements of one path."
  :type 'hook
  :group 'tired)

(defcustom tired-elements-budget 0.02
  "Seconds that one idle pass spends on one element count job."
  :type '(choice (number :tag "Seconds") (const :tag "No budget" nil))
  :group 'tired)

(defcustom tired-elements-lookahead 100
  "Number of rows below each window to queue for an element count."
  :type '(integer 0 *)
  :group 'tired)

(defcustom tired-elements-chunk-size 65536
  "Target number of bytes that one step reads from a file."
  :type '(integer 1 *)
  :group 'tired)

(defcustom tired-elements-sync-limit (* 100 1024 1024)
  "Largest input, in bytes, that a dissector holds at once."
  :type '(integer 0 *)
  :group 'tired)

(defcustom tired-elements-cache-ttl 60
  "Seconds that a cached element count survives without a read."
  :type '(choice (number :tag "Seconds") (const :tag "Never" nil))
  :group 'tired)

(cl-defstruct (tired--elements-job (:constructor tired--elements-job-create))
  "One incremental read for the element count of one path."
  path
  stamp
  hooks
  step
  state
  count
  offset
  size)

(cl-defstruct (tired--elements-record (:constructor tired--elements-record-create))
  "One cached element count."
  stamp
  hooks
  accessed
  count)

(defvar tired--elements-cache (make-hash-table :test #'equal)
  "Global table of element counts.")

(defvar tired--elements-cache-permanent (make-hash-table :test #'equal)
  "Table of element counts for `tired-persistent-directories'.")

(defvar tired--elements-cache-rules nil
  "Value of `tired-persistent-directories' that the table holds.")

(defconst tired--elements-missing (make-symbol "tired--elements-missing")
  "Value that marks a path with no entry in `tired--elements-cache'.")

(defvar tired--elements-always nil
  "When non-nil, queue element counts even without a window.")

(defun tired--elements-stamp (entry)
  "Return the `(MTIME SIZE)' stamp of ENTRY, or nil."
  (declare (side-effect-free t))
  (let ((path (tired-entry-path entry)))
    (if (file-remote-p path)
        nil
      (if (eq (tired-entry-type entry) 'symlink)
          (let ((attributes (file-attributes path)))
            (when attributes
              (list (float-time (file-attribute-modification-time attributes))
                    (file-attribute-size attributes))))
        (list (tired-entry-mtime entry)
              (tired-entry-size entry))))))

(defun tired--elements-hit (table key stamp)
  "Return the entry of TABLE for KEY under STAMP, or nil."
  (let ((hit (gethash key table tired--elements-missing)))
    (when (and (not (eq hit tired--elements-missing))
               (equal (tired--elements-record-stamp hit) stamp)
               (equal (tired--elements-record-hooks hit)
                      tired-elements-functions))
      (setf (tired--elements-record-accessed hit) (float-time))
      hit)))

(defun tired--elements-entry (key stamp)
  "Return the cache entry for KEY under STAMP, or nil."
  (or (tired--elements-hit tired--elements-cache-permanent key stamp)
      (tired--elements-hit tired--elements-cache key stamp)))

(defun tired--elements-value (row)
  "Return the element count that ROW shows, or nil."
  (when (tired-entry-p row)
    (when-let* ((stamp (tired--elements-stamp row))
                (hit (tired--elements-entry
                      (tired--path-key (tired-entry-path row))
                      stamp)))
      (tired--elements-record-count hit))))

(defun tired--elements-enqueue (row)
  "Queue ROW for a count unless a fresh count or a job holds it."
  (let ((path (tired--path-key (tired-entry-path row)))
        (stamp (tired--elements-stamp row)))
    (when stamp
      (let ((job (tired--queue-job 'elements path)))
        (cond
         ((tired--elements-entry path stamp) nil)
         (job
          (tired--queue-adopt job (current-buffer)))
         (t
          (tired--queue-enqueue
           (tired--job-create
            :kind 'elements
            :key path
            :step #'tired--elements-advance
            :finish #'tired--elements-finish
            :budget tired-elements-budget
            :owners (list (current-buffer))
            :data (tired--elements-job-create
                   :path path
                   :stamp stamp
                   :size (nth 1 stamp)
                   :offset 0
                   :step #'tired--elements-dispatch)))))))))

(defun tired--elements-lookahead-end (position)
  "Return the buffer position below POSITION after the lookahead rows."
  (save-excursion
    (goto-char position)
    (forward-line tired-elements-lookahead)
    (point)))

(defun tired--elements-shown-rows ()
  "Return the rows that the windows of the listing show."
  (let (rows)
    (dolist (window (get-buffer-window-list (current-buffer) nil t))
      (dolist (row (tired--rows-between
                    (window-start window)
                    (tired--elements-lookahead-end
                     (or (window-end window t) (point-max)))))
        (unless (memq row rows)
          (push row rows))))
    (nreverse rows)))

(defun tired--elements-queue ()
  "Queue the rows that a window shows for an element count."
  (cond
   ((get-buffer-window-list (current-buffer) nil t)
    (setq tired--elements-deferred nil)
    (dolist (row (reverse (tired--elements-shown-rows)))
      (when (tired-entry-p row)
        (tired--elements-enqueue row))))
   (tired--elements-always
    (dolist (cell (reverse (tired--visible-rows)))
      (let ((row (car cell)))
        (when (tired-entry-p row)
          (tired--elements-enqueue row)))))
   (t (setq tired--elements-deferred t))))

(defun tired--elements-queue-job-p (job)
  "Return non-nil when JOB counts an element of a file."
  (declare (pure t) (side-effect-free t))
  (eq (tired--job-kind job) 'elements))

(defun tired--elements-advance (job)
  "Advance JOB by one step, inside the buffer of the first owner."
  (let* ((data (tired--job-data job))
         (buffer (car (tired--job-owners job))))
    (condition-case err
        (if (buffer-live-p buffer)
            (with-current-buffer buffer
              (funcall (tired--elements-job-step data) data))
          (funcall (tired--elements-job-step data) data))
      (error
       (display-warning
        'tired
        (format "Element dissector failed on %s: %s"
                (abbreviate-file-name (tired--elements-job-path data))
                (error-message-string err))
        :warning)
       (setf (tired--elements-job-count data) nil)
       :done))))

(defun tired--elements-dispatch (job)
  "Run `tired-elements-functions' for the path of JOB."
  (setf (tired--elements-job-hooks job)
        (copy-sequence tired-elements-functions))
  (let ((result (run-hook-with-args-until-success
                 'tired-elements-functions
                 (tired--elements-job-path job))))
    (cond
     ((integerp result)
      (setf (tired--elements-job-count job) result)
      :done)
     ((and (tired--elements-job-p result)
           (functionp (tired--elements-job-step result))
           (not (eq (tired--elements-job-step result)
                    #'tired--elements-dispatch)))
      (setf (tired--elements-job-step job)
            (tired--elements-job-step result)
            (tired--elements-job-state job)
            (tired--elements-job-state result))
      :more)
     (t (setf (tired--elements-job-count job) nil)
        :done))))

(defun tired--elements-finish (job)
  "Store the count of JOB and mark its buffers for a repaint."
  (let* ((data (tired--job-data job))
         (path (tired--elements-job-path data)))
    (puthash path
             (tired--elements-record-create
              :stamp (tired--elements-job-stamp data)
              :hooks (tired--elements-job-hooks data)
              :accessed (float-time)
              :count (tired--elements-job-count data))
             (if (tired--persistent-p path)
                 tired--elements-cache-permanent
               tired--elements-cache))
    (tired--queue-mark-dirty (tired--job-owners job))))

(defun tired--elements-prune ()
  "Drop the cached counts that a refresh invalidated."
  (let ((hooks (copy-sequence tired-elements-functions))
        (dropped nil))
    (unless (equal tired--elements-cache-rules tired-persistent-directories)
      (setq tired--elements-cache-rules
            (copy-sequence tired-persistent-directories))
      (when (> (hash-table-count tired--elements-cache-permanent) 0)
        (setq dropped t))
      (clrhash tired--elements-cache-permanent))
    (let (stale)
      (maphash (lambda (key entry)
                 (when (or (not (equal (tired--elements-record-hooks entry)
                                       hooks))
                           (and tired-elements-cache-ttl
                                (> (- (float-time)
                                      (tired--elements-record-accessed entry))
                                   tired-elements-cache-ttl)))
                   (push key stale)))
               tired--elements-cache)
      (when stale (setq dropped t))
      (dolist (key stale)
        (remhash key tired--elements-cache)))
    ;; Only another hook value invalidates a count that a rule keeps.
    (let (stale)
      (maphash (lambda (key entry)
                 (unless (equal (tired--elements-record-hooks entry) hooks)
                   (push key stale)))
               tired--elements-cache-permanent)
      (when stale (setq dropped t))
      (dolist (key stale)
        (remhash key tired--elements-cache-permanent)))
    (and dropped t)))

(defun tired-elements-clear-cache ()
  "Drop every cached element count and count the shown rows again."
  (interactive)
  (clrhash tired--elements-cache)
  (clrhash tired--elements-cache-permanent)
  (tired--queue-drop-where #'tired--elements-queue-job-p)
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (derived-mode-p 'tired-mode)
        (tired--redraw)))))

;;; Readers

(defun tired--elements-read-range (path start end)
  "Return the bytes of PATH from START to END as a unibyte string."
  (declare (side-effect-free t))
  (when (< start end)
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally path nil start end)
      (buffer-string))))

(defun tired--elements-read (job)
  "Return the next chunk of JOB as a unibyte string, or nil."
  (let* ((offset (or (tired--elements-job-offset job) 0))
         (end (min (or (tired--elements-job-size job) 0)
                   (+ offset tired-elements-chunk-size))))
    (when (< offset end)
      (setf (tired--elements-job-offset job) end)
      (tired--elements-read-range (tired--elements-job-path job)
                                  offset end))))

;;; JSON

(defun tired-elements-json (path)
  "Return the number of top-level items of the JSON file at PATH."
  (declare (side-effect-free t))
  (when (let ((case-fold-search t))
          (string-match-p "\\.json\\'" path))
    (let* ((attributes (file-attributes path))
           (size (and attributes (file-attribute-size attributes))))
      (when (and (integerp size)
                 (<= size tired-elements-sync-limit))
        (condition-case nil
            (with-temp-buffer
              (insert-file-contents path)
              (goto-char (point-min))
              (let ((value (json-parse-buffer :object-type 'hash-table
                                              :array-type 'array)))
                (cond
                 ((vectorp value) (length value))
                 ((hash-table-p value) (hash-table-count value))
                 ;; `json-parse-buffer' reads null and false as a
                 ;; symbol, so a nil value names no scalar root and an
                 ;; empty container keeps its zero.
                 (t nil))))
          (error nil))))))

;;; Markdown

(cl-defstruct (tired--markdown-state (:constructor tired--markdown-state-create))
  "Scanner state for the top-level headings of a Markdown file."
  counts
  first
  leftover
  fence
  previous)

(defun tired--markdown-fence-open (line)
  "Return the code fence that LINE opens as a cons, or nil."
  (when (string-match "\\` \\{0,3\\}\\(`\\{3,\\}\\|~\\{3,\\}\\)" line)
    (let ((runs (match-string 1 line)))
      (cons (aref runs 0) (length runs)))))

(defun tired--markdown-fence-closes-p (line fence)
  "Return non-nil when LINE closes the code FENCE."
  (when (string-match "\\` \\{0,3\\}\\(`\\{3,\\}\\|~\\{3,\\}\\)[ \t]*\\'" line)
    (let ((runs (match-string 1 line)))
      (and (eq (aref runs 0) (car fence))
           (>= (length runs) (cdr fence))))))

(defun tired--markdown-atx-level (line)
  "Return the level of the ATX heading in LINE, or nil."
  (when (string-match "\\` \\{0,3\\}\\(#\\{1,6\\}\\)\\(?:[ \t]\\|\\'\\)" line)
    (length (match-string 1 line))))

(defun tired--markdown-setext-level (line)
  "Return the level of the setext underline in LINE, or nil."
  (when (string-match "\\` \\{0,3\\}\\(=\\{1,\\}\\|-\\{1,\\}\\)[ \t]*\\'" line)
    (if (eq (aref (match-string 1 line) 0) ?=) 1 2)))

(defun tired--markdown-record (state level)
  "Update STATE with one heading at LEVEL and return STATE."
  (unless (tired--markdown-state-first state)
    (setf (tired--markdown-state-first state) level))
  (let ((counts (tired--markdown-state-counts state)))
    (aset counts level (1+ (aref counts level))))
  state)

(defun tired--markdown-line (state line)
  "Update STATE with the heading of LINE and return STATE."
  (let ((fence (tired--markdown-state-fence state)))
    (cond
     (fence
      (when (tired--markdown-fence-closes-p line fence)
        (setf (tired--markdown-state-fence state) nil))
      (setf (tired--markdown-state-previous state) nil))
     ((tired--markdown-fence-open line)
      (setf (tired--markdown-state-fence state)
            (tired--markdown-fence-open line)
            (tired--markdown-state-previous state) nil))
     ((tired--markdown-atx-level line)
      (tired--markdown-record state (tired--markdown-atx-level line))
      (setf (tired--markdown-state-previous state) nil))
     ((and (tired--markdown-state-previous state)
           (tired--markdown-setext-level line))
      (tired--markdown-record state (tired--markdown-setext-level line))
      (setf (tired--markdown-state-previous state) nil))
     ((string-empty-p (string-trim line))
      (setf (tired--markdown-state-previous state) nil))
     ((string-match-p "\\` \\{0,3\\}\\(?:[-*+] \\|[0-9]+[.)] \\|>\\||\\|#\\)"
                       line)
      (setf (tired--markdown-state-previous state) nil))
     (t
      (setf (tired--markdown-state-previous state) t))))
  state)

(defun tired--markdown-scan (state string)
  "Advance STATE over STRING and return STATE."
  (let ((text (concat (tired--markdown-state-leftover state) string))
        (start 0))
    (while (string-match "\n" text start)
      ;; `tired--markdown-line' runs its own matches, so the end of
      ;; this line needs its own binding.
      (let ((end (match-end 0))
            (line (substring text start (match-beginning 0))))
        (tired--markdown-line state line)
        (setq start end)))
    (setf (tired--markdown-state-leftover state) (substring text start)))
  state)

(defun tired--markdown-count (state)
  "Return the number of headings that STATE puts at depth zero."
  (declare (pure t) (side-effect-free t))
  (when-let* ((first (tired--markdown-state-first state)))
    (let ((total 0)
          (level 1))
      (while (<= level first)
        (setq total (+ total
                       (aref (tired--markdown-state-counts state) level)))
        (setq level (1+ level)))
      total)))

(defun tired--markdown-step (job)
  "Advance JOB over the next chunk of its Markdown file."
  (let ((state (tired--elements-job-state job)))
    (if (>= (or (tired--elements-job-offset job) 0)
            (or (tired--elements-job-size job) 0))
        (progn
          (let ((leftover (or (tired--markdown-state-leftover state) "")))
            (unless (string-empty-p leftover)
              (tired--markdown-line state leftover)
              (setf (tired--markdown-state-leftover state) "")))
          (setf (tired--elements-job-count job)
                (tired--markdown-count state))
          :done)
      (when-let* ((chunk (tired--elements-read job)))
        (tired--markdown-scan state chunk))
      :more)))

(defun tired-elements-markdown (path)
  "Return a count or a job for the Markdown file at PATH."
  (declare (side-effect-free t))
  (when (let ((case-fold-search t))
          (string-match-p "\\.\\(?:md\\|markdown\\)\\'" path))
    (tired--elements-job-create
     :step #'tired--markdown-step
     :state (tired--markdown-state-create :counts (make-vector 7 0)))))

;;; CSV

(cl-defstruct (tired--csv-state (:constructor tired--csv-state-create))
  "Scanner state for the rows of a CSV file."
  (count 0)
  start
  content
  comment
  in-string
  pending
  field)

(defun tired--csv-byte (state char)
  "Advance STATE over one byte CHAR."
  (cond
   ((tired--csv-state-comment state)
    (when (eq char ?\n)
      (setf (tired--csv-state-comment state) nil
            (tired--csv-state-start state) t
            (tired--csv-state-content state) nil
            (tired--csv-state-in-string state) nil
            (tired--csv-state-pending state) nil
            (tired--csv-state-field state) t))
    :consumed)
   ((tired--csv-state-in-string state)
    (cond
     ((tired--csv-state-pending state)
      (if (eq char ?\")
          (progn (setf (tired--csv-state-pending state) nil) :consumed)
        (setf (tired--csv-state-in-string state) nil
              (tired--csv-state-pending state) nil)
        :again))
     ((eq char ?\")
      (setf (tired--csv-state-pending state) t)
      :consumed)
     (t :consumed)))
   ((eq char ?\n)
    (when (tired--csv-state-content state)
      (setf (tired--csv-state-count state)
            (1+ (tired--csv-state-count state))))
    (setf (tired--csv-state-start state) t
          (tired--csv-state-content state) nil
          (tired--csv-state-field state) t)
    :consumed)
   ((eq char ?\r) :consumed)
   ((tired--csv-state-start state)
    (setf (tired--csv-state-start state) nil)
    (if (eq char ?#)
        (setf (tired--csv-state-comment state) t)
      (setf (tired--csv-state-content state) t
            (tired--csv-state-field state) nil)
      (when (eq char ?\")
        (setf (tired--csv-state-in-string state) t)))
    :consumed)
   ((eq char ?\,)
    (setf (tired--csv-state-field state) t
          (tired--csv-state-content state) t)
    :consumed)
   ((eq char ?\")
    (setf (tired--csv-state-content state) t)
    (when (tired--csv-state-field state)
      (setf (tired--csv-state-in-string state) t
            (tired--csv-state-field state) nil))
    :consumed)
   (t
    (setf (tired--csv-state-content state) t
          (tired--csv-state-field state) nil)
    :consumed)))

(defun tired--csv-scan (state string)
  "Advance STATE over STRING and return STATE."
  (let ((index 0)
        (length (length string)))
    (while (< index length)
      (when (eq (tired--csv-byte state (aref string index)) :consumed)
        (setq index (1+ index))))
    state))

(defun tired--csv-step (job)
  "Advance JOB over the next chunk of its CSV file."
  (let ((state (tired--elements-job-state job)))
    (if (>= (or (tired--elements-job-offset job) 0)
            (or (tired--elements-job-size job) 0))
        (progn
          (when (and (tired--csv-state-content state)
                     (not (tired--csv-state-comment state)))
            (setf (tired--csv-state-count state)
                  (1+ (tired--csv-state-count state))))
          (setf (tired--elements-job-count job)
                (tired--csv-state-count state))
          :done)
      (when-let* ((chunk (tired--elements-read job)))
        (tired--csv-scan state chunk))
      :more)))

(defun tired-elements-csv (path)
  "Return a count or a job for the CSV file at PATH."
  (declare (side-effect-free t))
  (when (let ((case-fold-search t))
          (string-match-p "\\.csv\\'" path))
    (tired--elements-job-create
     :step #'tired--csv-step
     :state (tired--csv-state-create :start t :field t))))

;;; Parquet

(cl-defstruct (tired--parquet-state (:constructor tired--parquet-state-create))
  "Scanner state for the footer of a Parquet file."
  phase
  start
  (length 0)
  (buffer ""))

(defun tired--parquet-tail (job state)
  "Read the fixed tail of the file of JOB and locate its footer in STATE."
  (let ((range (tired--parquet-footer-range
                (tired--elements-job-path job))))
    (if (null range)
        (progn
          (setf (tired--elements-job-count job) nil)
          :done)
      (setf (tired--parquet-state-phase state) 'footer
            (tired--parquet-state-start state) (car range)
            (tired--parquet-state-length state) (- (cdr range) (car range))
            (tired--parquet-state-buffer state) "")
      :more)))

(defun tired--parquet-footer (job state)
  "Read one piece of the footer of the file of JOB into STATE."
  (let* ((path (tired--elements-job-path job))
         (start (tired--parquet-state-start state))
         (length (tired--parquet-state-length state))
         (buffer (tired--parquet-state-buffer state))
         (have (length buffer)))
    (if (> have tired-elements-sync-limit)
        (progn
          (setf (tired--elements-job-count job) nil)
          :done)
      (let* ((take (min (- length have)
                        (max tired-elements-chunk-size (* 2 have))))
             (buffer (concat buffer
                             (tired--elements-read-range
                              path (+ start have) (+ start have take)))))
        (setf (tired--parquet-state-buffer state) buffer)
        (let ((result (condition-case nil
                          (tired--parquet-count buffer)
                        (tired--thrift-eof 'eof)
                        (tired--thrift-invalid 'invalid))))
          (cond
           ((integerp result)
            (setf (tired--elements-job-count job) result)
            :done)
           ((or (eq result 'invalid)
                (>= (length buffer) length))
            (setf (tired--elements-job-count job) nil)
            :done)
           (t :more)))))))

(defun tired--parquet-step (job)
  "Advance JOB over the footer of its Parquet file."
  (let ((state (tired--elements-job-state job)))
    (if (eq (tired--parquet-state-phase state) 'tail)
        (tired--parquet-tail job state)
      (tired--parquet-footer job state))))

(defun tired-elements-parquet (path)
  "Return a count or a job for the Parquet file at PATH."
  (declare (side-effect-free t))
  (when (let ((case-fold-search t))
          (string-match-p "\\.parquet\\'" path))
    (tired--elements-job-create
     :step #'tired--parquet-step
     :state (tired--parquet-state-create :phase 'tail))))

;;; Sections

(defun tired--elements-pmtiles-step (job)
  "Count the vector layers of the PMTiles file of JOB."
  (let ((layers (tired-pmtiles-vector-layers (tired--elements-job-path job))))
    (setf (tired--elements-job-count job)
          (and layers (length layers)))
    :done))

(defun tired-elements-pmtiles (path)
  "Return a job that counts the vector layers of PATH."
  (when (let ((case-fold-search t))
          (string-match-p "\\.pmtiles\\'" path))
    (tired--elements-job-create
     :step #'tired--elements-pmtiles-step
     :state nil)))

(defun tired-elements-sections (path)
  "Return the number of top-level sections of PATH, or nil."
  (let* ((attributes (file-attributes path))
         (size (and attributes (file-attribute-size attributes))))
    (when (and (integerp size)
               (<= size tired-elements-sync-limit)
               (tired-file-handler path))
      (let ((sections (tired-file-sections path)))
        (when sections
          (let ((base (tired-section-level (car sections))))
            (seq-count (lambda (section)
                         (<= (tired-section-level section) base))
                       sections)))))))

;;; Directories

(defun tired-elements-directory (path)
  "Return the number of immediate children of the directory at PATH."
  (declare (side-effect-free t))
  (when (file-directory-p path)
    (let ((table (and (derived-mode-p 'tired-mode)
                      (tired--table path))))
      (cond
       (table (hash-table-count table))
       ((tired--child-count path))
       (t
        (let ((read (tired--directory-read path)))
          (when (cdr read)
            (length (car read)))))))))

(setq tired--elements-value-function #'tired--elements-value
      tired--elements-queue-function #'tired--elements-queue
      tired--elements-prune-function #'tired--elements-prune)

(provide 'tired-elements)

;;; tired-elements.el ends here
