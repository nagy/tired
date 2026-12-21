;;; tired-core-test.el --- ERT tests for the Tired listing  -*- lexical-binding: t -*-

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

;; Tests for the listing, the selection, the faces, the sizes, the
;; redraw, the motion commands and the entry points.

;;; Code:

(require 'ert)

(require 'cl-lib)

(require 'seq)

(require 'tired-test-helper)

;; The suite byte-compiles, so a `let' binding of a recentf variable
;; needs a declaration.  Without one the compiler makes the binding
;; lexical, and `recentf-add-file' writes the global value instead.
(defvar recentf-list)

(defvar recentf-mode)

;; The Embark variable stays unloaded here, so a `let' binding of it
;; needs a declaration.  Without one the compiler makes the binding
;; lexical, and the installer reads the global value instead.
(defvar embark-target-finders)

(ert-deftest tired-mode-is-derived-from-tabulated-list-mode ()
  "The major mode must inherit from `tabulated-list-mode'."
  (tired-test--with-fixture
    (tired root)
    (should (derived-mode-p 'tired-mode 'tabulated-list-mode))
    (should (equal (tired--buffer-name root) (buffer-name)))))

(ert-deftest tired-noselect-returns-buffer-without-display ()
  "`tired-noselect' returns a buffer and keeps the window layout."
  (tired-test--with-fixture
    (let ((buffer (tired-noselect root)))
      (should (buffer-live-p buffer))
      (should (equal (tired--buffer-name root) (buffer-name buffer)))
      (should (eq 'tired-mode (buffer-local-value 'major-mode buffer)))
      (should (equal root (buffer-local-value 'default-directory buffer)))
      (should (equal root
                     (buffer-local-value 'list-buffers-directory buffer)))
      (should-not (get-buffer-window buffer)))))

(ert-deftest tired-noselect-reuses-its-buffer ()
  "Two calls for one directory return the same buffer."
  (tired-test--with-fixture
    (should (eq (tired-noselect root) (tired-noselect root)))))

(ert-deftest tired-passes-the-display-action-to-display-buffer ()
  "`tired' hands its action to `display-buffer'."
  (tired-test--with-fixture
    (let ((seen nil)
          (tired-display-buffer-action '(display-buffer-same-window)))
      (cl-letf (((symbol-function 'display-buffer)
                 (lambda (buffer action)
                   (push (list buffer action) seen)
                   (selected-window))))
        (tired root))
      (setq seen (nreverse seen))
      (should (equal (nth 1 (nth 0 seen)) '(display-buffer-same-window))))))

(ert-deftest tired-other-window-splits-as-dired-does ()
  "`tired-other-window' obeys the split thresholds.
`switch-to-buffer-other-window' reads `pop-up-windows', the
`split-height-threshold' and the `split-width-threshold', so the
listing opens beside the current buffer and not on a new frame."
  (tired-test--with-fixture
    (let (shown)
      (cl-letf (((symbol-function 'switch-to-buffer-other-window)
                 (lambda (buffer) (push buffer shown) buffer)))
        (tired-other-window root))
      (should (equal shown (list (tired-noselect root)))))))

(ert-deftest tired-wrap-a-bare-action-function-in-a-list ()
  "A bare function symbol reaches `display-buffer' as a list.
`display-buffer' reads a value that is not a cons cell as a request
for another window, so a bare symbol would drop the action and add
`inhibit-same-window'."
  (tired-test--with-fixture
    (let ((seen nil)
          (tired-display-buffer-action 'display-buffer-same-window))
      (cl-letf (((symbol-function 'display-buffer)
                 (lambda (_buffer action)
                   (push action seen)
                   (selected-window))))
        (tired root))
      (should (equal (car seen) '(display-buffer-same-window))))))

(ert-deftest tired-display-buffer-action-starts-as-a-list ()
  "The display option holds a cons cell."
  (should (consp (default-value 'tired-display-buffer-action))))

(ert-deftest tired-default-action-reaches-display-buffer-as-a-list ()
  "The default action must reach `display-buffer' as a cons cell."
  (tired-test--with-fixture
    (let (seen)
      (cl-letf (((symbol-function 'display-buffer)
                 (lambda (_buffer action)
                   (setq seen action)
                   (selected-window))))
        (tired root))
      (should (consp seen)))))

(ert-deftest tired-core-options-are-user-options ()
  "Every option of the listing reaches Custom with a default and a doc.
The predicate reads the default, so a fresh Emacs starts from the
documented value."
  (dolist (case (list (list 'tired-display-buffer-action #'consp)
                      (list 'tired-expand-all-if-fits #'identity)
                      (list 'tired-auto-revert-remote #'null)
                      (list 'tired-delete-delay
                            (lambda (value) (equal 3 value))
                            'choice)))
    (pcase-let ((`(,symbol ,predicate ,type) case))
      (ert-info ((format "%s" symbol))
        (should (custom-variable-p symbol))
        (should (funcall predicate (default-value symbol)))
        (should (stringp (documentation-property
                          symbol 'variable-documentation)))
        (when type
          (should (eq (car (get symbol 'custom-type)) type)))))))

(ert-deftest tired-find-file-mode-toggles-find-directory-functions ()
  "`tired-find-file-mode' adds and removes the finder."
  (should-not tired-find-file-mode)
  (unwind-protect
      (progn
        (should-not (memq #'tired-noselect find-directory-functions))
        (tired-find-file-mode 1)
        (should (memq #'tired-noselect find-directory-functions))
        (tired-find-file-mode -1)
        (should-not (memq #'tired-noselect find-directory-functions)))
    (tired-find-file-mode -1)))

(ert-deftest tired-find-file-opens-a-directory-in-tired-mode ()
  "With the mode on, `find-file' visits a directory with Tired."
  (tired-test--with-fixture
    (unwind-protect
        (progn
          (tired-find-file-mode 1)
          (should (memq #'tired-noselect find-directory-functions))
          (with-current-buffer (find-file-noselect root)
            (should (derived-mode-p 'tired-mode))
            (should (equal root default-directory))))
      (tired-find-file-mode -1))))

(ert-deftest tired-autoload-cookies-stay-in-a-loading-entry-point ()
  "`tired.el' and `tired-evil.el' carry every `;;;###autoload' cookie.
A cookie in `tired-core' generates an autoload that loads that file
alone.  A `package.el' user then runs `tired' from the core, and the
default `tired-file-handlers' names a void section handler.
`tired-evil' may keep its cookie, because the file requires `tired'."
  (let* ((entry (locate-library "tired"))
         (directory (file-name-directory entry))
         (files (directory-files directory t "\\`tired.*\\.el\\'"))
         (allowed '("tired.el" "tired-evil.el")))
    (should (member (expand-file-name "tired.el" directory) files))
    (dolist (file files)
      (with-temp-buffer
        (insert-file-contents file)
        (goto-char (point-min))
        (if (member (file-name-nondirectory file) allowed)
            (when (equal (file-name-nondirectory file) "tired.el")
              (should (re-search-forward "^;;;###autoload" nil t)))
          (should-not (re-search-forward "^;;;###autoload" nil t)))))))

(ert-deftest tired-listing-puts-directories-first ()
  "Directories sort before files, and files group by extension."
  (tired-test--with-fixture
    (tired root)
    (should (equal (tired-test--names)
                   '("sub" ".hidden" "link" "alpha.txt" "beta.txt")))))

(ert-deftest tired-entries-carry-file-attributes ()
  "Each entry records its type, size and mode."
  (tired-test--with-fixture
    (tired root)
    (let ((sub (tired-test--entry "sub"))
          (alpha (tired-test--entry "alpha.txt"))
          (link (tired-test--entry "link")))
      (should (eq 'directory (tired-entry-type sub)))
      (should (tired-entry-dirp sub))
      (should (eq 'file (tired-entry-type alpha)))
      (should (= 3 (tired-entry-size alpha)))
      (should (string-prefix-p "-" (tired-entry-mode alpha)))
      (should (eq 'symlink (tired-entry-type link)))
      (should (equal "alpha.txt" (tired-entry-link link)))
      (should-not (tired-entry-dirp link)))))

(ert-deftest tired-entries-keep-a-tilde-name-inside-the-directory ()
  "A literal ~ entry keeps the path of the directory that lists it."
  (tired-test--with-fixture
    (with-temp-file (concat root "~") (insert "tilde"))
    (tired root)
    (let ((entry (tired-test--entry "~")))
      (should (equal (tired-entry-path entry) (concat root "~")))
      (should (= 5 (tired-entry-size entry))))))

(ert-deftest tired-size-walk-keeps-a-tilde-name-inside-the-directory ()
  "The batched size walk stats a literal ~ file in its directory."
  (tired-test--with-fixture
    (make-directory (expand-file-name "tilde-dir" root))
    (with-temp-file (concat root "tilde-dir/~") (insert "12345"))
    (let ((tired-directory-size t)
          (tired-collapse-single-child nil)
          (tired--size-walk-single-read-limit 1))
      (tired root)
      (tired-test--flush-sizes)
      (should (= 5 (tired--directory-total
                    (expand-file-name "tilde-dir" root)))))))

(ert-deftest tired-toggle-dotfiles-hides-hidden-entries ()
  "Toggling dotfiles removes and restores hidden entries."
  (tired-test--with-fixture
    (tired root)
    (tired-toggle-dotfiles)
    (should (equal (tired-test--names)
                   '("sub" "link" "alpha.txt" "beta.txt")))
    (tired-toggle-dotfiles)
    (should (member ".hidden" (tired-test--names)))))

(ert-deftest tired-hidden-regexps-remove-entries ()
  "A regexp in `tired-hidden-regexps' removes matching entries."
  (tired-test--with-fixture
    (let ((tired-hidden-regexps '("\\.txt\\'")))
      (tired root)
      (should (equal (tired-test--names)
                     '("sub" ".hidden" "link"))))))

(ert-deftest tired-hidden-regexps-hide-an-inserted-subtree ()
  "A hidden directory hides the children that the user inserted."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-toggle-subdir)
    (should (member "inner.txt" (tired-test--names)))
    (let ((tired-hidden-regexps '("\\`sub\\'")))
      (tired-refresh)
      (should-not (member "sub" (tired-test--names)))
      (should-not (member "inner.txt" (tired-test--names))))))

(ert-deftest tired-toggle-hidden-shows-and-hides-entries ()
  "The toggle inverts the display of entries that a regexp hides."
  (tired-test--with-fixture
    (let ((tired-hidden-regexps '("\\.txt\\'")))
      (tired root)
      (should (eq (key-binding (key-parse "~")) #'tired-toggle-hidden))
      (should-not (member "alpha.txt" (tired-test--names)))
      (should (string-match-p "2 hidden" (tired--mode-line)))
      (tired-toggle-hidden)
      (should (member "alpha.txt" (tired-test--names)))
      (should (string-match-p "2 hidden shown" (tired--mode-line)))
      (tired-toggle-hidden)
      (should-not (member "alpha.txt" (tired-test--names)))
      (should (string-match-p "2 hidden" (tired--mode-line))))))

(ert-deftest tired-sort-by-column-toggles-direction ()
  "Sorting by size orders files by size and flips on repetition."
  (tired-test--with-fixture
    (tired root)
    (tired--sort-by-column 'size)
    (should (equal (tired-test--names)
                   '("sub" ".hidden" "alpha.txt" "link" "beta.txt")))
    (tired--sort-by-column 'size)
    (should (equal (tired-test--names)
                   '("sub" "beta.txt" "link" "alpha.txt" ".hidden")))))

(ert-deftest tired--sort-rows-keeps-the-row-rule ()
  "The key string orders one level as the documented rule does.
Every combination of `tired-group-directories', `tired--sort-flip'
and `tired--sort-key' orders the same level the same way, so the
rank string changes the speed of the sort and never the order that
the listing shows.  The level carries repeated values, a nil value
and both directories and files."
  (let ((state 7))
    (cl-labels ((next ()
                  (setq state (% (+ (* state 1103515245) 12345)
                                 2147483648)))
                (rule (a b)
                  ;; The order that the listing states, written out.
                  (let ((a-dir (and tired-group-directories
                                    (tired-entry-dirp
                                     (tired-sort-row-entry a))))
                        (b-dir (and tired-group-directories
                                    (tired-entry-dirp
                                     (tired-sort-row-entry b)))))
                    (cond
                     ((and a-dir (not b-dir)) t)
                     ((and b-dir (not a-dir)) nil)
                     (t (let ((left (tired-sort-row-value a))
                              (right (tired-sort-row-value b)))
                          (cond
                           ((and (null left) (null right))
                            (string< (tired-sort-row-name a)
                                     (tired-sort-row-name b)))
                           ((null left) nil)
                           ((null right) t)
                           ((if (numberp left) (< left right)
                              (string< left right))
                            (not tired--sort-flip))
                           ((if (numberp left) (< right left)
                              (string< right left))
                            tired--sort-flip)
                           (t (string< (tired-sort-row-name a)
                                       (tired-sort-row-name b))))))))))
      (dolist (group '(nil t))
        (dolist (flip '(nil t))
          (dolist (key '(name size modified elements mode))
            (let* ((tired-group-directories group)
                   (tired--sort-flip flip)
                   (tired--sort-key key)
                   (values (pcase key
                             ('name '("" "org" "txt"))
                             ('modified '(nil 1.5 2.5 1000.25))
                             (_ '(nil 0 3 1024))))
                   (rows nil))
              (dotimes (index 40)
                (let ((name (format "n%02d" index)))
                  (push (tired--sort-row-create
                         :entry (tired--entry-create
                                 :name name
                                 :path name
                                 :dirp (zerop (% (next) 3)))
                         :display nil
                         :value (nth (% (next) (length values)) values)
                         :name name)
                        rows)))
              (should (equal (mapcar #'tired-sort-row-name
                                     (tired--sort-rows (copy-sequence rows)))
                             (mapcar #'tired-sort-row-name
                                     (sort (copy-sequence rows) #'rule)))))))))))

(ert-deftest tired-sort-walks-the-sort-states ()
  "`tired-sort' walks `tired-sort-states' and wraps around."
  (tired-test--with-fixture
    (tired root)
    (should (eq (tired--sort-state) 'name-asc))
    (tired-sort)
    (should (eq (tired--sort-state) 'name-desc))
    (should (equal (tired-test--names)
                   '("sub" "alpha.txt" "beta.txt" ".hidden" "link")))
    (tired-sort)
    (should (eq (tired--sort-state) 'size-asc))
    (should (equal (tired-test--names)
                   '("sub" ".hidden" "alpha.txt" "link" "beta.txt")))
    (tired-sort -1)
    (should (eq (tired--sort-state) 'name-desc))
    (tired-sort -1)
    (should (eq (tired--sort-state) 'name-asc))
    (tired-sort -1)
    (should (eq (tired--sort-state) 'modified-desc))))

(ert-deftest tired-sort-backward-walks-the-states ()
  "`tired-sort-backward' walks `tired-sort-states' back."
  (tired-test--with-fixture
    (tired root)
    (should (eq (tired--sort-state) 'name-asc))
    (tired-sort-backward)
    (should (eq (tired--sort-state) 'modified-desc))
    (tired-sort-backward)
    (should (eq (tired--sort-state) 'modified-asc))
    (tired-sort-backward)
    (should (eq (tired--sort-state) 'elements-desc))))

(ert-deftest tired-sort-selects-a-state-by-position ()
  "A positive prefix selects a position in `tired-sort-states'."
  (tired-test--with-fixture
    (tired root)
    (tired-sort 3)
    (should (eq (tired--sort-state) 'size-asc))
    (tired-sort 4)
    (should (eq (tired--sort-state) 'size-desc))
    (tired-sort 5)
    (should (eq (tired--sort-state) 'elements-asc))
    (tired-sort 7)
    (should (eq (tired--sort-state) 'modified-asc))
    (tired-sort 1)
    (should (eq (tired--sort-state) 'name-asc))
    (should-error (tired-sort 0))
    (should-error (tired-sort 99))))

(ert-deftest tired-sort-crosses-a-state-outside-the-list ()
  "A column that the state list leaves out gives way to the list."
  (tired-test--with-fixture
    (tired root)
    (tired--sort-by-column 'mode)
    (should-not (tired--sort-state))
    (tired-sort)
    (should (eq (tired--sort-state) 'name-asc))
    (tired--sort-by-column 'mode)
    (tired-sort -1)
    (should (eq (tired--sort-state) 'modified-desc))))

(ert-deftest tired-sort-key-cycles-the-states ()
  "The mode map puts the sort cycling on `s', `S' and `>'."
  (should (eq (lookup-key tired-mode-map "s") #'tired-sort))
  (should (eq (lookup-key tired-mode-map "S") #'tired-sort-backward))
  (should (eq (lookup-key tired-mode-map ">") #'tired-sort))
  ;; `<' falls back to the motion of `special-mode-map'.
  (should (eq (lookup-key tired-mode-map "<")
              (lookup-key special-mode-map "<"))))

(ert-deftest tired-sort-by-name-keeps-directories-first ()
  "The name sort keeps directories first in both directions."
  (tired-test--with-fixture
    (tired root)
    (tired--sort-by-column 'name)
    (should (equal (car (tired-test--names)) "sub"))
    (tired--sort-by-column 'name)
    (should (equal (car (tired-test--names)) "sub"))))

(ert-deftest tired-name-sort-groups-files-by-extension ()
  "`tired-sort-by-extension' groups files by extension, then by name.
A name without an extension leads the file group, a dotfile counts
as extensionless, and an upper-case extension joins its lower-case
twin.  The option nil keeps the plain name order."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* a\n")
    (tired-test--write "alpha.TXT" "x")
    (tired root)
    (should (equal (tired-test--names)
                   '("sub" ".hidden" "link" "notes.org" "alpha.TXT"
                     "alpha.txt" "beta.txt")))
    (let ((tired-sort-by-extension nil))
      (tired-refresh)
      (should (equal (tired-test--names)
                     '("sub" ".hidden" "alpha.TXT" "alpha.txt"
                       "beta.txt" "link" "notes.org"))))))

(ert-deftest tired-name-sort-keeps-a-collapsed-chain-in-its-group ()
  "The name key reads the directory, so a leaf extension moves no row.
The chain row stays in the directory group and keeps the name place
of its directory, because the leaf name must not regroup it."
  (tired-test--with-fixture
    (let ((chain (expand-file-name "chain/a" root)))
      (make-directory chain t)
      (with-temp-file (expand-file-name "leaf.zzz" chain)
        (insert "x")))
    (tired root)
    (should (equal (seq-take (tired-test--names) 2)
                   '("chain/a/leaf.zzz" "sub")))))

(ert-deftest tired-sort-by-modified-follows-a-collapsed-leaf ()
  "A collapsed row sorts by the time that its row prints.
The top directory takes the opposite time, so the leaf decides."
  (tired-test--with-fixture
    (let ((base 1600000000))
      (dolist (spec '(("chain-old" 9000 100) ("chain-new" 0 700)))
        (let* ((top (expand-file-name (car spec) root))
               (leaf (expand-file-name "a/b/leaf.txt" top)))
          (make-directory (file-name-directory leaf) t)
          (with-temp-file leaf (insert "x"))
          (set-file-times leaf
                          (seconds-to-time (+ base (nth 2 spec))))
          (set-file-times top
                          (seconds-to-time (+ base (nth 1 spec)))))))
    (tired root)
    (tired--sort-by-column 'modified)
    (should (equal (seq-filter (lambda (name)
                                 (string-prefix-p "chain" name))
                               (tired-test--names))
                   '("chain-old/a/b/leaf.txt" "chain-new/a/b/leaf.txt")))))

(ert-deftest tired-sort-by-size-follows-the-printed-directory-total ()
  "A directory sorts by the total that its size cell shows.
Both temporary directories hold one entry, so a sort on the raw
inode size ties and falls back to the name, which puts `big' first."
  (tired-test--with-fixture
    (let ((small (expand-file-name "small" root))
          (big (expand-file-name "big" root)))
      (make-directory small t)
      (make-directory big t)
      (with-temp-file (expand-file-name "s.bin" small)
        (insert (make-string 10 ?s)))
      (with-temp-file (expand-file-name "b.bin" big)
        (insert (make-string 5000 ?b))))
    (let ((tired-directory-size t)
          (tired-collapse-single-child nil))
      (tired root)
      (tired-test--flush-sizes)
      (tired--sort-by-column 'size)
      (let ((names (tired-test--names)))
        (should (equal (tired--size-cell (tired-test--entry "small"))
                       "10"))
        (should (< (seq-position names "small")
                   (seq-position names "big")))))))

(ert-deftest tired-group-directories-nil-interleaves-directories ()
  "With `tired-group-directories' nil, one order holds every row.
The option nil lets a file sit between two directories, the way
`dired' sorts by time."
  (tired-test--with-fixture
    (let ((base 1600000000))
      (dolist (spec '(("alpha.txt" 30) (".hidden" 10)
                      ("sub" 20) ("beta.txt" 40)))
        (set-file-times (expand-file-name (car spec) root)
                        (seconds-to-time (+ base (cadr spec))))))
    (tired root)
    (tired--sort-by-column 'modified)
    (should (equal (tired-test--names)
                   '("sub" ".hidden" "alpha.txt" "beta.txt" "link")))
    (let ((tired-group-directories nil))
      (tired-refresh)
      (should (equal (tired-test--names)
                     '(".hidden" "sub" "alpha.txt" "beta.txt"
                       "link"))))))

(ert-deftest tired-header-click-sorts-by-a-column ()
  "A click on a header label sorts the listing by its column."
  (tired-test--with-fixture
    (tired root)
    (should (eq tired--sort-key 'name))
    (tired-test--click-header "Size")
    (should (eq tired--sort-key 'size))
    (should (equal (tired-test--names)
                   '("sub" ".hidden" "alpha.txt" "link" "beta.txt")))
    (tired-test--click-header "Size")
    (should tired--sort-flip)
    (should (equal (tired-test--names)
                   '("sub" "beta.txt" "link" "alpha.txt" ".hidden")))))

(ert-deftest tired-header-click-keeps-the-sort-indicator ()
  "The label of the sort column carries the arrow and a key map."
  (tired-test--with-fixture
    (tired root)
    (let ((asc (format "Name %c" tabulated-list-gui-sort-indicator-asc))
          (desc (format "Name %c" tabulated-list-gui-sort-indicator-desc))
          (header nil))
      (setq header (tired-test--header-string))
      (should (string-match-p (regexp-quote asc) header))
      (tired-test--click-header "Modified")
      (setq header (tired-test--header-string))
      (should (string-match-p
               (regexp-quote (format "Modified %c"
                                     tabulated-list-gui-sort-indicator-asc))
               header))
      (should-not (string-match-p (regexp-quote desc) header))
      (should-not (string-match-p (regexp-quote asc) header))
      (tired--sort-by-column 'name)
      (tired--sort-by-column 'name)
      (should (string-match-p
               (regexp-quote (format "Name %c"
                                     tabulated-list-gui-sort-indicator-desc))
               (tired-test--header-string))))))

(ert-deftest tired-header-indicator-follows-the-emacs-options ()
  "A user setting of the tabulated-list indicators reaches the header.
The two options are the ones that `tabulated-list-mode' itself reads
for its own header line."
  (tired-test--with-fixture
    (let ((tabulated-list-gui-sort-indicator-asc ?A)
          (tabulated-list-gui-sort-indicator-desc ?D))
      (tired root)
      (should (string-match-p "Name A" (tired-test--header-string)))
      (tired--sort-by-column 'size 'reverse)
      (should (string-match-p "Size D" (tired-test--header-string))))))

(ert-deftest tired-name-column-grows-to-longest-name ()
  "The name column width follows the longest visible entry."
  (tired-test--with-fixture
    (let ((name (make-string 30 ?n)))
      (with-temp-file (expand-file-name name) (insert "x")))
    (tired root)
    (cl-letf (((symbol-function 'window-width) (lambda (&rest _) 100)))
      (tired-refresh))
    (should (= 30 (nth 1 (aref tabulated-list-format 0))))))

(ert-deftest tired-name-column-keeps-minimum-width ()
  "Short names do not shrink the name column below the minimum."
  (tired-test--with-fixture
    (tired root)
    (cl-letf (((symbol-function 'window-width) (lambda (&rest _) 100)))
      (tired-refresh))
    (should (= tired-name-column-min-width
               (nth 1 (aref tabulated-list-format 0))))))

(ert-deftest tired-name-column-clamps-to-window ()
  "A long name does not push the other columns off screen."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name (make-string 80 ?x)) (insert "x"))
    (tired root)
    (cl-letf (((symbol-function 'window-width) (lambda (&rest _) 80)))
      (tired-refresh))
    (should (= (- 80 (tired--fixed-column-width))
               (nth 1 (aref tabulated-list-format 0))))))

(ert-deftest tired-printed-row-fits-the-window ()
  "The printed rows stay inside the width the name column was sized for.
The column widths and the pad spaces together must not pass the
window, or the last column loses its digits on the right edge."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name (make-string 80 ?x)) (insert "x"))
    (tired root)
    (cl-letf (((symbol-function 'window-width) (lambda (&rest _) 80)))
      (tired-refresh))
    (goto-char (point-min))
    (while (not (eobp))
      (should (<= (tired-test--rendered-width
                   (line-beginning-position) (line-end-position))
                  80))
      (forward-line 1))))

(ert-deftest tired-window-size-change-resizes-name-column ()
  "A window size change updates the name column width."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name (make-string 60 ?w)) (insert "x"))
    (tired root)
    (let ((width 120))
      (cl-letf (((symbol-function 'window-width) (lambda (&rest _) width)))
        (tired-refresh)
        (should (= 60 (nth 1 (aref tabulated-list-format 0))))
        (setq width 80)
        (tired--window-size-changed (selected-frame))
        (should (= (- 80 (tired--fixed-column-width))
                   (nth 1 (aref tabulated-list-format 0))))))))

(ert-deftest tired-window-size-change-skips-an-unchanged-width ()
  "A size hook call with the same width redraws nothing.
The hook also runs when the echo area grows, and that growth leaves
the width of the listing untouched."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (cl-letf (((symbol-function 'tired--redraw)
               (lambda (&rest _) (error "Unexpected redraw"))))
      (tired--window-size-changed (selected-frame)))
    (should (equal "beta.txt" (tired-entry-name (tired--row-at-point))))))

(ert-deftest tired-name-column-keeps-the-window-that-shows-the-listing ()
  "A redraw sizes the column from the window that renders the listing.
The selected window can show another buffer in another frame, and its
width would restyle the columns of a buffer that it never draws."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name (make-string 60 ?w)) (insert "x"))
    (tired root)
    (let ((listing (selected-window))
          (other (split-window)))
      (unwind-protect
          (progn
            (set-window-buffer other
                               (get-buffer-create " *tired-test-other*"))
            (select-window other)
            (cl-letf (((symbol-function 'window-width)
                       (lambda (&optional window _pixelwise)
                         (if (eq (or window (selected-window)) listing)
                             120
                           60))))
              (with-current-buffer (window-buffer listing)
                (tired-refresh)
                (should (= 60 (nth 1 (aref tabulated-list-format 0)))))))
        (select-window listing)
        (delete-window other)
        (when (get-buffer " *tired-test-other*")
          (kill-buffer " *tired-test-other*"))))))

(ert-deftest tired-window-size-change-ignores-a-window-without-the-listing ()
  "A size event from a window that does not decide the width repaints nothing.
Another window of another size keeps the column that the pinned window
asked for."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name (make-string 60 ?w)) (insert "x"))
    (tired root)
    (let ((listing (selected-window))
          (other (split-window)))
      (unwind-protect
          (progn
            (set-window-buffer other
                               (get-buffer-create " *tired-test-other*"))
            (cl-letf (((symbol-function 'window-width)
                       (lambda (&optional window _pixelwise)
                         (if (eq (or window (selected-window)) listing)
                             120
                           60))))
              (with-current-buffer (window-buffer listing)
                (tired-refresh)
                (should (= 60 (nth 1 (aref tabulated-list-format 0))))
                (should-not (tired--width-changed-p other)))))
        (delete-window other)
        (when (get-buffer " *tired-test-other*")
          (kill-buffer " *tired-test-other*"))))))

(ert-deftest tired-size-redraw-reuses-the-pinned-window ()
  "The idle size pass keeps the window that rendered the listing.
The pass once read `get-buffer-window' with ALL-FRAMES set, so it took
an arbitrary window from any frame, and the column then followed the
width of that window."
  (tired-test--with-fixture
    (tired root)
    (let ((listing (selected-window))
          (other (split-window))
          (seen 'none))
      (unwind-protect
          (progn
            (set-window-buffer other
                               (get-buffer-create " *tired-test-other*"))
            (select-window other)
            (with-current-buffer (window-buffer listing)
              (setq tired--size-deferred t)
              (cl-letf (((symbol-function 'tired--redraw)
                         (lambda (&optional window) (setq seen window)))
                        ;; An arbitrary pick names the window that the
                        ;; old pass would have sized the column from.
                        ((symbol-function 'get-buffer-window)
                         (lambda (&rest _) other)))
                (tired--size-redraw (current-buffer))
                (should (eq seen listing)))))
        (select-window listing)
        (delete-window other)
        (when (get-buffer " *tired-test-other*")
          (kill-buffer " *tired-test-other*"))))))

(ert-deftest tired-filter-matches-case-insensitively ()
  "A filter keeps only matching names."
  (tired-test--with-fixture
    (tired root)
    (tired--apply-filter "BETA")
    (should (equal (tired-test--names) '("beta.txt")))
    (tired-clear-filter)
    (should (= 5 (length (tired-test--names))))))

(ert-deftest tired-filter-command-commits-with-ret ()
  "RET in the live filter keeps the typed value."
  (tired-test--with-fixture
    (tired root)
    (cl-letf (((symbol-function 'read-string)
               (lambda (&rest _) "BETA")))
      (tired-filter))
    (should (equal tired--filter "BETA"))
    (should (equal (tired-test--names) '("beta.txt")))))

(ert-deftest tired-filter-command-restores-on-quit ()
  "A quit in the live filter restores the previous filter."
  (tired-test--with-fixture
    (tired root)
    (tired--apply-filter "beta")
    (cl-letf (((symbol-function 'read-string)
               (lambda (&rest _) (signal 'quit nil))))
      (tired-filter))
    (should (equal tired--filter "beta"))
    (should (equal (tired-test--names) '("beta.txt")))))

(ert-deftest tired-filter-command-restores-point-on-quit ()
  "A quit puts point back on the row it started from."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (let ((start (point)))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _)
                   (tired--apply-filter "sub")
                   (signal 'quit nil))))
        (tired-filter))
      (should-not tired--filter)
      (should (equal (tired-entry-name (tired--row-at-point)) "beta.txt"))
      (should (= start (point))))))

(ert-deftest tired-filter-command-applies-minibuffer-text ()
  "A keystroke applies the minibuffer text, not the buffer body."
  (tired-test--with-fixture
    (tired root)
    (let ((origin (current-buffer))
          (tired-filter-delay 0))
      (cl-letf (((symbol-function 'minibuffer-contents)
                 (lambda () "BETA")))
        (tired--filter-changed origin))
      (should (equal tired--filter "BETA"))
      (should (equal (tired-test--names) '("beta.txt"))))))

(ert-deftest tired-filter-command-waits-for-the-delay ()
  "A keystroke schedules one redraw instead of applying it.
A second keystroke replaces the pending redraw, so a typed word
costs one redraw and not one per character."
  (tired-test--with-fixture
    (tired root)
    (let ((tired-filter-delay 30))
      (cl-letf (((symbol-function 'minibuffer-contents)
                 (lambda () "bet")))
        (tired--filter-changed (current-buffer)))
      (let ((first tired--filter-timer))
        (should (timerp first))
        (should-not tired--filter)
        (cl-letf (((symbol-function 'minibuffer-contents)
                   (lambda () "beta")))
          (tired--filter-changed (current-buffer)))
        (should (timerp tired--filter-timer))
        (should-not (eq first tired--filter-timer)))
      (tired--filter-flush "beta")
      (should-not tired--filter-timer)
      (should (equal tired--filter "beta")))))

(ert-deftest tired-filter-quit-command-clears-the-filter ()
  "The quit hook clears a kept filter before its command runs."
  (tired-test--with-fixture
    (tired root)
    (should (memq #'tired--filter-quit-on-command pre-command-hook))
    (tired--apply-filter "beta")
    (let ((this-command 'keyboard-quit))
      (tired--filter-quit-on-command))
    (should-not tired--filter)
    (should (= 5 (length (tired-test--names))))))

(ert-deftest tired-filter-quit-command-keeps-the-row-at-point ()
  "A cleared filter leaves point on the row that it showed."
  (tired-test--with-fixture
    (tired root)
    (tired--apply-filter "beta")
    (tired-test--goto "beta.txt")
    (let ((this-command 'keyboard-quit))
      (tired--filter-quit-on-command))
    (should (equal (tired-entry-name (tired--row-at-point)) "beta.txt"))))

(ert-deftest tired-filter-quit-command-ignores-another-command ()
  "A command outside the list keeps the filter."
  (tired-test--with-fixture
    (tired root)
    (tired--apply-filter "beta")
    (let ((this-command 'tired-next-line))
      (tired--filter-quit-on-command))
    (should (equal tired--filter "beta"))
    (should (equal (tired-test--names) '("beta.txt")))))

(ert-deftest tired-filter-quit-command-without-a-filter-does-nothing ()
  "A listing without a filter takes no redraw."
  (tired-test--with-fixture
    (tired root)
    (let ((called nil))
      (cl-letf (((symbol-function 'tired--apply-filter)
                 (lambda (&rest _) (setq called t))))
        (let ((this-command 'keyboard-quit))
          (tired--filter-quit-on-command)))
      (should-not called))))

(ert-deftest tired-selection-drives-targets ()
  "Selecting an entry makes it the target of file commands."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (should (equal (mapcar #'tired-entry-name (tired--selection-targets))
                   '("beta.txt")))
    (should (= 1 (tired-test--overlay-count 'tired-selection)))
    (let ((overlay (seq-find (lambda (overlay)
                              (overlay-get overlay 'tired-selection))
                            (overlays-in (point-min) (point-max)))))
      (should (equal (overlay-get overlay 'face)
                     '(dired-marked (:extend t)))))
    (tired-select-none)
    (should-not tired--selection)
    (should (zerop (tired-test--overlay-count 'tired-selection)))))

(ert-deftest tired-targets-skip-the-row-walk-without-a-selection ()
  "A command on the row at point walks no row for an empty selection."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (cl-letf (((symbol-function 'tired--display-rows)
               (lambda (&rest _) (ert-fail "walked the rows"))))
      (should (equal (mapcar #'tired-entry-name (tired--targets))
                     '("alpha.txt"))))))

(ert-deftest tired-select-all-selects-visible-entries ()
  "Selecting all covers exactly the visible entries."
  (tired-test--with-fixture
    (tired root)
    (tired-select-all)
    (should (= 5 (length tired--selection)))
    (should (equal (sort (mapcar #'tired-entry-name (tired--selection-targets))
                         #'string<)
                   '(".hidden" "alpha.txt" "beta.txt" "link" "sub")))))

(ert-deftest tired-select-all-toggles-the-selection-off ()
  "A second select-all clears a selection that covers every visible entry."
  (tired-test--with-fixture
    (tired root)
    (tired-select-all)
    (tired-select-all)
    (should-not tired--selection)
    (should (zerop (tired-test--overlay-count 'tired-selection)))))

(ert-deftest tired-select-all-toggles-a-partial-selection ()
  "Selecting all inverts the visible part of a partial selection."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-select-all)
    (should (= 4 (length tired--selection)))
    (should-not (member (expand-file-name "alpha.txt" root)
                        tired--selection))))

(ert-deftest tired-select-all-keeps-a-selection-that-the-filter-hides ()
  "A hidden selected entry survives a toggle of the visible entries."
  (tired-test--with-fixture
    (tired root)
    (tired-select-all)
    (tired-test--goto "alpha.txt")
    (setq tired--filter "alpha")
    (tired-refresh)
    (tired-select-all)
    (should (= 4 (length tired--selection)))
    (should-not (member (expand-file-name "alpha.txt" root)
                        tired--selection))))

(ert-deftest tired-select-extension-selects-sibling-files ()
  "The command selects every visible file with the extension of point."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (call-interactively #'tired-select-extension)
    (should (equal (sort (mapcar #'tired-entry-name (tired--selection-targets))
                         #'string<)
                   '("alpha.txt" "beta.txt")))
    (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt"))))

(ert-deftest tired-select-extension-adds-to-the-selection ()
  "A second extension joins the first, and a directory stays out."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name "gamma.org" root) (insert "g"))
    (make-directory (expand-file-name "notes.org" root))
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-extension)
    (tired-test--goto "gamma.org")
    (tired-select-extension)
    (should (equal (sort (mapcar #'tired-entry-name (tired--selection-targets))
                         #'string<)
                   '("alpha.txt" "beta.txt" "gamma.org")))
    (should (equal (tired-entry-name (tired--row-at-point)) "gamma.org"))))

(ert-deftest tired-select-extension-signals-on-an-empty-row ()
  "A listing line that holds no row signals an error."
  (tired-test--with-fixture
    (tired root)
    (goto-char (point-max))
    (beginning-of-line)
    (should-error (tired-select-extension) :type 'user-error)))

(ert-deftest tired-copy-name-alternates-between-name-and-path ()
  "One call copies the names, the next copies the full paths.
The home directory of a path takes its abbreviation."
  (tired-test--with-fixture
    (let ((directory-abbrev-alist
           (list (cons (concat "\\`" (regexp-quote root)) "~/"))))
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-copy-name)
      (should (equal (current-kill 0) "alpha.txt"))
      (tired-copy-name)
      (should (equal (current-kill 0) "~/alpha.txt"))
      (tired-copy-name)
      (should (equal (current-kill 0) "alpha.txt")))))

(ert-deftest tired-next-line-drops-the-path-form-of-copy-name ()
  "A line motion makes the next copy a name again."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-copy-name)
    (should (equal (current-kill 0) "alpha.txt"))
    (tired-copy-name)
    (should (equal (current-kill 0)
                   (abbreviate-file-name
                    (expand-file-name "alpha.txt" root))))
    (tired-next-line)
    (tired-copy-name)
    (should (equal (current-kill 0) "beta.txt"))))

(ert-deftest tired-previous-line-drops-the-path-form-of-copy-name ()
  "A line motion up makes the next copy a name again."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (tired-copy-name)
    (tired-copy-name)
    (should (equal (current-kill 0)
                   (abbreviate-file-name
                    (expand-file-name "beta.txt" root))))
    (tired-previous-line)
    (tired-copy-name)
    (should (equal (current-kill 0) "alpha.txt"))))

(ert-deftest tired-copy-name-keeps-targets-on-one-line-each ()
  "A selection copies every target in the current form."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (tired-copy-name)
    (should (equal (current-kill 0) "alpha.txt\nbeta.txt"))
    (tired-copy-name)
    (should (equal (current-kill 0)
                   (concat (abbreviate-file-name
                            (expand-file-name "alpha.txt" root))
                           "\n"
                           (abbreviate-file-name
                            (expand-file-name "beta.txt" root)))))))

(ert-deftest tired-copy-path-joins-targets ()
  "Copying paths puts one path per line on the kill ring."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (tired-copy-path)
    (should (equal (current-kill 0)
                   (concat (expand-file-name "alpha.txt" root)
                           "\n"
                           (expand-file-name "beta.txt" root))))))

(ert-deftest tired-copy-relative-path-uses-buffer-directory ()
  "Relative copies drop the shown directory prefix."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (tired-copy-relative-path)
    (should (equal (current-kill 0) "alpha.txt\nbeta.txt"))))

(ert-deftest tired-copy-relative-path-handles-inserted-entries ()
  "Relative copies work inside inserted sections."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (tired-select-toggle)
    (tired-copy-relative-path)
    (should (equal (current-kill 0) "sub/inner.txt"))))

(ert-deftest tired-copy-project-path-uses-project-root ()
  "Project copies are relative to the project root."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (cl-letf (((symbol-function 'tired--project-root)
               (lambda () root)))
      (tired-copy-project-path))
    (should (equal (current-kill 0) "alpha.txt"))))

(ert-deftest tired-copy-project-path-without-project-errors ()
  "Project copies signal an error outside a project."
  (tired-test--with-fixture
    (tired root)
    (require 'project)
    (cl-letf (((symbol-function 'project-current)
               (lambda (&rest _) nil)))
      (should-error (tired-copy-project-path) :type 'user-error))))

(ert-deftest tired-browse-url-of-file-browses-the-targets ()
  "Browsing sends every target path to the browser."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (let (visited)
      (cl-letf (((symbol-function 'browse-url-of-file)
                 (lambda (url &rest _) (push url visited))))
        (tired-browse-url-of-file))
      (should (equal (nreverse visited)
                     (list (expand-file-name "alpha.txt" root)
                           (expand-file-name "beta.txt" root)))))))

(ert-deftest tired-browse-url-of-file-uses-the-secondary-browser ()
  "A prefix argument selects the secondary browser."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let (browser handlers)
      (cl-letf (((symbol-function 'browse-url-of-file)
                 (lambda (&rest _)
                   (setq browser browse-url-browser-function)
                   (setq handlers browse-url-default-handlers))))
        (tired-browse-url-of-file t))
      (should (eq browser browse-url-secondary-browser-function))
      (should-not handlers))))

(ert-deftest tired-browse-url-of-file-browses-the-section-file ()
  "A section row browses the file that holds it."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Intro")
    (let (visited)
      (cl-letf (((symbol-function 'browse-url-of-file)
                 (lambda (url &rest _) (push url visited))))
        (tired-browse-url-of-file))
      (should (equal visited (list (expand-file-name "notes.org" root)))))))

(ert-deftest tired-find-file-visits-the-file ()
  "Opening a file entry visits that file."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-find-file)
    (should (equal (buffer-file-name) (expand-file-name "alpha.txt" root)))
    (kill-buffer (current-buffer))))

(ert-deftest tired-find-file-literally-visits-the-file ()
  "Opening a file entry literally reads it without conversion."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let (visited)
      (cl-letf (((symbol-function 'find-file-literally)
                 (lambda (path &rest _) (push path visited))))
        (tired-find-file-literally))
      (should (equal visited (list (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-find-file-directory-replaces-the-listing ()
  "Opening a directory entry shows it in a Tired buffer."
  (tired-test--with-fixture
    (tired root)
    (let ((origin (current-buffer)))
      (tired-test--goto "sub")
      (tired-find-file)
      (should (derived-mode-p 'tired-mode))
      (should (equal tired--directory
                     (file-name-as-directory (expand-file-name "sub" root))))
      (tired-up-directory)
      (should (eq (current-buffer) origin)))))

(ert-deftest tired-row-carries-the-help-text ()
  "A printed row explains the mouse commands, and its name highlights."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (should (string-match-p "double-click"
                            (get-text-property (point) 'help-echo)))
    ;; The size column and the space after the mode column explain too.
    (let ((last (1- (line-end-position))))
      (should (string-match-p "mouse-2"
                              (get-text-property last 'help-echo))))
    ;; The indent belongs to the row, so a child row explains from the
    ;; left edge too.
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (should (string-match-p "mouse-2"
                            (get-text-property (line-beginning-position)
                                               'help-echo)))
    ;; The pointer highlights the name alone, so a hover shows the file
    ;; name that the row stands for.
    (let ((name (tired--name-region)))
      (should name)
      (should (eq (get-text-property (car name) 'mouse-face) 'highlight))
      (should (eq (get-text-property (1- (cdr name)) 'mouse-face) 'highlight)))
    ;; The indent, the slash and the rest of the line stay plain.
    (should-not (get-text-property (line-beginning-position) 'mouse-face))
    (should-not (get-text-property (1+ (cdr (tired--name-region)))
                                  'mouse-face))
    (should-not (text-property-not-all (1+ (cdr (tired--name-region)))
                                       (line-end-position)
                                       'mouse-face nil))))

(ert-deftest tired-mouse-click-does-not-follow-a-link ()
  "One click moves point, so a marked row is no link."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (should-not (mouse-on-link-p (list (selected-window) (point))))))

(ert-deftest tired-mouse-find-file-other-window-opens-the-clicked-row ()
  "The middle button opens the row under the pointer, not the selection."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (let* ((position (save-excursion
                       (tired-test--goto "alpha.txt")
                       (point)))
           (event (tired-test--click 'mouse-2 position))
           (opened nil))
      (cl-letf (((symbol-function 'tired--open-entry)
                 (lambda (row other-window)
                   (push (list (tired-entry-name row) other-window) opened))))
        (tired-mouse-find-file-other-window event))
      (should (equal opened '(("alpha.txt" t))))
      (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt"))
      (should (tired--selected-p (tired-test--entry "beta.txt"))))))

(ert-deftest tired-mouse-toggle-toggles-the-clicked-row ()
  "A double click inserts the children of a directory and removes them."
  (tired-test--with-fixture
    (tired root)
    (let ((event (tired-test--click
                  'double-mouse-1
                  (save-excursion (tired-test--goto "sub") (point)))))
      (tired-mouse-toggle event)
      (should (member "inner.txt" (tired-test--names)))
      (should (equal (tired-entry-name (tired--row-at-point)) "sub"))
      (tired-mouse-toggle event)
      (should-not (member "inner.txt" (tired-test--names))))))

(ert-deftest tired-mouse-commands-refuse-a-click-outside-a-row ()
  "A click below the last row signals an error instead of acting."
  (tired-test--with-fixture
    (tired root)
    (let ((event (tired-test--click 'mouse-2 (point-max))))
      (should-error (tired-mouse-find-file-other-window event)
                    :type 'user-error)
      (should-error (tired-mouse-toggle event) :type 'user-error))))

(ert-deftest tired-context-menu-lists-the-row-commands ()
  "A right click on a row offers the commands that act on it."
  (skip-unless (require 'mouse nil t))
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let* ((event (tired-test--click 'mouse-3 (point)))
           (menu (tired-context-menu (make-sparse-keymap) event)))
      (should (lookup-key menu [tired-visit]))
      (should (lookup-key menu [tired-rename]))
      (should (lookup-key menu [tired-delete]))
      (should (lookup-key menu [tired-refresh]))
      ;; The command acts on the clicked row, not on the row at point
      ;; when the menu opened.
      (tired-test--goto "beta.txt")
      (call-interactively (lookup-key menu [tired-copy-name]))
      (should (equal (current-kill 0) "alpha.txt")))))

(ert-deftest tired-context-menu-skips-a-click-outside-a-row ()
  "A click below the last row keeps the plain Emacs menu."
  (skip-unless (require 'mouse nil t))
  (tired-test--with-fixture
    (tired root)
    (let* ((event (tired-test--click 'mouse-3 (point-max)))
           (menu (tired-context-menu (make-sparse-keymap) event)))
      (should-not (lookup-key menu [tired-visit]))
      (should-not (lookup-key menu [tired-refresh])))))

(ert-deftest tired-mode-adds-the-context-menu-function ()
  "A Tired buffer carries the context menu function locally."
  (skip-unless (require 'mouse nil t))
  (tired-test--with-fixture
    (tired root)
    (should (memq #'tired-context-menu context-menu-functions))))

(ert-deftest tired-refresh-prunes-deleted-selection ()
  "Refresh drops selected entries that no longer exist."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (delete-file (expand-file-name "beta.txt" root))
    (tired-refresh)
    (should-not tired--selection)
    (should-not (member "beta.txt" (tired-test--names)))))

(ert-deftest tired-refresh-keeps-a-collapsed-selection ()
  "A selected collapsed leaf survives a refresh.
No table holds the levels of a collapsed chain, so the prune reads
the displayed rows for a path that its parent table misses."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/file.txt" root)
      (insert "abc"))
    (tired root)
    (let ((leaf (expand-file-name "chain/a/b/file.txt" root)))
      (should (member "chain/a/b/file.txt" (tired-test--names)))
      (tired-test--goto "chain/a/b/file.txt")
      (tired-select-toggle)
      (should (equal tired--selection (list leaf)))
      (with-temp-file (expand-file-name "later.txt" root)
        (insert "new"))
      (tired-refresh)
      (should (equal tired--selection (list leaf)))
      (should (member "chain/a/b/file.txt" (tired-test--names))))))

(ert-deftest tired-refresh-prunes-a-deleted-collapsed-leaf ()
  "A collapsed leaf that left the disk drops out of the selection."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/file.txt" root)
      (insert "abc"))
    (tired root)
    (tired-test--goto "chain/a/b/file.txt")
    (tired-select-toggle)
    (delete-file (expand-file-name "chain/a/b/file.txt" root))
    (tired-refresh)
    (should-not tired--selection)))

(ert-deftest tired-refresh-keeps-a-filtered-out-selection ()
  "A selection that the filter hides survives a refresh."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (setq tired--filter "alpha")
    (with-temp-file (expand-file-name "later.txt" root)
      (insert "new"))
    (tired-refresh)
    (should (equal tired--selection
                   (list (expand-file-name "beta.txt" root))))))

(ert-deftest tired-refresh-keeps-a-narrowed-selection ()
  "A selection that the narrow snapshot shows survives a refresh."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-narrow-to-selection)
    (with-temp-file (expand-file-name "later.txt" root)
      (insert "new"))
    (tired-refresh)
    (should (equal tired--selection
                   (list (expand-file-name "alpha.txt" root))))
    (should (member "alpha.txt" (tired-test--names)))))

(ert-deftest tired-copy-path-reads-a-section-of-a-collapsed-file ()
  "A section of a collapsed chain names its file as a target."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/file.el" root)
      (insert "(defun chain-foo (a) a)\n"))
    (tired root)
    (tired-test--goto "chain/a/b/file.el")
    (tired-expand-file)
    (tired-test--goto-section "defun chain-foo")
    (tired-copy-path)
    (should (equal (car kill-ring)
                   (expand-file-name "chain/a/b/file.el" root)))))

(ert-deftest tired-refresh-survives-a-vanished-directory ()
  "A shown directory that left the disk leaves an empty listing.
An external move takes the whole directory away, and the
`tired--auto-revert-now' timer must print no error then.  A later
refresh of the directory that came back fills the rows again."
  (tired-test--with-fixture
    (let* ((buffer (tired root))
           (moved (concat (directory-file-name root) "-moved")))
      (should (= 5 (length (tired-test--names))))
      (unwind-protect
          (progn
            (rename-file (directory-file-name root) moved)
            (let ((tired-auto-revert t))
              (with-current-buffer buffer
                (tired--auto-revert-now buffer)))
            (with-current-buffer buffer
              (should-not (tired-test--names))
              (should (equal (list (cons (tired--path-key root) nil))
                             (tired--shown-stamps)))))
        (when (file-directory-p moved)
          (rename-file moved (directory-file-name root))))
      (with-current-buffer buffer
        (tired-refresh)
        (should (= 5 (length (tired-test--names)))))
      (kill-buffer buffer))))

(ert-deftest tired-refresh-keeps-an-unchanged-listing ()
  "A refresh of a directory that did not change prints no row again.
The read still runs, because a write to a file inside the directory
leaves the stamp of the directory alone."
  (tired-test--with-fixture
    (tired root)
    (let ((prints 0)
          (reads 0)
          (tabulated (symbol-function 'tabulated-list-print))
          (attributes (symbol-function 'directory-files-and-attributes)))
      (cl-letf (((symbol-function 'tabulated-list-print)
                 (lambda (&rest args)
                   (setq prints (1+ prints))
                   (apply tabulated args)))
                ((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest args)
                   (setq reads (1+ reads))
                   (apply attributes args))))
        (tired-refresh))
      (should (= 0 prints))
      (should (= 1 reads)))))

(ert-deftest tired-refresh-carries-a-written-file-size ()
  "A write to an existing file reaches its row on a refresh.
The write changes no stamp of the directory that holds the file, so
a refresh that trusts the stamps alone keeps the old size."
  (tired-test--with-fixture
    (tired-test--write "log.txt" "")
    (tired root)
    (should (= 0 (tired-entry-size (tired-test--entry "log.txt"))))
    (tired-test--write "log.txt" "0123456789")
    (tired-refresh)
    (should (= 10 (tired-entry-size (tired-test--entry "log.txt"))))
    (should (string-match-p
             "log.txt +10 "
             (save-excursion
               (goto-char (point-min))
               (search-forward "log.txt")
               (buffer-substring-no-properties
                (line-beginning-position) (line-end-position)))))))

(ert-deftest tired-revert-carries-a-written-file-size ()
  "A revert carries a write to a file that the listing still shows."
  (tired-test--with-fixture
    (tired-test--write "log.txt" "")
    (let ((buffer (tired-noselect root)))
      (with-current-buffer buffer
        (tired-test--write "log.txt" "0123456789")
        (revert-buffer-quick)
        (should (= 10 (tired-entry-size (tired-test--entry "log.txt"))))
        (tired-test--write "log.txt" "0123456789abcde")
        (revert-buffer)
        (should (= 15 (tired-entry-size (tired-test--entry "log.txt"))))))))

(ert-deftest tired-refresh-re-reads-a-changed-listing ()
  "A child that arrived reaches the listing through a refresh."
  (tired-test--with-fixture
    (tired root)
    (tired-test--write "arrived.txt" "x")
    (tired-refresh)
    (should (member "arrived.txt" (tired-test--names)))))

(ert-deftest tired-refresh-option-re-reads-every-time ()
  "The option turns the keep for an unchanged listing off."
  (tired-test--with-fixture
    (tired root)
    (let ((tired-refresh-keeps-an-unchanged-listing nil)
          (reads 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest args)
                   (setq reads (1+ reads))
                   (apply original args))))
        (tired-refresh))
      (should (> reads 0)))))

(ert-deftest tired-refresh-notices-a-child-inside-a-chain ()
  "A new child deep in a collapsed chain breaks the row of the chain."
  (tired-test--with-fixture
    (make-directory (expand-file-name "deep/a/b" root) t)
    (tired-test--write "deep/a/b/only.txt" "x")
    (tired root)
    (should (member "deep/a/b/only.txt" (tired-test--names)))
    (tired-test--write "deep/a/b/other.txt" "x")
    (tired-refresh)
    (should (member "deep/a/b" (tired-test--names)))))

(ert-deftest tired-refresh-keeps-sort-and-point ()
  "Refresh keeps the sort order and the entry at point."
  (tired-test--with-fixture
    (tired root)
    (tired--sort-by-column 'size 'reverse)
    (tired-test--goto "link")
    (tired-refresh)
    (should (equal (tired-entry-name (tired--row-at-point)) "link"))
    (should (eq 'size tired--sort-key))
    (should tired--sort-flip)))

(ert-deftest tired-noselect-leaves-point-on-the-first-row ()
  "A command that opens a listing puts point on its first row.
An empty buffer stands at its end as well as at its start, so the
first print must not read that position as one below the last row."
  (tired-test--with-fixture
    (tired root)
    (should (tired-entry-p (tired--row-at-point)))
    (should (= 1 (line-number-at-pos)))))

(ert-deftest tired-refresh-keeps-a-point-below-the-last-row ()
  "A change on the disk never moves point to the first line.
The printer closes the listing with an empty line, and a line motion
stops there.  That line holds no row, so the print has no entry id to
remember, and it would move point to the first line."
  (tired-test--with-fixture
    (tired root)
    (tired-goto-last-entry)
    (tired-next-line)
    (should-not (tired--row-at-point))
    (tired-test--write "alpha.txt" "changed content")
    (tired-refresh)
    (should-not (tired--row-at-point))
    (should (eobp))))

(ert-deftest tired-refresh-holds-a-point-below-a-shortened-listing ()
  "A refresh keeps a point below the last row on the last line.
It never climbs to the first line, even when a removal takes the
last row away."
  (tired-test--with-fixture
    (tired root)
    (tired-goto-last-entry)
    (tired-next-line)
    (should-not (tired--row-at-point))
    (delete-file (expand-file-name "beta.txt" root))
    (tired-refresh)
    (should-not (tired--row-at-point))
    (should (eobp))))

(ert-deftest tired-refresh-leaves-a-point-below-a-grown-listing ()
  "A listing that gained rows keeps point below the last row.
Point named no row, so a redraw leaves it on no row: it never lands
on a row that arrived under the cursor, which a later command would
act on."
  (tired-test--with-fixture
    (tired root)
    (goto-char (point-max))
    (should-not (tired--row-at-point))
    (tired-test--write "arrived.txt" "x")
    (tired-refresh)
    (should-not (tired--row-at-point))
    (should (eobp))))

(ert-deftest tired-redraw-keeps-a-mark-below-the-last-row ()
  "A redraw keeps a mark that stood below the last row.
The mark carries no row id either, so the erase would otherwise
leave it on the first line and flip the region."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (push-mark (point-max) t t)
    (tired--redraw)
    (should (= (mark t) (point-max)))
    (should (equal "alpha.txt" (tired-entry-name (tired--row-at-point))))))

(ert-deftest tired-redraw-keeps-a-window-point-below-the-last-row ()
  "A redraw of a background window holds a point that names no row.
The view of that window records that point stood below the last row,
so a reprint puts point back there instead of on the first line."
  (tired-test--with-fixture
    (tired root)
    (let* ((listing (selected-window))
           (other (split-window)))
      (unwind-protect
          (progn
            (set-window-buffer other (get-buffer-create " *tired-test-other*"))
            (select-window other)
            (with-current-buffer (window-buffer listing)
              (tired-goto-last-entry)
              (tired-next-line)
              (set-window-point listing (point))
              (should-not (tired--row-at (window-point listing)))
              (tired--redraw listing)
              (should (eobp))
              (should (= (window-point listing) (point-max)))))
        (when (window-live-p other)
          (delete-window other))
        (when (get-buffer " *tired-test-other*")
          (kill-buffer " *tired-test-other*"))))))

(ert-deftest tired-name-cell-shows-symlink-target ()
  "The name column of a symlink shows its target."
  (tired-test--with-fixture
    (tired root)
    (let ((cell (tired--name-cell (tired-test--entry "link"))))
      (should (string-match-p " -> alpha\\.txt\\'" cell)))
    (should (string-suffix-p "/"
                             (tired--name-cell (tired-test--entry "sub"))))))

(ert-deftest tired-name-cell-shows-a-shorthand-target ()
  "`tired-shorthand-rules' shortens the target text of a symbolic link.
The first rule that matches wins, and the rest of the target stays."
  (tired-test--with-fixture
    (tired root)
    (let ((tired-shorthand-rules '(("\\`alpha" . "@a/"))))
      (should (string-match-p " -> @a/\\.txt\\'"
                              (tired--name-cell (tired-test--entry "link")))))
    (let ((tired-shorthand-rules '(("\\`nomatch" . "@x/"))))
      (should (string-match-p " -> alpha\\.txt\\'"
                              (tired--name-cell (tired-test--entry "link")))))
    (should (string-match-p " -> alpha\\.txt\\'"
                            (tired--name-cell (tired-test--entry "link"))))))

(ert-deftest tired-shorten-path-applies-the-first-matching-rule ()
  "`tired-shorten-path' applies the first matching rule alone.
A list with no match and a nil list return the path unchanged, and
the symlink helper delegates to the public function."
  (let ((tired-shorthand-rules '(("\\`/nix/store/" . "store/")
                                 ("\\`/nix/store" . "second/"))))
    (should (equal (tired-shorten-path "/nix/store/abc-source/x")
                   "store/abc-source/x"))
    (should (equal (tired--shorthand-target "/nix/store/abc-source/x")
                   "store/abc-source/x")))
  (let ((tired-shorthand-rules '(("\\`nomatch" . "@x/"))))
    (should (equal (tired-shorten-path "/a/b") "/a/b")))
  (let ((tired-shorthand-rules nil))
    (should (equal (tired-shorten-path "/a/b") "/a/b"))))

(ert-deftest tired-mode-map-offers-a-menu ()
  "The mode map holds a Tired menu bar entry.
The menu names the file commands that a reader cannot find from the
key map alone."
  (let ((menu (lookup-key tired-mode-map [menu-bar tired])))
    (should (keymapp menu))
    (should (equal (cadr menu) "Tired"))
    (should (seq-some (lambda (item)
                        (and (consp item)
                             (eq (nth 3 item) 'tired-delete)))
                      (cdr menu)))))

(ert-deftest tired-commands-take-no-printable-key ()
  "A command that changes the disk takes `M-x', the menu or a keysym.
The mode map holds no printable key for a command that renames,
deletes or toggles a tree, so a stray key cannot reach one.  The
commands that the menu names keep that entry alone, and
`tired-undo' and `tired-redo' take their keysyms alone."
  (dolist (case '((tired-clear-caches . none)
                  (tired-compute-sizes . none)
                  (tired-project . none)
                  (tired-edit-names . none)
                  (tired-commit-edits . none)
                  (tired-abort-edits . none)
                  (tired-insert-subdir . menu)
                  (tired-expand-file . menu)
                  (tired-collapse-file . menu)
                  (tired-close-fold . menu)
                  (tired-magit-status . menu)
                  (tired-delete-now . menu)
                  (tired-undo . [undo])
                  (tired-redo . [redo])))
    (ert-info ((format "%s" (car case)))
      (let ((keys (where-is-internal (car case) tired-mode-map)))
        (should (commandp (car case)))
        (pcase (cdr case)
          ('none
           (should-not keys))
          ('menu
           (should keys)
           (should (seq-every-p (lambda (key) (eq 'menu-bar (aref key 0)))
                                keys)))
          (keysym
           (should (equal (list keysym) keys))))))))

(ert-deftest tired-command-opens-a-listing ()
  "The `tired' command opens the listing of the directory it gets."
  (tired-test--with-fixture
    (should (commandp 'tired))
    (let ((buffer (tired (directory-file-name root))))
      (should (eq buffer (current-buffer)))
      (should (derived-mode-p 'tired-mode))
      (should (equal tired--directory root)))))

(ert-deftest tired-directory-name-cell-paints-its-slash ()
  "The slash of a directory row takes `shadow'."
  (tired-test--with-fixture
    (tired root)
    (let ((cell (tired--name-cell (tired-test--entry "sub"))))
      (should (string-suffix-p "/" cell))
      (should (eq 'shadow
                  (get-text-property (1- (length cell)) 'face cell)))
      (should (eq 'shadow
                  (get-text-property (1- (length cell)) 'font-lock-face cell))))))

(ert-deftest tired-removed-faces-stay-undefined ()
  "The Dired and overlay wrappers are gone, so the built-ins show direct."
  (dolist (face '(tired-directory-face
                  tired-directory-suffix-face
                  tired-symlink-face
                  tired-symlink-target-face
                  tired-broken-symlink-face
                  tired-special-face
                  tired-ignored-face
                  tired-perm-write-face
                  tired-selected-face
                  tired-flagged-deletion))
    (should-not (facep face))))

(ert-deftest tired-name-cell-fontifies-names-like-dired ()
  "Directory, symlink and special names get the Dired face mapping."
  (tired-test--with-fixture
    (tired root)
    (should (eq 'dired-directory
                (tired-test--cell-face (tired-test--entry "sub"))))
    (should (eq 'dired-symlink
                (tired-test--cell-face (tired-test--entry "link"))))
    (should-not (tired-test--cell-face (tired-test--entry "alpha.txt")))
    (should (eq 'dired-special
                (tired--name-face
                 (tired--entry-create :name "fifo" :type 'special))))))

(ert-deftest tired-mode-cell-dims-the-expected-bits ()
  "A cell that holds the bits of its type takes `dired-ignored'."
  (let ((tired-short-mode nil))
    (dolist (case '((file "-rw-r--r--")
                    (directory "drwxr-xr-x")
                    (symlink "lrwxrwxrwx")))
      (let ((cell (tired--mode-cell
                   (tired--entry-create :name "x"
                                        :type (car case)
                                        :mode (cadr case)))))
        (should (equal (cadr case) cell))
        (should (eq 'dired-ignored (get-text-property 0 'face cell)))
        (should (eq 'dired-ignored
                    (get-text-property 0 'font-lock-face cell)))
        (should (eq 'dired-ignored (get-text-property 9 'face cell)))
        (should (eq 'dired-ignored (get-text-property 5 'face cell))))))
  (let ((tired-short-mode t))
    (dolist (case '((file "-rw-r--r--")
                    (directory "drwxr-xr-x")
                    (symlink "lrwxrwxrwx")))
      (let ((cell (tired--mode-cell
                   (tired--entry-create :name "x"
                                        :type (car case)
                                        :mode (cadr case)))))
        (should (= 3 (length cell)))
        (should (eq 'dired-ignored (get-text-property 0 'face cell)))))))

(ert-deftest tired-mode-cell-keeps-a-deviating-mode-plain ()
  "A mode that departs from the expectation of its type stays plain."
  (let ((tired-short-mode nil))
    (dolist (case '((file "-rwxr-xr-x")
                    (file "-rw-rw-r--")
                    (directory "drwxrwxr-x")
                    (symlink "lrwxr-xr-x")
                    (special "prw-r--r--")
                    (file "-rwsr-xr-x")))
      (let ((cell (tired--mode-cell
                   (tired--entry-create :name "x"
                                        :type (car case)
                                        :mode (cadr case)))))
        (should-not (get-text-property 0 'face cell)))))
  (let ((tired-short-mode t))
    (dolist (case '((file "-rwxr-xr-x")
                    (file "-rw-rw-r--")
                    (directory "drwxrwxr-x")
                    (symlink "lrwxr-xr-x")
                    (special "prw-r--r--")))
      (let ((cell (tired--mode-cell
                   (tired--entry-create :name "x"
                                        :type (car case)
                                        :mode (cadr case)))))
        (should-not (get-text-property 0 'face cell))))))

(ert-deftest tired-mode-cell-paints-group-and-world-write ()
  "A group- or world-writable mode paints its `w' alone."
  (let ((tired-short-mode nil))
    (let ((group (tired--mode-cell
                  (tired--entry-create :name "a" :type 'file
                                       :mode "-rw-rw-r--")))
          (world (tired--mode-cell
                  (tired--entry-create :name "b" :type 'file
                                       :mode "-rw-r--rw-"))))
      (should (eq 'dired-perm-write
                  (get-text-property 5 'face group)))
      (should (eq 'dired-perm-write
                  (get-text-property 5 'font-lock-face group)))
      (should-not (get-text-property 2 'face group))
      (should-not (get-text-property 8 'face group))
      (should (eq 'dired-perm-write
                  (get-text-property 8 'face world)))
      (should (eq 'dired-perm-write
                  (get-text-property 8 'font-lock-face world)))
      (should-not (get-text-property 5 'face world)))))

(ert-deftest tired-mode-cell-keeps-an-unwritable-mode-plain ()
  "Only a `-' or a `d' row paints a write bit, as the Dired rule does."
  (let ((tired-short-mode nil))
    (should-not (get-text-property
                 5 'face
                 (tired--mode-cell
                  (tired--entry-create :name "link" :type 'symlink
                                       :mode "lrwxr-xr-x"))))
    (should-not (get-text-property
                 5 'face
                 (tired--mode-cell
                  (tired--entry-create :name "fifo" :type 'special
                                       :mode "prw-rw-rw-"))))
    (should (eq 'dired-perm-write
                (get-text-property
                 5 'face
                 (tired--mode-cell
                  (tired--entry-create :name "sub" :type 'directory
                                       :dirp t
                                       :mode "drwxrwxr-x"))))))
  (should (equal "" (tired--mode-cell
                      (tired--entry-create :name "n" :type 'file)))))

(ert-deftest tired-mode-octal-reads-the-permission-bits ()
  "A mode string turns into its octal number."
  (should (= #o755 (tired--mode-octal "-rwxr-xr-x")))
  (should (= #o644 (tired--mode-octal "-rw-r--r--")))
  (should (= #o777 (tired--mode-octal "lrwxrwxrwx")))
  (should (= #o4755 (tired--mode-octal "-rwsr-xr-x")))
  (should (= #o2755 (tired--mode-octal "-rwxr-sr-x")))
  (should (= #o4644 (tired--mode-octal "-rwSr--r--")))
  (should (= #o1777 (tired--mode-octal "drwxrwxrwt")))
  (should (= #o1754 (tired--mode-octal "drwxr-xr-T")))
  (should-not (tired--mode-octal nil))
  (should-not (tired--mode-octal "drwx")))

(ert-deftest tired-mode-cell-prints-octal-by-default ()
  "The short form prints the octal number and paints nothing."
  (let ((tired-short-mode t))
    (let ((cell (tired--mode-cell
                 (tired--entry-create :name "a" :type 'file
                                      :mode "-rw-rw-r--"))))
      (should (equal "664" cell))
      (should-not (get-text-property 0 'face cell)))
    (should (equal "777" (tired--mode-cell
                           (tired--entry-create :name "link"
                                                :type 'symlink
                                                :mode "lrwxrwxrwx"))))
    (should (equal "4755" (tired--mode-cell
                            (tired--entry-create :name "s" :type 'file
                                                 :mode "-rwsr-xr-x"))))
    (should (equal "" (tired--mode-cell
                        (tired--entry-create :name "n" :type 'file))))))

(ert-deftest tired-mode-column-aligns-right-in-the-short-form ()
  "The short form takes four places and aligns right.
The fourth digit of a set-user-ID file stays inside the column, so
the last digit of `4755' lines up with `755'."
  (let ((tired-short-mode t))
    (let ((column (aref (tired--format 20) 4)))
      (should (= 4 (nth 1 column)))
      (should (plist-get (nthcdr 3 column) :right-align)))
    (should (= 43 (tired--fixed-column-width)))
    (should (<= (string-width
                 (tired--mode-cell
                  (tired--entry-create :name "s" :type 'file
                                       :mode "-rwsr-xr-x")))
                4)))
  (let ((tired-short-mode nil))
    (should (= 10 (nth 1 (aref (tired--format 20) 4))))
    (should (= 49 (tired--fixed-column-width)))))

(ert-deftest tired-mode-sort-value-reads-the-permission-bits ()
  "A mode sort compares the octal number, not the long string."
  (let ((tired--sort-key 'mode))
    (should (= #o755 (tired--sort-value
                      (tired--entry-create :name "a" :type 'file
                                           :mode "-rwxr-xr-x"))))
    (should (= #o700 (tired--sort-value
                      (tired--entry-create :name "b" :type 'file
                                           :mode "-rwx------"))))
    (should-not (tired--sort-value
                 (tired--entry-create :name "c" :type 'file)))))

(ert-deftest tired-size-cell-stays-empty-by-default ()
  "A directory shows no size unless `tired-directory-size' is on."
  (tired-test--with-fixture
    (tired root)
    (should-not (default-value 'tired-directory-size))
    (should (equal "" (tired--size-cell (tired-test--entry "sub"))))
    (should (equal (file-size-human-readable 3)
                   (tired--size-cell (tired-test--entry "alpha.txt"))))))

(ert-deftest tired-size-cell-stays-empty-for-a-symbolic-link ()
  "A symlink shows no size, because its byte count is the target text.
The file system reports the length of the target string, so the column
would state a number that reads like the size of the target."
  (tired-test--with-fixture
    (tired root)
    (should (equal "" (tired--size-cell (tired-test--entry "link"))))
    (should (equal "" (tired--size-cell
                       (tired--entry-create :name "dir-link"
                                            :type 'symlink
                                            :size 14
                                            :link "/usr/share/doc"))))
    (should (equal "" (aref (tired--row (tired-test--entry "link") 0) 1)))))

(ert-deftest tired-size-cell-skips-a-remote-directory ()
  "A remote directory shows no total, because the walk would cross the network."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (original (symbol-function 'file-remote-p)))
      (tired root)
      (cl-letf (((symbol-function 'file-remote-p)
                 (lambda (name &rest args)
                   (if (string-prefix-p "/ssh:" name)
                       "/ssh:"
                     (apply original name args)))))
        (should (equal ""
                       (tired--size-cell
                        (tired--entry-create :name "sub"
                                             :path "/ssh:host:/tmp/sub"
                                             :type 'directory
                                             :dirp t))))
        (should-not (tired--queue-job
                     'size (tired--path-key "/ssh:host:/tmp/sub")))
        (should (tired--queue-job
                 'size (tired--path-key (expand-file-name "sub" root))))))))

(ert-deftest tired--size-excluded-p-matches-the-absolute-name ()
  "An exclude rule matches the absolute name with and without a slash.
A rule that ends in a slash covers a whole subtree, and a rule that
ends in a string-end anchor covers one directory alone."
  (let ((tired-directory-size-exclude '("/mnt/store/" "/tmp/one\\'")))
    (should (tired--size-excluded-p "/mnt/store"))
    (should (tired--size-excluded-p "/mnt/store/"))
    (should (tired--size-excluded-p "/mnt/store/deep/leaf"))
    (should (tired--size-excluded-p "/tmp/one"))
    (should-not (tired--size-excluded-p "/tmp/one/deep"))
    (should-not (tired--size-excluded-p "/mnt/other"))
    (should-not (tired--size-excluded-p nil))))

(ert-deftest tired-size-cell-skips-an-excluded-directory ()
  "An excluded directory shows no total, takes no walk and adds no byte.
The walk of a parent directory leaves the whole subtree out of its
sum, so a mounted directory costs nothing even from above."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-exclude
           (list (concat (regexp-quote root) "sub/"))))
      (tired root)
      (tired-test--flush-sizes)
      (should (equal "" (tired--size-cell (tired-test--entry "sub"))))
      (should-not (tired--directory-total (expand-file-name "sub" root)))
      (should-not (tired--queue-job
                   'size (tired--path-key (expand-file-name "sub" root))))
      (tired--size-enqueue (tired--path-key root) root)
      (tired-test--flush-sizes)
      ;; alpha.txt, beta.txt and .hidden alone, because the walk of the
      ;; root pushes no frame for the excluded subtree.
      (should (equal 44 (tired--directory-total root))))))

(ert-deftest tired-excluded-directory-counts-as-non-empty ()
  "An excluded directory keeps the directory face and adds no byte.
No walk reads it, so the empty-directory mark cannot know its size."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-exclude
           (list (concat (regexp-quote root) "sub/"))))
      (tired root)
      (should-not (tired--directory-empty-p (expand-file-name "sub" root)))
      (should (eq 'dired-directory
                  (tired-test--cell-face (tired-test--entry "sub"))))
      (should (zerop (tired--entry-size (tired-test--entry "sub")))))))

(ert-deftest tired-size-cell-sums-a-directory-recursively ()
  "With `tired-directory-size' on, a directory sums its files."
  (tired-test--with-fixture
    (let ((tired-directory-size t))
      (tired root)
      (tired-test--flush-sizes)
      (should (equal (file-size-human-readable 9)
                     (tired--size-cell (tired-test--entry "sub"))))
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root))))
      (tired--size-enqueue (tired--path-key root) root)
      (tired-test--flush-sizes)
      (should (equal 53 (tired--directory-total root))))))

(ert-deftest tired--size-walk-reads-each-directory-once ()
  "One walk reads each nested directory once, and a second pass reads nothing."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (listed 0)
          (calls 0)
          (original-names (symbol-function 'directory-files))
          (original (symbol-function 'directory-files-and-attributes)))
      (tired root)
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (&rest args)
                   (setq listed (1+ listed))
                   (apply original-names args)))
                ((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest args)
                   (setq calls (1+ calls))
                   (apply original args))))
        (tired-test--flush-sizes)
        (should (equal 9 (tired--directory-total
                          (expand-file-name "sub" root))))
        ;; The child and its grandchild, once each.  The link back to
        ;; the root stays unfollowed.
        (should (= 2 listed))
        (should (= 2 calls))
        (tired--redraw)
        (tired-test--flush-sizes)
        (should (= 2 listed))
        (should (= 2 calls))))))

(ert-deftest tired--path-key-needs-no-truename ()
  "The size memo keys on the absolute name, not on a resolved link."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (resolved 0))
      (should (equal (directory-file-name root) (tired--path-key root)))
      (should (equal (expand-file-name "sub" root)
                     (tired--path-key (expand-file-name "sub/" root))))
      (tired root)
      (cl-letf (((symbol-function 'file-truename)
                 (lambda (&rest _) (setq resolved (1+ resolved)) 'never)))
        (tired--queue-run))
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root))))
      (should (= 0 resolved)))))

(ert-deftest tired-redraw-reuses-the-size-memo ()
  "A redraw after a redraw reads no directory twice."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (calls 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (tired root)
      (tired-test--flush-sizes)
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest args)
                   (setq calls (1+ calls))
                   (apply original args))))
        (tired--redraw)
        (tired--redraw)
        (tired-test--flush-sizes)
        (should (= 0 calls))))))

(ert-deftest tired-refresh-rewalks-a-young-size-total ()
  "A refresh recomputes a young total, and a plain redraw reuses it.
The refresh reads the disk, so a total that `tired-size-cache-ttl'
still covers can hide a file that arrived after its walk."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (reads 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (tired root)
      (tired-test--flush-sizes)
      (with-temp-file (expand-file-name "sub/inner.txt")
        (insert (make-string 100 ?y)))
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest args)
                   (setq reads (1+ reads))
                   (apply original args))))
        (tired--redraw)
        (tired-test--flush-sizes)
        (should (= 0 reads))
        (tired-refresh)
        (tired-test--flush-sizes)
        (should (> reads 0)))
      (should (equal (file-size-human-readable 104)
                     (tired--size-cell (tired-test--entry "sub")))))))

(ert-deftest tired-size-walk-is-on-by-default ()
  "The recursive directory size walk runs unless the user turns it off."
  (should (default-value 'tired-directory-size-walk)))

(ert-deftest tired-size-walk-off-queues-no-walk ()
  "A nil `tired-directory-size-walk' queues no walk and reads no directory.
The size cell stays empty, the empty-directory mark stays plain and
no directory reaches a byte total."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-walk nil)
          (calls 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (tired root)
      (should-not (tired-test--queued-jobs 'size))
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest args)
                   (setq calls (1+ calls))
                   (apply original args))))
        (tired-test--flush-sizes)
        (should (= 0 calls))
        (tired--redraw)
        (tired-test--flush-sizes)
        (should (= 0 calls)))
      (should-not (tired-test--queued-jobs 'size))
      (should (equal "" (tired--size-cell (tired-test--entry "sub"))))
      (should-not (tired--directory-total (expand-file-name "sub" root)))
      (should (zerop (tired--entry-size (tired-test--entry "sub"))))
      (tired--size-enqueue (tired--path-key root) root)
      (should-not (tired-test--queued-jobs 'size)))))

(ert-deftest tired-size-walk-off-after-setq-keeps-a-cached-total ()
  "A plain binding keeps a total that a walk computed before it.
No setter runs, so the memo table still serves the size cell, and a
refresh queues no new walk while the option holds."
  (tired-test--with-fixture
    (let ((tired-directory-size t))
      (tired root)
      (tired-test--flush-sizes)
      (let ((tired-directory-size-walk nil))
        (tired-refresh)
        (tired-test--flush-sizes)
        (should-not (tired-test--queued-jobs 'size)))
      (should (equal (file-size-human-readable 9)
                     (tired--size-cell (tired-test--entry "sub"))))
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root)))))))

(ert-deftest tired-size-walk-setter-empties-the-cache ()
  "Turning `tired-directory-size-walk' off empties the walk caches.
The setter drops every total and every child count, and it redraws
every Tired buffer, so the printed size cell empties at once."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (original (default-value 'tired-directory-size-walk)))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "sub/big.txt")
              (insert (make-string 4096 ?x)))
            (tired root)
            (tired-test--flush-sizes)
            (should (equal (file-size-human-readable 4105)
                           (tired--size-cell (tired-test--entry "sub"))))
            (should (save-excursion
                      (goto-char (point-min))
                      (search-forward (file-size-human-readable 4105)
                                      nil t)))
            (tired--size-walk-set 'tired-directory-size-walk nil)
            (should (zerop (hash-table-count tired--size-cache)))
            (should (zerop (hash-table-count tired--child-cache)))
            (should-not (tired--directory-total
                         (expand-file-name "sub" root)))
            (should (equal "" (tired--size-cell (tired-test--entry "sub"))))
            (should (zerop (tired--entry-size (tired-test--entry "sub"))))
            (should-not (save-excursion
                          (goto-char (point-min))
                          (search-forward (file-size-human-readable 4105)
                                          nil t))))
        (set-default 'tired-directory-size-walk original)))))

(ert-deftest tired-size-walk-setter-drops-and-restarts-walks ()
  "The Custom setter drops the queued walks and queues a shown listing.
A `setopt' therefore takes effect without a refresh."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (original (default-value 'tired-directory-size-walk)))
      (unwind-protect
          (progn
            (tired root)
            (should (tired-test--queued-jobs 'size))
            (tired--size-walk-set 'tired-directory-size-walk nil)
            (should-not (tired-test--queued-jobs 'size))
            (tired--size-walk-set 'tired-directory-size-walk t)
            (should (tired-test--queued-jobs 'size)))
        (set-default 'tired-directory-size-walk original)))))

(ert-deftest tired-size-walk-setter-defers-a-hidden-listing ()
  "A hidden listing keeps its deferred state across a disable and enable.
Its next display then starts the walk that the option asks for."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (original (default-value 'tired-directory-size-walk)))
      (unwind-protect
          (tired-test--with-deferred-sizes
            (tired root)
            (should tired--size-deferred)
            (tired--size-walk-set 'tired-directory-size-walk nil)
            (should-not tired--size-deferred)
            (tired--size-walk-set 'tired-directory-size-walk t)
            (should tired--size-deferred)
            (should-not (tired-test--queued-jobs 'size))
            (let ((tired-test--window-shown t))
              (tired--window-buffer-changed (selected-window))
              (should (timerp tired--size-timer))
              (cancel-timer tired--size-timer)
              (tired--size-redraw (current-buffer))
              (tired-test--flush-sizes)
              (should (equal (file-size-human-readable 9)
                             (tired--size-cell (tired-test--entry "sub"))))))
        (set-default 'tired-directory-size-walk original)))))

(ert-deftest tired-compute-sizes-fills-the-cache-with-the-walk-off ()
  "A manual walk reads the shown directories while the option is nil.
The walk stores the totals that the option stops Tired from
computing, so the column keeps them after the idle pass."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-walk nil))
      (tired root)
      (should-not (tired-test--queued-jobs 'size))
      (tired-compute-sizes)
      (should (tired-test--queued-jobs 'size))
      (tired-test--flush-sizes)
      (should (equal (file-size-human-readable 9)
                     (tired--size-cell (tired-test--entry "sub"))))
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root))))
      ;; The reprint that follows the walk queues nothing, because the
      ;; binding that allowed the walk ended with the command.
      (should-not (tired-test--queued-jobs 'size)))))

(ert-deftest tired-compute-sizes-keeps-its-total-across-a-refresh ()
  "A refresh reads the total that the manual walk stored.
The option stays nil, so the refresh queues no new walk, and the
young total serves the size cell."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-walk nil))
      (tired root)
      (tired-compute-sizes)
      (tired-test--flush-sizes)
      (tired-refresh)
      (should-not (tired-test--queued-jobs 'size))
      (should (equal (file-size-human-readable 9)
                     (tired--size-cell (tired-test--entry "sub")))))))

(ert-deftest tired-compute-sizes-reuses-a-young-total ()
  "A young cached total costs no walk."
  (tired-test--with-fixture
    (let ((tired-directory-size t))
      (tired root)
      (tired-test--flush-sizes)
      (should (equal (file-size-human-readable 9)
                     (tired--size-cell (tired-test--entry "sub"))))
      (tired-compute-sizes)
      (should-not (tired-test--queued-jobs 'size)))))

(ert-deftest tired-compute-sizes-forces-a-young-total ()
  "The prefix argument recomputes a total that the cache still holds."
  (tired-test--with-fixture
    (let ((tired-directory-size t))
      (tired root)
      (tired-test--flush-sizes)
      (with-temp-file (expand-file-name "sub/fresh.txt")
        (insert (make-string 91 ?y)))
      (tired-compute-sizes)
      (should-not (tired-test--queued-jobs 'size))
      (tired-compute-sizes t)
      (should (tired-test--queued-jobs 'size))
      (tired-test--flush-sizes)
      (should (equal (file-size-human-readable 100)
                     (tired--size-cell (tired-test--entry "sub")))))))

(ert-deftest tired-compute-sizes-queues-for-a-hidden-listing ()
  "A hidden listing takes the walk that the command asks for.
The walk leaves `tired--size-deferred' set, so the display that
follows reprints the buffer and the total reaches the printed row."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-walk nil))
      (tired-test--with-deferred-sizes
        (with-current-buffer (tired-noselect root)
          (should-not (tired-test--queued-jobs 'size))
          (tired-compute-sizes)
          (should (tired-test--queued-jobs 'size))
          (tired-test--flush-sizes)
          (should (equal 9 (tired--directory-total
                            (expand-file-name "sub" root))))
          ;; The reprint of a buffer that no window shows prints
          ;; nothing, so the row still shows no size.
          (should (equal "" (tired-test--printed-size "sub")))
          (should tired--size-deferred)
          ;; The display arms the redraw that prints the cached total.
          (let ((tired-test--window-shown t))
            (set-window-buffer (selected-window) (current-buffer))
            (tired--window-buffer-changed (selected-window))
            (should (timerp tired--size-timer))
            (cancel-timer tired--size-timer)
            (tired--size-redraw (current-buffer)))
          (should (equal (file-size-human-readable 9)
                         (tired-test--printed-size "sub"))))))))

(ert-deftest tired-compute-sizes-needs-a-listing ()
  "The command signals a user error outside a Tired buffer."
  (with-temp-buffer
    (should-error (tired-compute-sizes) :type 'user-error)))

(ert-deftest tired-size-cache-ttl-zero-sums-every-refresh ()
  "A zero `tired-size-cache-ttl' makes each refresh walk the subtree."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-size-cache-ttl 0))
      (tired root)
      (tired-test--flush-sizes)
      (with-temp-file (expand-file-name "sub/inner.txt")
        (insert (make-string 100 ?y)))
      (tired-refresh)
      (tired-test--flush-sizes)
      (should (equal (file-size-human-readable 104)
                     (tired--size-cell (tired-test--entry "sub")))))))

(ert-deftest tired--size-cache-valid-p-follows-the-ttl ()
  "A total expires when its stamp falls outside the window."
  (let ((tired-size-cache-ttl 60))
    (should (tired--size-cache-valid-p (cons 1 (float-time))))
    (should-not (tired--size-cache-valid-p (cons 1 (- (float-time) 61))))
    (should-not (tired--size-cache-valid-p nil))
    (should-not (tired--size-cache-valid-p 7))))

(ert-deftest tired--size-cache-prune-drops-expired-totals ()
  "Pruning keeps the young totals and drops the expired ones."
  (let ((tired-size-cache-ttl 60))
    (puthash "/expired" (cons 5 (- (float-time) 61)) tired--size-cache)
    (puthash "/young" (cons 5 (float-time)) tired--size-cache)
    (tired--size-cache-prune)
    (should-not (gethash "/expired" tired--size-cache))
    (should (gethash "/young" tired--size-cache))))

(ert-deftest tired--size-cache-clear-drops-every-total ()
  "Clearing the table makes the next row walk the subtree again."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (sub-reads 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (directory &rest args)
                   (when (equal (directory-file-name directory)
                                (expand-file-name "sub" root))
                     (setq sub-reads (1+ sub-reads)))
                   (apply original directory args))))
        (tired root)
        (tired-test--flush-sizes)
        (should (= 1 sub-reads))
        (tired--size-cache-clear)
        (tired--redraw)
        (tired-test--flush-sizes)
        (should (= 2 sub-reads))))))

;;; Persistent directories

(ert-deftest tired--persistent-p-matches-a-subtree-rule ()
  "A rule that ends in a slash covers every directory below a mount."
  (let ((tired-persistent-directories '("/nix/store/")))
    (should (tired--persistent-p "/nix/store"))
    (should (tired--persistent-p "/nix/store/abc/bin"))
    (should-not (tired--persistent-p "/home/user/store"))
    (should-not (tired--persistent-p nil)))
  (let ((tired-persistent-directories '("/nix/store/abc\\'")))
    (should (tired--persistent-p "/nix/store/abc"))
    (should-not (tired--persistent-p "/nix/store/abc/bin")))
  (let ((tired-persistent-directories nil))
    (should-not (tired--persistent-p "/nix/store"))))

;;; Persistent files

(ert-deftest tired-persistent-files-default-matches-a-git-object ()
  "The default rules name a Git object and a pack file alone."
  (tired-test--with-fixture
    (let ((tired-persistent-files
           (default-toplevel-value 'tired-persistent-files)))
      (let ((rules (tired--persistent-file-matcher)))
        (should rules)
        (should (string-match-p
                 rules
                 "/data/repo.git/objects/ab/cdef0123456789abcdef0123456789abcdef01"))
        (should (string-match-p
                 rules
                 (concat "/data/repo.git/objects/ab/"
                         "cdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789")))
        (should (string-match-p
                 rules
                 (concat "/data/nixpkgs.git/objects/pack/pack-"
                         "d30196ef78f7463131c2dd02ef6fbc26aecb9076.bitmap")))
        (should (string-match-p
                 rules
                 (concat "/data/nixpkgs.git/objects/pack/pack-"
                         "d30196ef78f7463131c2dd02ef6fbc26aecb9076.idx")))
        ;; A temporary pack, a file that git rewrites, a hash that a
        ;; rule cannot name and a file outside objects stay out.
        (should-not (string-match-p
                     rules "/data/repo.git/objects/pack/tmp_pack_9Hq1"))
        (should-not (string-match-p
                     rules "/data/repo.git/objects/pack/multi-pack-index"))
        (should-not (string-match-p
                     rules "/data/repo.git/objects/info/alternates"))
        (should-not (string-match-p
                     rules "/data/repo.git/objects/ab/not-a-hash"))
        (should-not (string-match-p rules "/data/repo.git/refs/heads/main"))))))

(ert-deftest tired--size-walk-caches-a-persistent-file ()
  "A rule stores the size of a regular file, and the next walk reads it once."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-persistent-files '("inner\\.txt\\'"))
          (tired--size-walk-single-read-limit 0)
          (attributes 0)
          (original (symbol-function 'file-attributes)))
      (tired root)
      (let ((sub (expand-file-name "sub" root))
            (key (tired--path-key (expand-file-name "sub" root))))
        (cl-letf (((symbol-function 'file-attributes)
                   (lambda (&rest args)
                     (setq attributes (1+ attributes))
                     (apply original args))))
          (let ((job (tired--queue-job 'size key)))
            (should job)
            (while (eq :more (tired--size-walk-advance job)))
            (tired--queue-drop job))
          ;; `deep', `inner.txt' and `loop', then the leaf of `deep'.
          (should (= 4 attributes))
          (should (equal 5 (gethash (expand-file-name "inner.txt" sub)
                                    tired--persistent-file-cache)))
          ;; A second walk answers the rule from the table alone, so
          ;; only the directory, the link and the leaf take a call.
          (clrhash tired--size-cache)
          (setq attributes 0)
          (tired--size-enqueue key sub)
          (let ((job (tired--queue-job 'size key)))
            (should job)
            (while (eq :more (tired--size-walk-advance job)))
            (tired--queue-drop job))
          (should (= 3 attributes))
          (should (equal 9 (tired--directory-total sub))))))))

(ert-deftest tired--size-walk-caches-no-directory-and-no-link ()
  "The session table holds regular files alone, so a tree keeps its total."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-persistent-files '("\\`"))
          (tired--size-walk-single-read-limit 0)
          (attributes 0)
          (original (symbol-function 'file-attributes)))
      (tired root)
      (let ((sub (expand-file-name "sub" root))
            (key (tired--path-key (expand-file-name "sub" root))))
        (cl-letf (((symbol-function 'file-attributes)
                   (lambda (&rest args)
                     (setq attributes (1+ attributes))
                     (apply original args))))
          (let ((job (tired--queue-job 'size key)))
            (should job)
            (while (eq :more (tired--size-walk-advance job)))
            (tired--queue-drop job))
          (should (equal 5 (gethash (expand-file-name "inner.txt" sub)
                                    tired--persistent-file-cache)))
          (should-not (gethash (expand-file-name "deep" sub)
                               tired--persistent-file-cache))
          (should-not (gethash (expand-file-name "loop" sub)
                               tired--persistent-file-cache))
          ;; A directory still reads its own attributes, so the second
          ;; walk descends and counts the same total.
          (clrhash tired--size-cache)
          (setq attributes 0)
          (tired--size-enqueue key sub)
          (let ((job (tired--queue-job 'size key)))
            (should job)
            (while (eq :more (tired--size-walk-advance job)))
            (tired--queue-drop job))
          (should (= 2 attributes))
          (should (equal 9 (tired--directory-total sub))))))))

(ert-deftest tired--size-walk-keeps-a-tilde-directory-inside-the-directory ()
  "A child directory named ~ stays below the directory being walked."
  (tired-test--with-fixture
    (make-directory (expand-file-name "holder/~" root) t)
    (let* ((directory (expand-file-name "holder" root))
           (frame (tired--size-walk-frame directory))
           (pair (cons "~" (file-attributes
                            (expand-file-name "holder/~" root)))))
      (should (equal (plist-get (tired--size-walk-fold frame (list pair))
                                :names)
                     (list (tired--path-in-directory directory "~")))))))

(ert-deftest tired--size-walk-batches-a-large-directory ()
  "A directory above the single-read limit reads one batch per step.
The batch takes `tired--size-walk-batch' names, so no step holds the
interpreter for a whole directory, and the step that reads the names
of such a directory examines none of them."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired--size-walk-single-read-limit 1)
          (tired--size-walk-batch 2)
          (calls 0)
          (most 0)
          (examined 0)
          (first-examined nil)
          (original (symbol-function 'file-attributes))
          (original-size (symbol-function 'tired--persistent-file-size)))
      (tired root)
      (let ((sub (expand-file-name "sub" root))
            (job (tired--queue-job
                  'size (tired--path-key (expand-file-name "sub" root)))))
        (should job)
        (cl-letf (((symbol-function 'file-attributes)
                   (lambda (&rest args)
                     (setq calls (1+ calls)
                           most (max most calls))
                     (apply original args)))
                  ((symbol-function 'tired--persistent-file-size)
                   (lambda (&rest args)
                     (setq examined (1+ examined))
                     (apply original-size args))))
          (while (eq :more (tired--size-walk-advance job))
            (unless first-examined
              (setq first-examined examined))
            (setq calls 0
                  examined 0)))
        (should (<= most 2))
        (should (= 0 first-examined))
        (should (equal 9 (tired--directory-total sub)))))))

(ert-deftest tired--size-walk-batch-stops-at-the-clock ()
  "A batch on a slow medium stops at its clock, not at its name count.
Every attribute read counts against the clock, so a batch of 100 names
of a disk that answers each call in 3 ms ends after two names instead
of holding a keystroke for 300 ms."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired--size-walk-single-read-limit 1)
          (tired--size-walk-batch 100)
          (tired--size-walk-batch-seconds 0.005)
          (calls 0)
          (most 0)
          ;; The clock is virtual, because a real `sleep-for' of 3 ms turns
          ;; into a longer sleep on a loaded machine and the batch then stops
          ;; after one name.  A read moves this clock 3 ms forward.
          (clock (float-time))
          (original (symbol-function 'file-attributes)))
      (tired root)
      (let ((sub (expand-file-name "sub" root))
            (job (tired--queue-job 'size (tired--path-key
                                          (expand-file-name "sub" root)))))
        (should job)
        (cl-letf (((symbol-function 'float-time)
                   (lambda (&optional _time) clock))
                  ((symbol-function 'file-attributes)
                   (lambda (&rest args)
                     ;; Stand in for a cold disk or a network file system.
                     (setq clock (+ clock 0.003)
                           calls (1+ calls)
                           most (max most calls))
                     (apply original args))))
          (while (eq :more (tired--size-walk-advance job))
            (setq calls 0)))
        ;; `sub' holds three names: one step reads two of them, because
        ;; the second read crosses the 5 ms clock and the third does not
        ;; start.  An uncounted batch would read all three at once.
        (should (= most 2))
        (should (equal 9 (tired--directory-total sub)))))))

(ert-deftest tired--size-store-keeps-a-persistent-total ()
  "A walk under a rule stores into the permanent table."
  (tired-test--with-fixture
    (let ((tired-persistent-directories
           (list (concat "\\`" (regexp-quote root)))))
      (tired--size-store (tired--path-key root) 7 (tired--size-walk-create))
      (should (gethash (tired--path-key root) tired--size-cache-permanent))
      (should-not (gethash (tired--path-key root) tired--size-cache))
      (should (equal 7 (tired--directory-total root))))))

(ert-deftest tired--size-cache-prune-keeps-a-persistent-total ()
  "The permanent table ignores the cache window."
  (tired-test--with-fixture
    (let ((tired-size-cache-ttl 60)
          (tired-persistent-directories '("/kept/"))
          (tired--size-cache-rules '("/kept/")))
      (puthash "/kept/a" (cons 5 (- (float-time) 61))
               tired--size-cache-permanent)
      (puthash "/cold" (cons 5 (- (float-time) 61)) tired--size-cache)
      (tired--size-cache-prune)
      (should (gethash "/kept/a" tired--size-cache-permanent))
      (should-not (gethash "/cold" tired--size-cache)))))

(ert-deftest tired-refresh-keep-flushes-a-persistent-rule-change ()
  "Removing a persistent rule on an unchanged refresh drops its totals."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-persistent-directories
           (list (concat "\\`" (regexp-quote root)))))
      (tired root)
      (tired-test--flush-sizes)
      (let ((key (tired--path-key (expand-file-name "sub" root))))
        (should (gethash key tired--size-cache-permanent))
        (should (gethash key tired--child-cache))
        (setq tired-persistent-directories nil)
        (tired-refresh)
        (should (= 0 (hash-table-count tired--size-cache-permanent)))
        (should-not (gethash key tired--child-cache))))))

(ert-deftest tired--size-cache-prune-flushes-on-a-rule-change ()
  "A changed rule empties the permanent table once."
  (tired-test--with-fixture
    (let ((tired-persistent-directories '("/nix/store/")))
      (puthash "/nix/store/a" (cons 5 (float-time))
               tired--size-cache-permanent)
      (setq tired--size-cache-rules '("/old/"))
      (tired--size-cache-prune)
      (should (= 0 (hash-table-count tired--size-cache-permanent)))
      (should (equal tired-persistent-directories
                     tired--size-cache-rules)))))

(ert-deftest tired-refresh-walks-no-persistent-directory ()
  "A refresh reads no subtree under a rule and keeps its total.
The rule says that the content never changes, so a total that it
holds outlives a refresh and a change inside the subtree."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-persistent-directories
           (list (concat "\\`" (regexp-quote root)))))
      (tired root)
      (tired-test--flush-sizes)
      (should (gethash (tired--path-key (expand-file-name "sub" root))
                       tired--size-cache-permanent))
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root))))
      (with-temp-file (expand-file-name "sub/inner.txt")
        (insert (make-string 100 ?y)))
      (tired-refresh)
      (should-not (tired-test--queued-jobs 'size))
      (tired-test--flush-sizes)
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root)))))))

(ert-deftest tired-sync-watches-skips-a-persistent-directory ()
  "A path under a rule takes no watch, because no change arrives."
  (tired-test--with-fixture
    (let ((tired-auto-revert t)
          (tired-persistent-directories
           (list (concat "\\`" (regexp-quote root))))
          (added nil)
          (counter 0))
      (cl-letf (((symbol-function 'file-notify-add-watch)
                 (lambda (directory &rest _)
                   (push directory added)
                   (list 'fake (incf counter))))
                ((symbol-function 'file-notify-rm-watch) #'ignore))
        (tired root)
        (should-not added)
        (should-not tired--watches)))))

(ert-deftest tired-clear-caches-drops-every-table ()
  "The command empties the windowed and the permanent caches."
  (tired-test--with-fixture
    (tired root)
    (tired-test--flush-sizes)
    (puthash "/kept" (cons 1 (float-time)) tired--size-cache-permanent)
    (puthash "/held" (list nil nil (float-time) 3)
             tired--elements-cache-permanent)
    (puthash "/object" 7 tired--persistent-file-cache)
    (tired-clear-caches)
    (should (= 0 (hash-table-count tired--size-cache)))
    (should (= 0 (hash-table-count tired--size-cache-permanent)))
    (should (= 0 (hash-table-count tired--persistent-file-cache)))
    (should (= 0 (hash-table-count tired--elements-cache)))
    (should (= 0 (hash-table-count tired--elements-cache-permanent)))))

(ert-deftest tired-size-walk-waits-for-a-window ()
  "A listing that no window shows queues no directory size walk.
Batch Emacs runs no display, so the gate stub keeps the listing
hidden."
  (tired-test--with-fixture
    (tired-test--with-deferred-sizes
      (let ((tired-directory-size t))
        (tired root)
        (should-not (seq-some #'tired--size-walk-job-p tired--queue-jobs))
        (should-not (tired--queue-job
                     'size (tired--path-key (expand-file-name "sub" root))))
        (should tired--size-deferred)
        (should-not (timerp tired--size-timer))
        (should (equal "" (tired--size-cell (tired-test--entry "sub"))))))))

(ert-deftest tired-size-walk-serves-a-young-total-without-a-window ()
  "A listing that no window shows still reads a young total from the table."
  (tired-test--with-fixture
    (tired-test--with-deferred-sizes
      (puthash (tired--path-key root) (cons 42 (float-time)) tired--size-cache)
      (should (equal 42 (tired--directory-total root))))))

(ert-deftest tired--directory-total-reads-the-table-alone ()
  "A missing total returns nil and reads no directory."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (reads 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (tired root)
      (let ((key (tired--path-key (expand-file-name "sub" root))))
        (remhash key tired--size-cache))
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest args)
                   (setq reads (1+ reads))
                   (apply original args))))
        (should-not (tired--directory-total (expand-file-name "sub" root)))
        (should (= 0 reads))))))

(ert-deftest tired--size-ancestor-p-stops-at-the-filesystem-root ()
  "A row of the root listing asks about no ancestor and returns.
The parent of the root is the root, so a walk that stopped only when
it left the listed directory would never end.  KEY names a directory
row, DIRECTORIES holds the rows of the listing, and the root is never
one of them."
  (let ((tired--directory "/")
        (directories (make-hash-table :test #'equal)))
    (should-not (tired--size-ancestor-p "/usr" directories))
    (should-not (tired--size-ancestor-p "/usr/lib" directories))))

(ert-deftest tired--size-ancestor-p-finds-a-row-above ()
  "A directory row below another row takes no walk of its own."
  (let ((tired--directory "/tmp/root/")
        (directories (make-hash-table :test #'equal)))
    (puthash "/tmp/root/sub" t directories)
    (should (tired--size-ancestor-p "/tmp/root/sub/deep" directories))
    (should-not (tired--size-ancestor-p "/tmp/root/other" directories))))

(ert-deftest tired-size-budget-stops-a-pass ()
  "A spent budget leaves the walk in the queue for a later pass."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-budget 0))
      (tired root)
      (let ((key (tired--path-key (expand-file-name "sub" root))))
        (should (tired--queue-job 'size key))
        (tired--queue-run)
        (should (tired--queue-job 'size key))
        (should-not (tired--directory-total (expand-file-name "sub" root)))
        (setf (tired--job-budget (tired--queue-job 'size key)) nil)
        (tired--queue-run)
        (should-not tired--queue-jobs)
        (should (equal 9 (tired--directory-total
                          (expand-file-name "sub" root))))))))

(ert-deftest tired-reload-keeps-another-listings-size-walk ()
  "A reload in one listing keeps the queued walk of another tree.
The walk of a directory that the other listing shows stays queued,
and the listing still receives its total and its repaint."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-budget nil))
      (let* ((buffer-b (tired root))
             (key (tired--path-key (expand-file-name "sub" root)))
             (buffer-a (tired (expand-file-name "sub" root))))
        (should (tired--queue-job 'size key))
        (should (memq buffer-b
                      (tired--job-owners (tired--queue-job 'size key))))
        (with-current-buffer buffer-a
          (tired-refresh))
        (should (tired--queue-job 'size key))
        (should (memq buffer-b
                      (tired--job-owners (tired--queue-job 'size key))))
        (with-current-buffer buffer-b
          (tired--queue-run)
          (should (memq buffer-b tired--queue-dirty))
          (tired--queue-reprint)
          (should (equal 9 (tired--directory-total
                            (expand-file-name "sub" root))))
          (should-not (memq buffer-b tired--queue-dirty)))))))

(ert-deftest tired-reload-keeps-a-shared-size-walk-owner ()
  "A reload that shares a walk keeps the other owner and its repaint.
The refresh requeues the walk under its own force and carries the
owners of the walk that it replaced, so no listing loses the total."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-budget nil))
      (let* ((buffer-a (tired root))
             (buffer-b (get-buffer-create " *tired-test-owner*"))
             (key (tired--path-key (expand-file-name "sub" root))))
        (unwind-protect
            (progn
              (should (tired--queue-job 'size key))
              (tired--queue-adopt (tired--queue-job 'size key) buffer-b)
              (with-current-buffer buffer-a
                (tired-refresh))
              (let ((owners (tired--job-owners (tired--queue-job 'size key))))
                (should (memq buffer-a owners))
                (should (memq buffer-b owners)))
              (with-current-buffer buffer-a
                (tired--queue-run))
              (should (memq buffer-b tired--queue-dirty))
              (should (equal 9 (tired--directory-total
                                (expand-file-name "sub" root)))))
          (kill-buffer buffer-b))))))

(ert-deftest tired-queue-forget-keeps-a-shared-walk ()
  "A killed buffer drops a walk only when its last owner leaves."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-budget nil))
      (let* ((buffer-a (tired root))
             (buffer-b (get-buffer-create " *tired-test-owner*"))
             (key (tired--path-key (expand-file-name "sub" root))))
        (unwind-protect
            (progn
              (tired--queue-adopt (tired--queue-job 'size key) buffer-b)
              (with-current-buffer buffer-a
                (tired--queue-forget-current))
              (should (tired--queue-job 'size key))
              (should (equal (list buffer-b)
                             (tired--job-owners
                              (tired--queue-job 'size key))))
              (tired--queue-forget-buffer buffer-b)
              (should-not (tired--queue-job 'size key)))
          (kill-buffer buffer-b))))))

(ert-deftest tired--size-walk-advances-one-directory-per-step ()
  "One step reads one directory, so one pass holds a bounded read."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (reads 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (tired root)
      (let ((job (tired--queue-job
                  'size (tired--path-key (expand-file-name "sub" root)))))
        (should job)
        (cl-letf (((symbol-function 'directory-files-and-attributes)
                   (lambda (&rest args)
                     (setq reads (1+ reads))
                     (apply original args))))
          (should (eq :more (tired--size-walk-advance job)))
          (should (= 1 reads))
          ;; The next step pushes the child frame and reads nothing.
          (should (eq :more (tired--size-walk-advance job)))
          (should (= 1 reads))
          (should (eq :more (tired--size-walk-advance job)))
          (should (= 2 reads))
          (should (eq :more (tired--size-walk-advance job)))
          (should (eq :done (tired--size-walk-advance job)))
          (should (= 2 reads)))))))

(ert-deftest tired--size-walk-chunks-a-large-directory ()
  "A directory above the limit takes one batch of attributes per step."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired--size-walk-single-read-limit 0)
          (tired--size-walk-batch 2)
          (attributes 0)
          (whole 0)
          (original-batch (symbol-function 'directory-files-and-attributes))
          (original (symbol-function 'file-attributes)))
      (tired root)
      (let ((job (tired--queue-job
                  'size (tired--path-key (expand-file-name "sub" root)))))
        (should job)
        (cl-letf (((symbol-function 'directory-files-and-attributes)
                   (lambda (&rest args)
                     (setq whole (1+ whole))
                     (apply original-batch args)))
                  ((symbol-function 'file-attributes)
                   (lambda (&rest args)
                     (setq attributes (1+ attributes))
                     (apply original args))))
          ;; The read step takes the names alone, so no attribute read
          ;; holds the interpreter for the whole directory.
          (should (eq :more (tired--size-walk-advance job)))
          (should (= 0 whole))
          (should (= 0 attributes))
          ;; Two names per batch, and `sub' holds three.
          (should (eq :more (tired--size-walk-advance job)))
          (should (= 2 attributes))
          (should (eq :more (tired--size-walk-advance job)))
          (should (= 3 attributes))
          (should (= 0 whole))
          ;; The frame now visits its child and closes.
          (while (eq :more (tired--size-walk-advance job)))
          (should (= 4 attributes))
          (should (= 0 whole))))
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root)))))))

(defmacro tired-test--with-fake-clock (&rest body)
  "Run BODY with a clock that moves 0.1 second on every read.
`tired--queue-run' reads the clock before and after a step, so one
step costs 0.1 seconds and a test of a budget needs no sleep."
  (declare (indent 0) (debug t))
  `(let ((now 0.0))
     (cl-letf (((symbol-function 'float-time)
                (lambda (&optional _time)
                  (setq now (+ now 0.1))
                  now)))
       ,@body)))

(ert-deftest tired--queue-budget-follows-every-job ()
  "A pass spends each job's own budget, not the head job's alone."
  (tired-test--with-fixture
    (let ((element-steps 0)
          (size-steps 0))
      (tired-test--with-fake-clock
        (tired--queue-enqueue
         (tired--job-create
          :kind 'elements
          :key "one"
          :budget 0.15
          :owners (list (current-buffer))
          :step (lambda (_job) (incf element-steps) :more)))
        (tired--queue-enqueue
         (tired--job-create
          :kind 'size
          :key "two"
          :budget 0.5
          :owners (list (current-buffer))
          :step (lambda (_job) (incf size-steps) :more)))
        (tired--queue-run))
      (should (= 2 element-steps))
      (should (= 5 size-steps))
      (should (= 2 (length tired--queue-jobs))))))

(ert-deftest tired--queue-pass-keeps-jobs-when-a-step-signals ()
  "A signal from a step keeps every unfinished job in the queue."
  (tired-test--with-fixture
    (let ((calls 0)
          (second-calls 0))
      (tired--queue-enqueue
       (tired--job-create
        :kind 'size
        :key "second"
        :owners (list (current-buffer))
        :step (lambda (_job) (setq second-calls (1+ second-calls)) :done)))
      (tired--queue-enqueue
       (tired--job-create
        :kind 'size
        :key "first"
        :owners (list (current-buffer))
        :step (lambda (_job)
                (setq calls (1+ calls))
                (if (= calls 1)
                    (signal 'quit nil)
                  :done))))
      (condition-case nil
          (progn (tired--queue-run)
                 (ert-fail "Expected a quit"))
        (quit nil))
      (should (= 1 calls))
      (should (= 2 (length tired--queue-jobs)))
      (should (tired--queue-job 'size "first"))
      (should (tired--queue-job 'size "second"))
      (tired--queue-run)
      (should (= 2 calls))
      (should (= 1 second-calls))
      (should-not tired--queue-jobs)
      (should-not (tired--queue-job 'size "first"))
      (should-not (tired--queue-job 'size "second")))))

(ert-deftest tired--queue-budget-bounds-one-job-alone ()
  "A nil budget bounds no other job, and a spent budget keeps its job."
  (tired-test--with-fixture
    (let ((free-steps 0)
          (bound-steps 0))
      (tired-test--with-fake-clock
        (tired--queue-enqueue
         (tired--job-create
          :kind 'size
          :key "free"
          :owners (list (current-buffer))
          :step (lambda (_job)
                  (setq free-steps (1+ free-steps))
                  (if (>= free-steps 3) :done :more))))
        (tired--queue-enqueue
         (tired--job-create
          :kind 'elements
          :key "bound"
          :budget 0.15
          :owners (list (current-buffer))
          :step (lambda (_job) (incf bound-steps) :more)))
        (tired--queue-run))
      (should (= 3 free-steps))
      (should (= 2 bound-steps))
      (should (equal '("bound")
                     (mapcar #'tired--job-key tired--queue-jobs))))))

(ert-deftest tired--queue-budget-yields-to-a-key ()
  "A key that waits stops the pass, whatever the budgets hold."
  (tired-test--with-fixture
    (let ((steps 0))
      (tired-test--with-fake-clock
        (tired--queue-enqueue
         (tired--job-create
          :kind 'size
          :key "one"
          :owners (list (current-buffer))
          :step (lambda (_job) (incf steps) :more)))
        (cl-letf (((symbol-function 'input-pending-p) (lambda () t)))
          (tired--queue-run)))
      (should (= 0 steps))
      (should (= 1 (length tired--queue-jobs))))))

(ert-deftest tired--queue-pass-stops-when-input-waits ()
  "Pending input stops a pass, so a walk never holds a keystroke."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (key (tired--path-key (expand-file-name "sub" root))))
      (tired root)
      (cl-letf (((symbol-function 'input-pending-p) (lambda () t)))
        (tired--queue-run)
        (should (tired--queue-job 'size key))
        (should-not (tired--directory-total (expand-file-name "sub" root))))
      (tired--queue-run)
      (should-not (tired--queue-job 'size key))
      (should (equal 9 (tired--directory-total
                        (expand-file-name "sub" root)))))))

(ert-deftest tired--queue-schedule-arms-no-idle-timer ()
  "The queue arms a normal timer, never an idle one.
A ripe idle timer stops the read loop before the wait that reads
subprocess output, so a walk would starve every process."
  (let ((tired--queue-timer nil))
    (cl-letf (((symbol-function 'run-with-idle-timer)
               (lambda (&rest _) (error "Idle timer armed")))
              ((symbol-function 'run-at-time)
               (lambda (&rest _) (timer-create))))
      (tired--queue-schedule)
      (should (timerp tired--queue-timer)))))

(ert-deftest tired--queue-wake-yields-to-a-waiting-key ()
  "A wake with a key waiting takes no step and arms another pass."
  (let* ((steps 0)
         (delays nil)
         (tired--queue-timer nil)
         (tired--queue-jobs
          (list (tired--job-create
                 :step (lambda (_job) (setq steps (1+ steps)) :done)
                 :budget nil)))
         (tired--queue-index (make-hash-table :test #'equal)))
    (cl-letf (((symbol-function 'input-pending-p) (lambda () t))
              ((symbol-function 'tired--queue-schedule)
               (lambda (&optional delay) (push delay delays))))
      (tired--queue-wake)
      (should (= 0 steps))
      (should (equal (list tired--queue-busy-delay) delays))
      (should tired--queue-jobs))
    (cl-letf (((symbol-function 'input-pending-p) (lambda () nil))
              ((symbol-function 'tired--queue-schedule) #'ignore))
      (tired--queue-wake)
      (should (= 1 steps))
      (should-not tired--queue-jobs))))

(ert-deftest tired--queue-pass-slows-down-while-a-key-waits ()
  "A pass that a keystroke stops waits longer for its successor."
  (let* ((delays nil)
         (tired--queue-timer nil)
         (tired--queue-jobs
          (list (tired--job-create
                 :step (lambda (_job) :more)
                 :budget nil)))
         (tired--queue-index (make-hash-table :test #'equal)))
    (cl-letf (((symbol-function 'input-pending-p) (lambda () t))
              ((symbol-function 'tired--queue-schedule)
               (lambda (&optional delay) (push delay delays))))
      (tired--queue-run)
      (should (equal (list tired--queue-busy-delay) delays))
      (should tired--queue-jobs))))

(ert-deftest tired-refresh-drops-a-running-size-walk ()
  "A refresh drops the walk that a stale directory started."
  (tired-test--with-fixture
    (let ((tired-directory-size t))
      (tired root)
      (let* ((key (tired--path-key (expand-file-name "sub" root)))
             (job (tired--queue-job 'size key)))
        (should job)
        (tired-refresh)
        (should-not (memq job tired--queue-jobs))
        (should (tired--queue-job 'size key))))))

(ert-deftest tired-redraw-reads-no-directory-for-a-size ()
  "A redraw prints from the memo table alone."
  (tired-test--with-fixture
    (let ((tired-directory-size t))
      (tired root)
      (let ((reads 0)
            (original (symbol-function 'directory-files-and-attributes)))
        (cl-letf (((symbol-function 'directory-files-and-attributes)
                   (lambda (&rest args)
                     (setq reads (1+ reads))
                     (apply original args))))
          (tired--redraw)
          (should (= 0 reads)))))))

(ert-deftest tired-redraw-defers-a-walk-past-its-budget ()
  "A zero budget leaves the size cell of every directory empty."
  (tired-test--with-fixture
    (let ((tired-directory-size t)
          (tired-directory-size-budget 0))
      (tired root)
      (tired--queue-run)
      (should-not (gethash (tired--path-key (expand-file-name "sub" root))
                           tired--size-cache))
      (should (equal "" (tired--size-cell (tired-test--entry "sub")))))))

(ert-deftest tired-empty-directory-mark-waits-for-a-window ()
  "A deferred walk keeps the plain directory face and no byte total."
  (tired-test--with-fixture
    (tired-test--with-deferred-sizes
      (make-directory (expand-file-name "hollow" root))
      (tired root)
      (should (eq 'dired-directory
                  (tired-test--cell-face (tired-test--entry "hollow"))))
      (should (zerop (tired--entry-size (tired-test--entry "hollow")))))))

(ert-deftest tired-window-buffer-changed-schedules-deferred-elements ()
  "A displayed listing queues deferred element counts without a size walk."
  (tired-test--with-fixture
    (let ((tired-directory-size-walk nil)
          (tired--elements-always nil))
      (let ((buffer (cl-letf (((symbol-function 'get-buffer-window-list)
                               (lambda (&rest _) nil)))
                       (tired-noselect root))))
        (with-current-buffer buffer
          (should tired--elements-deferred)
          (should-not tired--size-deferred)
          (set-window-buffer (selected-window) buffer)
          (tired--window-buffer-changed (selected-window))
          (should (timerp tired--size-timer))
          (cancel-timer tired--size-timer)
          (setq tired--size-timer nil)
          (tired--size-redraw buffer)
          (should-not tired--elements-deferred)
          (should (tired-test--queued-jobs 'elements)))))))

(ert-deftest tired-window-buffer-changed-schedules-the-size-walk ()
  "A window that starts to show the listing schedules the deferred walk.
Batch Emacs runs no display, so the test calls the hook itself."
  (tired-test--with-fixture
    (tired-test--with-deferred-sizes
      (let ((tired-directory-size t))
        (tired root)
        (should tired--size-deferred)
        (let ((tired-test--window-shown t))
          (tired--window-buffer-changed (selected-window))
          (should (timerp tired--size-timer))
          (cancel-timer tired--size-timer)
          (setq tired--size-timer nil))))))

(ert-deftest tired-name-cell-fontifies-broken-symlink ()
  "A link that does not resolve gets the broken symlink face."
  (tired-test--with-fixture
    (make-symbolic-link "missing.txt" (expand-file-name "dead"))
    (tired root)
    (let ((entry (tired-test--entry "dead"))
          (cell nil))
      (should (tired-entry-broken entry))
      (should-not (tired-entry-broken (tired-test--entry "link")))
      (setq cell (tired--name-cell entry))
      (should (eq 'dired-broken-symlink (get-text-property 0 'face cell)))
      (should (eq 'dired-broken-symlink
                  (get-text-property (length "dead -> ") 'face cell))))))

(ert-deftest tired-name-cell-paints-symlink-target-like-dired ()
  "A symlink target takes the Dired target face."
  (tired-test--with-fixture
    (make-symbolic-link "sub" (expand-file-name "dirlink"))
    (tired root)
    (let ((target-face
           (lambda (name)
             (get-text-property
              (+ (length name) (length " -> "))
              'face
              (tired--name-cell (tired-test--entry name))))))
      (should (eq 'default (funcall target-face "link")))
      (should (eq 'dired-directory (funcall target-face "dirlink"))))))

(ert-deftest tired-name-cell-fontifies-ignored-suffix ()
  "A name that matches `completion-ignored-extensions' gets the ignored face."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name "alpha.elc") (insert "x"))
    (tired root)
    (should (eq 'dired-ignored
                (tired-test--cell-face (tired-test--entry "alpha.elc"))))
    (should-not (tired-test--cell-face (tired-test--entry "alpha.txt")))
    (should (equal (tired--ignored-regexp) (tired--ignored-regexp)))))

(ert-deftest tired-name-cell-marks-an-empty-directory ()
  "A directory whose subtree holds no byte takes `dired-ignored'.
The slash follows the name, so the row dims as one run."
  (tired-test--with-fixture
    (make-directory (expand-file-name "hollow" root))
    (tired root)
    (tired-test--flush-sizes)
    (let* ((entry (tired-test--entry "hollow"))
           (cell (tired--name-cell entry)))
      (should (zerop (tired--directory-total (tired-entry-path entry))))
      (should (eq 'dired-ignored (get-text-property 0 'face cell)))
      (should (eq 'dired-ignored
                  (get-text-property 0 'font-lock-face cell)))
      (should (eq 'dired-ignored
                  (get-text-property (1- (length cell)) 'face cell))))
    (should (eq 'dired-directory
                (tired-test--cell-face (tired-test--entry "sub"))))))

(ert-deftest tired-name-cell-marks-a-subtree-of-empty-files ()
  "A directory that holds only empty files and empty children dims too."
  (tired-test--with-fixture
    (make-directory (expand-file-name "hollow/deeper" root) t)
    (with-temp-file (expand-file-name "hollow/blank.txt") nil)
    (tired root)
    (tired-test--flush-sizes)
    (should (eq 'dired-ignored
                (tired-test--cell-face (tired-test--entry "hollow"))))))

(ert-deftest tired-name-face-marks-an-empty-directory-without-the-column ()
  "The mark does not wait for `tired-directory-size'."
  (tired-test--with-fixture
    (let ((tired-directory-size nil))
      (make-directory (expand-file-name "hollow" root))
      (tired root)
      (tired-test--flush-sizes)
      (should (eq 'dired-ignored
                  (tired-test--cell-face (tired-test--entry "hollow")))))))

(ert-deftest tired-refresh-recomputes-a-live-total ()
  "A refresh re-walks a shown directory, so a new file clears the dim.
A total young enough for `tired-size-cache-ttl' would otherwise
keep `dired-ignored' and a zero size cell until that window ends,
even though the refresh just read the new file from disk."
  (tired-test--with-fixture
    (let ((tired-collapse-single-child nil))
      (make-directory (expand-file-name "hollow" root))
      (tired root)
      (tired-test--flush-sizes)
      (should (zerop (tired--directory-total
                      (expand-file-name "hollow" root))))
      (should (eq 'dired-ignored
                  (tired-test--printed-name-face "hollow")))
      (with-temp-file (expand-file-name "hollow/new.txt") (insert "bytes"))
      (tired-refresh)
      (tired-test--flush-sizes)
      (should (= 5 (tired--directory-total
                    (expand-file-name "hollow" root))))
      (should (eq 'dired-directory
                  (tired-test--printed-name-face "hollow"))))))

(ert-deftest tired-refresh-keeps-a-forced-walk-until-a-window-shows ()
  "A refresh of a hidden listing waits to queue its walk.
No window shows the listing, so the refresh queues nothing and the
forced walk waits for the display that follows."
  (tired-test--with-fixture
    (tired-test--with-deferred-sizes
      (let ((tired-collapse-single-child nil))
        (make-directory (expand-file-name "hollow" root))
        (let ((tired-test--window-shown t))
          (tired root)
          (tired-test--flush-sizes))
        (should (zerop (tired--directory-total
                        (expand-file-name "hollow" root))))
        (with-temp-file (expand-file-name "hollow/new.txt") (insert "bytes"))
        (tired-refresh)
        (should tired--size-forced)
        (setq tired-test--window-shown t)
        (tired--redraw-buffer)
        (should-not tired--size-forced)
        (tired-test--flush-sizes)
        (should (= 5 (tired--directory-total
                      (expand-file-name "hollow" root))))))))

(ert-deftest tired-name-face-keeps-a-remote-directory-plain ()
  "A remote directory keeps the directory face and costs no walk."
  (let ((reads 0)
        (original (symbol-function 'directory-files-and-attributes)))
    (cl-letf (((symbol-function 'file-remote-p)
               (lambda (&rest _) "/ssh:host:"))
              ((symbol-function 'directory-files-and-attributes)
               (lambda (&rest args)
                 (setq reads (1+ reads))
                 (apply original args))))
      (should (eq 'dired-directory
                  (tired--name-face
                   (tired--entry-create :name "sub"
                                        :path "/ssh:host:/tmp/sub"
                                        :type 'directory
                                        :dirp t))))
      (should (= 0 reads)))))

(ert-deftest tired-name-faces-colorizes-a-matching-name ()
  "A `tired-name-faces' rule sets the name face, and a directory keeps its own."
  (tired-test--with-fixture
    (let ((tired-name-faces '(("\\.txt\\'" . bold)
                              ("." . italic))))
      (tired root)
      (should (eq 'bold (tired-test--cell-face
                         (tired-test--entry "alpha.txt"))))
      (should (eq 'dired-directory
                  (tired-test--cell-face (tired-test--entry "sub"))))
      ;; The first matching rule wins.
      (should (eq 'bold (tired--name-face (tired-test--entry "beta.txt")))))))

(ert-deftest tired-name-faces-accepts-a-face-list ()
  "A rule value may add attributes to a color with an anonymous face."
  (tired-test--with-fixture
    (let ((tired-name-faces '(("\\.txt\\'" bold (:underline t)))))
      (tired root)
      (should (equal '(bold (:underline t))
                     (tired-test--cell-face
                      (tired-test--entry "alpha.txt"))))
      (should (equal '(bold (:underline t))
                     (get-text-property
                      0 'font-lock-face
                      (tired--name-cell (tired-test--entry "alpha.txt"))))))))

(ert-deftest tired-name-faces-paints-only-a-submatch ()
  "An integer third element paints the submatch and leaves the name plain."
  (tired-test--with-fixture
    (let ((tired-name-faces '(("\\(?:\\.txt\\)\\'" bold 0))))
      (tired root)
      (let ((cell (tired--name-cell (tired-test--entry "alpha.txt"))))
        (should (equal "alpha.txt" (substring-no-properties cell)))
        ;; "alpha" stays plain.
        (should-not (get-text-property 0 'face cell))
        ;; The extension takes the color, with both name properties.
        (should (eq 'bold (get-text-property 5 'face cell)))
        (should (eq 'bold (get-text-property 5 'font-lock-face cell)))
        ;; A partial rule never paints the whole name.
        (should-not (tired--name-face (tired-test--entry "alpha.txt")))))))

(ert-deftest tired-name-faces-later-partial-rule-wins ()
  "A later partial rule paints over an earlier one on the same text."
  (tired-test--with-fixture
    (let ((tired-name-faces '(("\\(?:\\.txt\\)\\'" bold 0)
                              ("\\(?:txt\\)\\'" italic 0))))
      (tired root)
      (let ((cell (tired--name-cell (tired-test--entry "alpha.txt"))))
        (should (eq 'bold (get-text-property 5 'face cell)))
        (should (equal '(italic bold) (get-text-property 6 'face cell)))))))

(ert-deftest tired-name-faces-partial-rule-skips-a-directory ()
  "A directory keeps its own face and no partial span."
  (tired-test--with-fixture
    (let ((tired-name-faces '(("\\(?:\\.txt\\)\\'" bold 0))))
      (make-directory (expand-file-name "name.txt") t)
      (with-temp-file (expand-file-name "name.txt/keep.txt") (insert "x"))
      (tired root)
      (let ((cell (tired--name-cell (tired-test--entry "name.txt"))))
        (should (eq 'dired-directory (get-text-property 0 'face cell)))
        (should (eq 'dired-directory (get-text-property 4 'face cell)))))))

(ert-deftest tired-name-faces-paint-the-extension-of-a-collapsed-row ()
  "A collapsed row paints the base name, never the directory chain."
  (tired-test--with-fixture
    (let ((tired-name-faces '(("\\(?:\\.txt\\)\\'" bold 0))))
      (make-directory (expand-file-name "chain/a" root) t)
      (with-temp-file (expand-file-name "chain/a/leaf.txt" root)
        (insert "leaf"))
      (tired root)
      (let* ((row (seq-find
                   (lambda (row)
                     (equal (tired-entry-name (car row))
                            "chain/a/leaf.txt"))
                   (tired--display-rows t)))
             (entry (car row))
             (cell (tired--name-cell entry)))
        (should (tired-entry-collapsed entry))
        ;; "chain/a/" keeps the directory face.
        (should (eq 'dired-directory (get-text-property 0 'face cell)))
        ;; ".txt" takes the color.
        (should (eq 'bold (get-text-property 15 'face cell)))))))

(ert-deftest tired-name-face-defaults-to-nil ()
  "With no rule and no Dired face, a plain file keeps no face."
  (tired-test--with-fixture
    (tired root)
    (should-not (default-value 'tired-name-faces))
    (should-not (tired-test--cell-face (tired-test--entry "alpha.txt")))))

(ert-deftest tired-name-cell-sets-both-face-properties ()
  "A name cell carries `face' and `font-lock-face', so refontification keeps it."
  (tired-test--with-fixture
    (tired root)
    (let ((cell (tired--name-cell (tired-test--entry "sub"))))
      (should (eq 'dired-directory (get-text-property 0 'face cell)))
      (should (eq 'dired-directory
                  (get-text-property 0 'font-lock-face cell))))))

(ert-deftest tired-file-size-cell-carries-the-size-face ()
  "The size column takes `tired-file-size' and an empty cell stays plain."
  (tired-test--with-fixture
    (tired root)
    (let* ((entry (tired-test--entry "alpha.txt"))
           (cell (aref (tired--row entry 0) 1)))
      (should (eq 'tired-file-size (get-text-property 0 'face cell)))
      (should (eq 'tired-file-size
                  (get-text-property 0 'font-lock-face cell)))
      (should (string= cell (tired--size-cell entry))))
    (let ((cell (aref (tired--row (tired-test--entry "sub") 0) 1)))
      (should (equal "" cell)))))

(ert-deftest tired-date-cell-carries-the-date-face ()
  "The modification time column takes `tired-date'."
  (tired-test--with-fixture
    (tired root)
    (let* ((entry (tired-test--entry "alpha.txt"))
           (cell (aref (tired--row entry 0) 3)))
      (should (eq 'tired-date (get-text-property 0 'face cell)))
      (should (eq 'tired-date (get-text-property 0 'font-lock-face cell)))
      (should (string= cell (format-time-string tired-date-format
                                                (tired-entry-mtime entry)))))))

(ert-deftest tired-date-cell-dims-the-epoch-of-the-store ()
  "A store path carries the epoch, so its Modified cell tells nothing.
The rule reads the path and the time, so a date that a build chose
stays in `tired-date'."
  (let ((tired-short-date nil))
    (let* ((entry (tired--entry-create
                   :name "bin"
                   :path "/nix/store/abc-hello/bin"
                   :type 'file
                   :mtime 1))
           (cell (tired--date-cell entry)))
      (should (string= cell (format-time-string tired-date-format 1)))
      (should (eq 'dired-ignored (get-text-property 0 'face cell)))
      (should (eq 'dired-ignored
                  (get-text-property 0 'font-lock-face cell)))
      (should (eq 'dired-ignored
                  (get-text-property (1- (length cell)) 'face cell)))))
  (let ((tired-short-date t))
    (let* ((entry (tired--entry-create
                   :name "bin"
                   :path "/nix/store/abc-hello/bin"
                   :type 'file
                   :mtime 1))
           (cell (tired--date-cell entry)))
      (should (string= cell (format-time-string "%y%m%d%H%M" 1)))
      (should (eq 'dired-ignored (get-text-property 0 'face cell)))
      (should (eq 'dired-ignored (get-text-property 9 'face cell))))))

(ert-deftest tired-ignored-date-directory-is-a-user-option ()
  "The store directory of the dim is an option, and nil turns it off."
  (let* ((tired-short-date nil)
         (tired-ignored-date-directory nil)
         (entry (tired--entry-create
                 :name "bin"
                 :path "/nix/store/abc-hello/bin"
                 :type 'file
                 :mtime 1))
         (cell (tired--date-cell entry)))
    (should-not (tired--date-expected-p entry))
    (should (eq 'tired-date (get-text-property 0 'face cell)))))

(ert-deftest tired-date-epoch-matches-a-directory-without-a-slash ()
  "A directory option reaches its entries with or without the slash."
  (let ((entry (tired--entry-create
                :name "bin"
                :path "/nix/store/abc-hello/bin"
                :type 'file
                :mtime 1)))
    (dolist (directory '("/nix/store/" "/nix/store"))
      (let ((tired-ignored-date-directory directory))
        (should (tired--date-expected-p entry))))))

(ert-deftest tired-date-cell-keeps-a-dated-store-path-plain ()
  "Only the epoch of the store dims, and only inside the store."
  (let ((tired-short-date nil))
    (dolist (case '(("/nix/store/abc-hello/bin" 1700000000)
                    ("/tmp/abc-hello/bin" 1)
                    ("/nix/store/abc-hello/bin" nil)))
      (let* ((entry (tired--entry-create
                     :name "bin"
                     :path (nth 0 case)
                     :type 'file
                     :mtime (nth 1 case)))
             (cell (tired--date-cell entry)))
        (if (nth 1 case)
            (progn
              (should (eq 'tired-date (get-text-property 0 'face cell)))
              (should-not (eq 'dired-ignored
                              (get-text-property 0 'face cell))))
          (should (equal "" cell)))))))

(ert-deftest tired-short-date-cell-prints-ten-digits ()
  "`tired-short-date' prints `%y%m%d%H%M' and bolds the day digits."
  (tired-test--with-fixture
    (tired root)
    (let* ((tired-short-date t)
           (entry (tired-test--entry "alpha.txt"))
           (cell (aref (tired--row entry 0) 3)))
      (should (string= cell (format-time-string "%y%m%d%H%M"
                                                (tired-entry-mtime entry))))
      (should (= 10 (string-width cell)))
      (should (equal '(tired-date tired-date-day)
                     (get-text-property 0 'face cell)))
      (should (equal '(tired-date tired-date-day)
                     (get-text-property 5 'face cell)))
      (should (eq 'tired-date (get-text-property 6 'face cell)))
      (should (eq 'tired-date (get-text-property 9 'face cell)))
      (should (equal '(tired-date tired-date-day)
                     (get-text-property 0 'font-lock-face cell)))
      (should (eq 'tired-date (get-text-property 6 'font-lock-face cell))))))

(ert-deftest tired-short-date-narrows-the-modified-column ()
  "`tired-short-date' takes six places from the Modified column."
  (let ((tired-short-mode nil))
    (let ((tired-short-date nil))
      (should (= 16 (nth 1 (aref (tired--format 20) 3))))
      (should (= 16 (tired--modified-places)))
      (should (= 49 (tired--fixed-column-width))))
    (let ((tired-short-date t))
      (should (= 10 (nth 1 (aref (tired--format 20) 3))))
      (should (= 10 (tired--modified-places)))
      (should (= 43 (tired--fixed-column-width))))
    (let ((tired-date-format "%Y-%m-%d %H:%M:%S"))
      (should (= 19 (tired--modified-places)))
      (should (= 19 (nth 1 (aref (tired--format 20) 3))))
      (should (= 52 (tired--fixed-column-width))))))

(ert-deftest tired-name-face-survives-font-lock ()
  "Font-lock refontification does not strip the directory face."
  (tired-test--with-fixture
    (tired root)
    (setq-local font-lock-defaults
                '((("alpha\\.txt\\>" (0 'bold)))))
    (let ((noninteractive nil))
      (font-lock-mode 1))
    (unwind-protect
        (progn
          (font-lock-ensure)
          (tired-test--goto "sub")
          (should (eq 'dired-directory
                      (get-text-property (point) 'font-lock-face)))
          (tired-test--goto "alpha.txt")
          (should (eq 'bold (get-text-property (point) 'face))))
      (let ((noninteractive nil))
        (font-lock-mode -1)))))

(ert-deftest tired-jump-from-file-buffer ()
  "Jumping from a file buffer opens its directory and marks the file."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-find-file)
    (let ((file-buffer (current-buffer)))
      (unwind-protect
          (progn
            (tired-jump)
            (should (derived-mode-p 'tired-mode))
            (should (equal tired--directory root))
            (should (equal (tired-entry-name (tired--row-at-point))
                           "alpha.txt")))
        (kill-buffer file-buffer)))))

(ert-deftest tired-jump-from-tired-buffer-goes-up ()
  "Jumping from a Tired buffer opens the parent and marks the directory."
  (tired-test--with-fixture
    (tired root)
    (let ((origin (current-buffer)))
      (tired-test--goto "sub")
      (tired-find-file)
      (tired-jump)
      (should (eq (current-buffer) origin))
      (should (equal (tired-entry-name (tired--row-at-point)) "sub")))))

(ert-deftest tired-jump-centers-the-origin-row ()
  "A jump puts the row of the origin buffer in the middle of the window."
  (tired-test--with-fixture
    ;; Twenty-four sibling directories give the origin row more rows
    ;; above it than half a batch window, so a centered window start
    ;; stays inside the listing.
    (dotimes (index 24)
      (make-directory (expand-file-name (format "d%02d" index))))
    (tired root)
    (let ((origin (current-buffer))
          (height (window-body-height)))
      (tired-test--goto "d15")
      (tired-find-file)
      (tired-jump)
      (should (eq (current-buffer) origin))
      (should (eq (window-buffer) origin))
      (should (equal (tired-entry-name (tired--row-at-point)) "d15"))
      (should (<= (abs (- (count-lines (window-start) (point))
                          (/ height 2)))
                  1)))))

(ert-deftest tired-jump-lands-on-a-collapsed-chain-component ()
  "A jump into a listing that folded the origin lands on its component."
  (tired-test--with-fixture
    ;; `m11' holds one child, `m11/m12', and that holds one child,
    ;; `m11/m12/m13', so the listing of ROOT folds the three levels
    ;; into one row.  `d00' sorts first, so the folded row is not the
    ;; row that point reaches at the top of the buffer.
    (make-directory (expand-file-name "d00") t)
    (make-directory (expand-file-name "m11/m12/m13" root) t)
    (dotimes (index 2)
      (with-temp-file (expand-file-name (format "m11/m12/m13/f%d" index) root)))
    (let ((m11 (file-name-as-directory (expand-file-name "m11" root))))
      (tired m11)
      (tired-jump)
      (should (equal tired--directory root))
      (should (> (point) (point-min)))
      (should (tired-entry-collapsed (tired--row-at-point)))
      (should (equal (tired-entry-name (tired--row-at-point)) "m11/m12/m13"))
      (should (equal (tired--path-key (tired-path-at-point))
                     (tired--path-key m11))))))

(ert-deftest tired-goto-path-lands-on-a-chain-component ()
  "A path inside a collapsed chain lands on the component that names it."
  (tired-test--with-fixture
    (make-directory (expand-file-name "a/b/c" root) t)
    (dotimes (index 2)
      (with-temp-file (expand-file-name (format "a/b/c/f%d" index) root)))
    (tired root)
    (tired-test--goto "a/b/c")
    (should (tired--goto-path (expand-file-name "a/b" root)))
    (should (equal (tired-entry-name (tired--row-at-point)) "a/b/c"))
    (should (equal (tired--path-key (tired-path-at-point))
                   (tired--path-key (expand-file-name "a/b" root))))))

(ert-deftest tired-goto-path-leaves-point-at-the-top-when-unlisted ()
  "A path that the listing does not show leaves point on the first line."
  (tired-test--with-fixture
    (tired root)
    (should-not (tired--goto-path (expand-file-name "absent/here" root)))
    (should (= (point) (point-min)))))

(ert-deftest tired-jump-leaves-the-origin-point-alone ()
  "A display action that picks no window keeps the calling buffer as it was."
  (tired-test--with-fixture
    (let ((buffer (find-file-noselect (expand-file-name "sub/inner.txt" root)))
          (tired-display-buffer-action
           '(display-buffer-no-window (allow-no-window . t))))
      (unwind-protect
          (with-current-buffer buffer
            (goto-char (point-max))
            (let ((listing (tired-jump)))
              (should (buffer-live-p listing))
              (with-current-buffer listing
                (should (equal (tired-entry-name (tired--row-at-point))
                               "inner.txt"))))
            (should (eq (current-buffer) buffer))
            (should (= (point) (point-max))))
        (kill-buffer buffer)))))

(ert-deftest tired-jump-uses-default-directory ()
  "Jumping from a buffer without a file uses `default-directory'."
  (tired-test--with-fixture
    (with-temp-buffer
      (setq default-directory root)
      (tired-jump)
      (should (derived-mode-p 'tired-mode))
      (should (equal tired--directory root)))))

(ert-deftest tired-project-opens-the-project-root ()
  "The command shows the root that the project reports."
  (tired-test--with-fixture
    (require 'project)
    (let ((project-root (file-name-as-directory
                         (expand-file-name "sub" root))))
      (cl-letf (((symbol-function 'project-current)
                 (lambda (&rest _) (cons 'transient project-root))))
        (tired-project))
      (should (derived-mode-p 'tired-mode))
      (should (equal tired--directory project-root)))))

(ert-deftest tired-project-expands-the-directories-of-the-origin-file ()
  "The command expands the directories that hide the origin file."
  (tired-test--with-fixture
    (require 'project)
    ;; A second file keeps `deep' from collapsing into a chain row, so
    ;; the assertion reads the row of the file and no chain component.
    (with-temp-file (expand-file-name "sub/deep/second.txt") (insert "s"))
    (let ((buffer (find-file-noselect
                   (expand-file-name "sub/deep/leaf.txt" root))))
      (unwind-protect
          (with-current-buffer buffer
            (cl-letf (((symbol-function 'project-current)
                       (lambda (&rest _) (cons 'transient root))))
              (tired-project))
            (should (derived-mode-p 'tired-mode))
            (should (equal tired--directory root))
            (should (equal (tired-entry-name (tired--row-at-point))
                           "leaf.txt"))
            (should (tired--inserted-p (expand-file-name "sub" root)))
            (should (tired--inserted-p (expand-file-name "sub/deep" root))))
        (kill-buffer buffer)))))

(ert-deftest tired-project-marks-the-origin-directory ()
  "A Tired buffer anchors on the directory that it lists."
  (tired-test--with-fixture
    (require 'project)
    (with-temp-file (expand-file-name "sub/deep/second.txt") (insert "s"))
    (let ((deep (file-name-as-directory (expand-file-name "sub/deep" root))))
      (tired deep)
      (cl-letf (((symbol-function 'project-current)
                 (lambda (&rest _) (cons 'transient root))))
        (tired-project))
      (should (equal tired--directory root))
      (should (equal (tired-entry-name (tired--row-at-point)) "deep"))
      (should (tired--inserted-p (expand-file-name "sub" root)))
      (should (equal (tired--path-key (tired-path-at-point))
                     (tired--path-key deep))))))

(ert-deftest tired-project-leaves-the-top-for-a-path-outside-the-root ()
  "A path that the project root does not hold takes no insert."
  (tired-test--with-fixture
    (require 'project)
    (let ((buffer (find-file-noselect (expand-file-name "alpha.txt" root)))
          (project-root (file-name-as-directory
                         (expand-file-name "sub" root))))
      (unwind-protect
          (with-current-buffer buffer
            (cl-letf (((symbol-function 'project-current)
                       (lambda (&rest _) (cons 'transient project-root))))
              (tired-project))
            (should (equal tired--directory project-root))
            (should (= (point) (point-min))))
        (kill-buffer buffer)))))

(ert-deftest tired-project-skips-a-directory-that-left-the-disk ()
  "A directory that the walk cannot read leaves the command no error."
  (tired-test--with-fixture
    (require 'project)
    (with-temp-file (expand-file-name "sub/deep/second.txt") (insert "s"))
    (let ((buffer (find-file-noselect
                   (expand-file-name "sub/deep/leaf.txt" root))))
      (unwind-protect
          (with-current-buffer buffer
            (delete-directory (expand-file-name "sub" root) t)
            (cl-letf (((symbol-function 'project-current)
                       (lambda (&rest _) (cons 'transient root))))
              (tired-project))
            (should (equal tired--directory root))
            (should-not (tired--inserted-p (expand-file-name "sub" root)))
            (should (= (point) (point-min))))
        (kill-buffer buffer)))))

(ert-deftest tired-project-reveals-without-a-window ()
  "A display action that picks no window still reveals in the listing."
  (tired-test--with-fixture
    (require 'project)
    (with-temp-file (expand-file-name "sub/deep/second.txt") (insert "s"))
    (let ((buffer (find-file-noselect
                   (expand-file-name "sub/deep/leaf.txt" root)))
          (tired-display-buffer-action
           '(display-buffer-no-window (allow-no-window . t))))
      (unwind-protect
          (with-current-buffer buffer
            (cl-letf (((symbol-function 'project-current)
                       (lambda (&rest _) (cons 'transient root))))
              (let ((listing (tired-project)))
                (should (buffer-live-p listing))
                (with-current-buffer listing
                  (should (equal (tired-entry-name (tired--row-at-point))
                                 "leaf.txt")))))
            (should (eq (current-buffer) buffer)))
        (kill-buffer buffer)))))

(ert-deftest tired-project-asks-for-a-project ()
  "A directory outside a project makes the command prompt."
  (tired-test--with-fixture
    (require 'project)
    (let (asked
          (project-root (file-name-as-directory
                         (expand-file-name "sub" root))))
      (cl-letf (((symbol-function 'project-current)
                 (lambda (maybe-prompt &optional _directory)
                   (setq asked maybe-prompt)
                   (cons 'transient project-root))))
        (tired-project))
      (should asked))))

(ert-deftest tired-directory-at-point-names-the-directory-row ()
  "Point on a directory row names that directory."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (should (equal (tired-directory-at-point)
                   (file-name-as-directory (expand-file-name "sub" root))))))

(ert-deftest tired-directory-at-point-names-the-file-parent ()
  "Point on a file row names the directory that holds the file."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should (equal (tired-directory-at-point) root))
    (tired-test--goto "beta.txt")
    (should (equal (tired-directory-at-point) root))))

(ert-deftest tired-directory-at-point-names-the-chain-component ()
  "Point on a collapsed chain names the component under point."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a" root) t)
    (with-temp-file (expand-file-name "chain/a/leaf.txt" root)
      (insert "leaf"))
    (tired root)
    (goto-char (point-min))
    (search-forward "chain/a/leaf.txt")
    (let ((start (car (tired--name-region))))
      (goto-char start)
      (should (equal (tired-directory-at-point)
                     (file-name-as-directory (expand-file-name "chain" root))))
      (goto-char (+ start 6))
      (should (equal (tired-directory-at-point)
                     (file-name-as-directory
                      (expand-file-name "chain/a" root))))
      (goto-char (+ start 8))
      (should (equal (tired-directory-at-point)
                     (file-name-as-directory
                      (expand-file-name "chain/a" root)))))))

(ert-deftest tired-directory-at-point-falls-back-to-the-listing ()
  "Point below the last row names the directory that the buffer lists."
  (tired-test--with-fixture
    (tired root)
    (goto-char (point-max))
    (should (equal (tired-directory-at-point) root))))

(ert-deftest tired-path-at-point-names-the-row ()
  "The path answer names the file itself, not its directory."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should (equal (tired-path-at-point)
                   (expand-file-name "alpha.txt" root)))
    (tired-test--goto "sub")
    (should (equal (tired-path-at-point) (expand-file-name "sub" root)))
    ;; The whole line answers, so a column past the name still names
    ;; the row.
    (tired-test--goto "alpha.txt")
    (end-of-line)
    (should (equal (tired-path-at-point)
                   (expand-file-name "alpha.txt" root)))))

(ert-deftest tired-path-at-point-falls-back-to-the-listing ()
  "Point below the last row names the directory that the buffer lists."
  (tired-test--with-fixture
    (tired root)
    (goto-char (point-max))
    (should (equal (tired-path-at-point) root))))

(ert-deftest tired-with-directory-at-point-binds-the-row-directory ()
  "The wrapper binds `default-directory' to the row directory."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (should (equal (tired-with-directory-at-point
                     (lambda () default-directory))
                   (file-name-as-directory (expand-file-name "sub" root))))))

(ert-deftest tired-run-at-point-runs-the-command-in-the-row-directory ()
  "A command that reads `default-directory' sees the row directory."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (let ((asked nil))
      (tired-run-at-point (lambda ()
                            (interactive)
                            (setq asked default-directory)))
      (should (equal asked
                     (file-name-as-directory (expand-file-name "sub" root)))))))

(ert-deftest tired-magit-status-runs-in-the-directory-at-point ()
  "The command runs Magit in the directory of the row at point."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (let ((asked nil))
      (cl-letf (((symbol-function 'magit-status)
                 (lambda (&optional directory)
                   (interactive)
                   (setq asked (or directory default-directory)))))
        (tired-magit-status))
      (should (equal asked
                     (file-name-as-directory (expand-file-name "sub" root)))))))

(ert-deftest tired-context-menu-offers-the-magit-status ()
  "A right click on a row offers the Magit status command."
  (skip-unless (require 'mouse nil t))
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let* ((event (tired-test--click 'mouse-3 (point)))
           (menu (tired-context-menu (make-sparse-keymap) event)))
      (should (lookup-key menu [tired-magit-status])))))

(ert-deftest tired-bookmark-round-trip ()
  "A Tired bookmark records the directory and restores the buffer."
  (tired-test--with-fixture
    (tired root)
    (let ((record (tired-bookmark-make-record)))
      (should (equal (car record) (abbreviate-file-name root)))
      (should (eq (cdr (assq 'handler record)) #'tired-bookmark-jump))
      (kill-buffer (current-buffer))
      (tired-bookmark-jump record)
      (should (derived-mode-p 'tired-mode))
      (should (equal tired--directory root)))))

(ert-deftest tired-bookmark-restores-the-filter ()
  "A bookmark keeps the active filter and restores it on a jump."
  (tired-test--with-fixture
    (tired root)
    (tired--apply-filter "beta")
    (let ((record (tired-bookmark-make-record)))
      (should (equal (bookmark-prop-get record 'tired-filter) "beta"))
      (kill-buffer (current-buffer))
      (tired-bookmark-jump record)
      (should (equal tired--filter "beta"))
      (should (equal (tired-test--names) '("beta.txt"))))))

(ert-deftest tired-bookmark-without-a-filter-leaves-it-alone ()
  "A record that names no filter keeps the filter of the buffer."
  (tired-test--with-fixture
    (tired root)
    (tired--apply-filter "alpha")
    (let ((record (tired-bookmark-make-record)))
      (setq record (seq-remove (lambda (cell) (eq (car-safe cell) 'tired-filter))
                               record))
      (tired-bookmark-jump record)
      (should (equal tired--filter "alpha")))))

(ert-deftest tired-records-the-directory-in-recentf ()
  "Opening a listing records the directory while recentf holds."
  (skip-unless (require 'recentf nil t))
  (tired-test--with-fixture
    (let ((recentf-list nil)
          (recentf-mode t))
      (tired root)
      ;; `recentf-add-file' abbreviates the name with the home
      ;; directory, and a check build puts the home directory above
      ;; the temporary tree.  Compare the names without a trailing
      ;; slash in both forms.
      (cl-labels ((normalize (file)
                    (directory-file-name (abbreviate-file-name file))))
        (should (member (normalize root)
                        (mapcar #'normalize recentf-list)))))))

(ert-deftest tired-skips-recentf-when-the-mode-is-off ()
  "A session without recentf keeps an untouched list."
  (skip-unless (require 'recentf nil t))
  (tired-test--with-fixture
    (let ((recentf-list nil)
          (recentf-mode nil))
      (tired root)
      (should-not recentf-list))))

(ert-deftest tired-insert-subdir-adds-indented-children ()
  "Inserting a directory shows its children below it, indented by depth."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    ;; `deep` holds one file, so it collapses into one row.
    (should (equal (tired-test--names)
                   '("sub" "deep/leaf.txt" "loop" "inner.txt"
                     ".hidden" "link" "alpha.txt" "beta.txt")))
    (should (equal (mapcar #'cdr (tired--display-rows t))
                   '(0 1 1 1 0 0 0 0)))
    (should (string-prefix-p
             "  inner.txt"
             (aref (tired--row
                    (tired--entry-for-path
                     (expand-file-name "sub/inner.txt" root))
                    1)
                   0)))))

(ert-deftest tired-insert-subdir-nests ()
  "Inserting a child section keeps the tree order."
  (tired-test--with-fixture
    (let ((tired-collapse-single-child nil))
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-test--goto "deep")
      (tired-insert-subdir)
      (should (equal (tired-test--names)
                     '("sub" "deep" "leaf.txt" "loop" "inner.txt"
                       ".hidden" "link" "alpha.txt" "beta.txt")))
      (should (equal (mapcar #'cdr (tired--display-rows t))
                     '(0 1 2 1 1 0 0 0 0))))))

(ert-deftest tired-toggle-subdir-removes-children ()
  "TAB inserts and removes one section."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-toggle-subdir)
    (should (member "inner.txt" (tired-test--names)))
    (tired-toggle-subdir)
    (should (equal (tired-test--names)
                   '("sub" ".hidden" "link" "alpha.txt" "beta.txt")))))

(ert-deftest tired-toggle-subdir-keeps-point-at-the-name ()
  "TAB keeps point at the start of the name of its row.
A deeply indented row must not move the cursor to the line start,
because `tired-next-line' leaves it on the name."
  (tired-test--with-fixture
    (make-directory (expand-file-name "sub/deep/nest" root) t)
    (tired-test--write "sub/deep/other.txt" "other")
    (tired-test--write "sub/deep/nest/a.txt" "a")
    (tired-test--write "sub/deep/nest/b.txt" "b")
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "deep")
    (tired-insert-subdir)
    (tired-test--goto "nest")
    (tired-next-line 0)
    (should (= 4 (current-column)))
    (tired-toggle-subdir)
    (should (equal "nest" (tired-entry-name (tired--row-at-point))))
    (should (= 4 (current-column)))
    (tired-toggle-subdir)
    (should (equal "nest" (tired-entry-name (tired--row-at-point))))
    (should (= 4 (current-column)))))

(ert-deftest tired-close-fold-closes-the-enclosing-directory ()
  "Point on a child row closes its directory and lands on its row."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (tired-close-fold)
    (should (equal "sub" (tired-entry-name (tired--row-at-point))))
    (should (= 0 (current-column)))
    (should-not (tired--inserted-p (expand-file-name "sub" root)))
    (should-not (member "inner.txt" (tired-test--names)))))

(ert-deftest tired-close-fold-closes-the-expanded-file ()
  "Point on a section closes the file that holds its sections."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-expand-file)
    (tired-test--goto-section "Intro")
    (tired-close-fold)
    (should (equal "notes.org" (tired-entry-name (tired--row-at-point))))
    (should (= 0 (current-column)))
    (should-not (tired--expanded-p (expand-file-name "notes.org" root)))
    (should-not (tired-test--sections))))

(ert-deftest tired-close-fold-closes-the-enclosing-section ()
  "Point on a child section closes its parent section."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n\n** Detail\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-expand-file)
    (tired-test--goto-section "Detail")
    (tired-close-fold)
    (should (equal "Intro" (tired-section-label (tired--row-at-point))))
    (should (= 2 (current-column)))
    (should (equal (tired-test--sections) '(("Intro" . 1))))
    (should (tired--expanded-p (expand-file-name "notes.org" root)))))

(ert-deftest tired-close-fold-climbs-out-of-the-tree ()
  "Repeated calls close one enclosing fold at a time.
A row that holds an open fold stays its parent's child, so the first
call closes the parent and not the row."
  (tired-test--with-fixture
    (let ((tired-collapse-single-child nil))
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-test--goto "deep")
      (tired-insert-subdir)
      (tired-test--goto "leaf.txt")
      (tired-close-fold)
      (should (equal "deep" (tired-entry-name (tired--row-at-point))))
      (should (= 2 (current-column)))
      (tired-close-fold)
      (should (equal "sub" (tired-entry-name (tired--row-at-point))))
      (should (= 0 (current-column)))
      (should-error (tired-close-fold) :type 'user-error))))

(ert-deftest tired-close-fold-needs-an-enclosing-row ()
  "A top-level row holds no fold above itself."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should-error (tired-close-fold) :type 'user-error)))

(ert-deftest tired-redraw-keeps-the-name-column ()
  "A redraw that a timer runs keeps point on the name of its row.
The idle size pass repaints the listing after a view command, and
`tired--goto-row' leaves point at the line start, so a deep row once
put the cursor inside the indent a moment after the toggle."
  (tired-test--with-fixture
    (let ((tired-collapse-single-child nil))
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-test--goto "deep")
      (tired--beginning-of-name)
      (should (= 2 (current-column)))
      (tired-test--flush-sizes)
      (should (equal "deep" (tired-entry-name (tired--row-at-point))))
      (should (= 2 (current-column)))
      (tired-sort)
      (should (equal "deep" (tired-entry-name (tired--row-at-point))))
      (should (= 2 (current-column))))))

(ert-deftest tired-redraw-keeps-the-point-column-inside-a-name ()
  "A reprint keeps point in the middle of a name.
The idle size pass repaints the listing while point sits inside a
name, and `tired--goto-row' leaves point at the line start.  The
redraw once put the cursor back on the first character of the name,
and on a nested row it put it inside the indent."
  (tired-test--with-fixture
    (let ((tired-collapse-single-child nil))
      (tired root)
      (tired-test--goto "sub")
      (tired--beginning-of-name)
      (forward-char 2)
      (should (= 2 (current-column)))
      (tired-test--flush-sizes)
      (should (equal "sub" (tired-entry-name (tired--row-at-point))))
      (should (= 2 (current-column)))
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-test--goto "deep")
      (tired--beginning-of-name)
      (forward-char 1)
      (should (= 3 (current-column)))
      (tired-test--flush-sizes)
      (should (equal "deep" (tired-entry-name (tired--row-at-point))))
      (should (= 3 (current-column))))))

(ert-deftest tired-goto-name-offset-stops-at-the-line ()
  "A name offset stays between the name start and the line end."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired--goto-name-offset 1000)
    (should (= (line-end-position) (point)))
    (tired--goto-name-offset -5)
    (should (= (tired--beginning-of-name) (point)))
    (tired--goto-name-offset 2)
    (should (= 2 (tired--name-offset)))))

(ert-deftest tired-remove-subdir-drops-descendants ()
  "Removing a section drops nested inserted sections as well."
  (tired-test--with-fixture
    (let ((tired-collapse-single-child nil))
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-test--goto "deep")
      (tired-insert-subdir)
      (tired-test--goto "sub")
      (tired-remove-subdir)
      (should (= 0 (hash-table-count tired--inserted)))
      (should (equal (tired-test--names)
                     '("sub" ".hidden" "link" "alpha.txt" "beta.txt"))))))

(ert-deftest tired-insert-subdir-rejects-files ()
  "Inserting a file signals a user error."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should-error (tired-insert-subdir) :type 'user-error)))

(ert-deftest tired-refresh-keeps-inserted-sections ()
  "Refresh reloads inserted directories and keeps the sections."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (with-temp-file (expand-file-name "sub/new.txt") (insert "new"))
    (tired-refresh)
    (should (member "new.txt" (tired-test--names)))
    (should (tired--inserted-p (expand-file-name "sub" root)))))

(ert-deftest tired-insert-subdir-expands-symlink-directory ()
  "An inserted symlink to a directory shows its children."
  (tired-test--with-fixture
    (let ((link (expand-file-name "dirlink" root)))
      (make-symbolic-link (expand-file-name "sub" root) link)
      (tired root)
      (tired-test--goto "dirlink")
      (should (eq 'symlink (tired-entry-type (tired--row-at-point))))
      (tired-toggle-subdir)
      (should (member "inner.txt" (tired-test--names)))
      (should (member "deep/leaf.txt" (tired-test--names)))
      (should (tired--inserted-p link))
      (tired-toggle-subdir)
      (should-not (member "inner.txt" (tired-test--names))))))

(ert-deftest tired-insert-subdir-guards-symlink-cycles ()
  "A symlink back to an ancestor does not recurse."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "loop")
    (tired-insert-subdir)
    (should (= 8 (length (tired-test--names))))))

(defmacro tired-test--with-remote (root added &rest body)
  "Treat every path below ROOT as remote, record watches in ADDED and run BODY."
  (declare (indent 2) (debug t))
  `(cl-letf (((symbol-function 'file-remote-p)
              (lambda (path &rest _) (string-prefix-p ,root path)))
             ((symbol-function 'file-notify-add-watch)
              (lambda (directory &rest _) (push directory ,added) nil)))
     ,@body))

(defun tired-test--tree-with-files (root count)
  "Create, under ROOT, COUNT directories, each with two files.
Two files keep a directory from collapsing into a single row, so
every directory prints one row and adds two rows when it expands."
  (dotimes (index count)
    (let ((directory (expand-file-name (format "dir%03d" index) root)))
      (make-directory directory)
      (with-temp-file (expand-file-name "one.txt" directory) (insert "1"))
      (with-temp-file (expand-file-name "two.txt" directory) (insert "2")))))

(ert-deftest tired-expand-all-inserts-every-directory-when-it-fits ()
  "A tree that fits the window expands on the first display."
  (tired-test--with-fixture
    (let ((tired-expand-all-if-fits t))
      (tired root)
      (should (tired--inserted-p (expand-file-name "sub" root)))
      ;; The link back to the root expands to no new row.
      (should (tired--inserted-p (expand-file-name "sub/loop" root)))
      (should-not tired--expand-fits-cut)
      (should (equal (tired-test--names)
                     '("sub" "deep/leaf.txt" "loop" "inner.txt"
                       ".hidden" "link" "alpha.txt" "beta.txt"))))))

(ert-deftest tired-expand-all-fills-a-tall-tree-to-the-budget ()
  "A tree that would scroll fills the window and marks the cut."
  (tired-test--with-fixture
    (let ((tired-expand-all-if-fits t))
      (tired-test--tree-with-files root 8)
      (tired root)
      (let* ((base 13)
             (height (window-body-height)))
        ;; The collapsed listing fits the window, and the full tree
        ;; would not, so only the expansion can decide the answer.
        (should (<= base height))
        (should (> (+ base 16) height))
        ;; Each directory adds two rows, so the fill stops on the row
        ;; that passes the budget and keeps the rows below it.
        (should (= (+ base (* 2 (/ (- height base) 2)))
                   (length (tired--display-rows t))))
        (should (= (/ (- height base) 2)
                   (hash-table-count tired--inserted)))
        (should tired--expand-fits-cut)
        (should (string-match-p "tree cut" (tired--mode-line)))))))

(ert-deftest tired-expand-all-takes-a-level-before-a-subtree ()
  "A fill takes a sibling before the children of a row that it read.
Only a level fill reads the next depth after every row of the
current depth, so the sibling never loses its rows to a subtree."
  (tired-test--with-fixture
    (make-directory (expand-file-name "a/a1" root) t)
    (tired-test--write "a/a1/one.txt" "1")
    (tired-test--write "a/a1/two.txt" "2")
    (make-directory (expand-file-name "b" root))
    (tired-test--write "b/one.txt" "1")
    (tired-test--write "b/two.txt" "2")
    (let ((tired-collapse-single-child nil)
          (budget nil))
      (tired root)
      ;; The budget holds the rows of `a' and of `b', and the rows of
      ;; the children of `a' pass it.
      (setq budget (+ (length (tired--display-rows t)) 3))
      (should (<= budget (window-body-height)))
      (let ((tired-expand-all-if-fits t))
        (cl-letf (((symbol-function 'tired--row-budget)
                   (lambda (_window) budget)))
          (tired--expand-all-in-buffer (current-buffer) (selected-window))))
      (should (tired--inserted-p (expand-file-name "a" root)))
      (should (tired--inserted-p (expand-file-name "b" root)))
      (should-not (tired--inserted-p (expand-file-name "a/a1" root)))
      (should (= budget (length (tired--display-rows t))))
      (should tired--expand-fits-cut))))

(ert-deftest tired-expand-all-skips-a-directory-that-a-rule-hides ()
  "A hidden directory stays collapsed, whether or not the listing shows it."
  (tired-test--with-fixture
    (tired root)
    (let ((tired-expand-all-if-fits t)
          (tired-hidden-regexps '("^sub$"))
          (tired--show-hidden t))
      (tired--expand-all-in-buffer (current-buffer) (selected-window))
      (should-not (tired--inserted-p (expand-file-name "sub" root)))
      (should-not tired--expand-fits-cut))))

(ert-deftest tired-expand-all-leaves-a-longer-base-listing-collapsed ()
  "A listing that already scrolls stays collapsed."
  (tired-test--with-fixture
    (let ((tired-expand-all-if-fits t))
      (tired-test--tree-with-files root 30)
      (tired root)
      (should (> (length (tired--display-rows t)) (window-body-height)))
      (should (zerop (hash-table-count tired--inserted)))
      (should (= 35 (length (tired--display-rows t)))))))

(ert-deftest tired-expand-all-reads-only-a-prefix-of-a-huge-tree ()
  "The trial stops reading directories when the budget passes."
  (tired-test--with-fixture
    (let ((tired-expand-all-if-fits t)
          (tired-collapse-single-child nil)
          (reads 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (tired-test--tree-with-files root 200)
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (&rest arguments)
                   (setq reads (1+ reads))
                   (apply original arguments))))
        (tired root)
        (should (zerop (hash-table-count tired--inserted)))
        ;; One read serves the listing, and no read reaches a child.
        (should (= 1 reads))))))

(ert-deftest tired-expand-by-level-keeps-the-rows-that-fit ()
  "The fill keeps a tree that fits and leaves no cut behind."
  (tired-test--with-fixture
    (tired root)
    (let ((result (tired--expand-by-level 8)))
      ;; The fixture prints eight rows with the directories read.
      (should (= 8 (length (tired--display-rows t))))
      (should (consp (car result)))
      (should-not (cdr result))
      (should (tired--inserted-p (expand-file-name "sub" root))))))

(ert-deftest tired-expand-by-level-drops-the-insert-that-passes ()
  "An insert that passes the limit leaves the listing again."
  (tired-test--with-fixture
    (tired root)
    (let* ((base (length (tired--display-rows t)))
           (result (tired--expand-by-level base)))
      ;; One insert passes the limit, so the listing keeps its base rows.
      (should (= base (length (tired--display-rows t))))
      (should (zerop (hash-table-count tired--inserted)))
      (should (null (car result)))
      (should (cdr result)))))

(ert-deftest tired-expand-all-budget-reads-the-window-and-the-line ()
  "The row budget divides the body pixels by one default line."
  (tired-test--with-fixture
    (tired root)
    (let ((window (selected-window)))
      (should (= (floor (window-body-height window t)
                        (default-line-height))
                 (tired--row-budget window))))))

(ert-deftest tired-expand-all-honours-the-option ()
  "A nil option keeps the tree collapsed."
  (tired-test--with-fixture
    (tired root)
    (should (zerop (hash-table-count tired--inserted)))
    (should-not tired--expand-fits-done)))

(ert-deftest tired-expand-all-drops-a-tree-that-a-tall-row-scrolls ()
  "A printed listing taller than the body drops the rows of the fill."
  (tired-test--with-fixture
    (let ((tired-expand-all-if-fits t))
      (cl-letf (((symbol-function 'tired--printed-overflow)
                 (lambda (_window) 5)))
        (tired root)
        (should (zerop (hash-table-count tired--inserted)))
        (should-not tired--expand-fits-cut)
        (should (equal (tired-test--names)
                       '("sub" ".hidden" "link" "alpha.txt"
                         "beta.txt")))))))

(ert-deftest tired-refresh-survives-an-unreadable-directory ()
  "A directory that cannot be read leaves no table, not an error."
  (tired-test--with-fixture
    (let ((broken (expand-file-name "sub" root))
          (original (symbol-function 'directory-files-and-attributes)))
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (should (member "inner.txt" (tired-test--names)))
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (directory &rest arguments)
                   (if (equal (directory-file-name
                               (expand-file-name directory))
                              (directory-file-name broken))
                       (signal 'file-error
                               (list "Reading directory" directory))
                     (apply original directory arguments)))))
        (tired-refresh))
      (should (member "sub" (tired-test--names)))
      (should-not (member "inner.txt" (tired-test--names))))))

(ert-deftest tired-size-walk-leaves-an-unreadable-directory-unread ()
  "An unreadable directory stores and keeps no child count for Elements."
  (tired-test--with-fixture
    (let ((broken (expand-file-name "sub" root))
          (original (symbol-function 'tired--directory-read))
          (tired-directory-size t))
      (tired root)
      (tired-test--flush-sizes)
      (let ((key (tired--path-key broken)))
        (should (gethash key tired--child-cache))
        (cl-letf (((symbol-function 'tired--directory-read)
                   (lambda (directory)
                     (if (equal (directory-file-name
                                 (expand-file-name directory))
                                (directory-file-name broken))
                         nil
                       (funcall original directory)))))
          (tired-refresh)
          (tired-test--flush-sizes)
          (should-not (gethash key tired--child-cache)))))))

(ert-deftest tired-expand-all-skips-a-directory-that-a-read-fails ()
  "A directory that fails to read stays collapsed, and the trial goes on."
  (tired-test--with-fixture
    (make-directory (expand-file-name "other" root))
    (with-temp-file (expand-file-name "other/one.txt") (insert "1"))
    (with-temp-file (expand-file-name "other/two.txt") (insert "2"))
    (let ((tired-expand-all-if-fits t)
          (broken (expand-file-name "sub" root))
          (original (symbol-function 'directory-files-and-attributes)))
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (directory &rest arguments)
                   (if (equal (directory-file-name
                               (expand-file-name directory))
                              (directory-file-name broken))
                       (signal 'file-error
                               (list "Reading directory" directory))
                     (apply original directory arguments)))))
        (tired root)
        (should-not (tired--inserted-p broken))
        (should (tired--inserted-p (expand-file-name "other" root)))))))

(ert-deftest tired-expand-all-skips-a-remote-directory ()
  "A remote directory stays collapsed, and the attempt still runs."
  (tired-test--with-fixture
    (let ((tired-expand-all-if-fits t)
          (added nil))
      (tired-test--with-remote root added
        (tired root)
        (should (zerop (hash-table-count tired--inserted)))
        (should tired--expand-fits-done)))))

(ert-deftest tired-expand-all-tries-once-per-buffer ()
  "A collapse that the user makes after the attempt stays collapsed."
  (tired-test--with-fixture
    (let ((tired-expand-all-if-fits t))
      (tired root)
      (should (tired--inserted-p (expand-file-name "sub" root)))
      (tired-test--goto "sub")
      (tired-remove-subdir)
      (should-not (tired--inserted-p (expand-file-name "sub" root)))
      (tired--expand-all-in-buffer (current-buffer) (selected-window))
      (should-not (tired--inserted-p (expand-file-name "sub" root)))
      (should tired--expand-fits-done))))

(ert-deftest tired-expand-all-waits-for-a-window ()
  "A listing that no window shows finishes the attempt on display."
  (tired-test--with-fixture
    (let* ((tired-expand-all-if-fits t)
           (buffer (tired-noselect root)))
      (with-current-buffer buffer
        (should tired--expand-fits-pending)
        (should (zerop (hash-table-count tired--inserted)))
        (set-window-buffer (selected-window) buffer)
        (tired--window-buffer-changed (selected-window))
        (should (timerp tired--expand-fits-timer))
        (cancel-timer tired--expand-fits-timer)
        (setq tired--expand-fits-timer nil)
        (tired--expand-all-timer buffer (selected-window))
        (should (tired--inserted-p (expand-file-name "sub" root)))
        (should-not tired--expand-fits-pending)))))

(ert-deftest tired-expand-all-ignores-a-window-that-leaves-the-listing ()
  "A window that moved to another buffer schedules no expansion."
  (tired-test--with-fixture
    (let* ((tired-expand-all-if-fits t)
           (buffer (tired-noselect root))
           (window (selected-window)))
      (with-current-buffer buffer
        (should tired--expand-fits-pending)
        (with-temp-buffer
          (set-window-buffer window (current-buffer))
          (with-current-buffer buffer
            (tired--window-buffer-changed window)))
        (should-not (timerp tired--expand-fits-timer))
        (should tired--expand-fits-pending)))))

(ert-deftest tired-selection-targets-cover-inserted-entries ()
  "Selection and targets work inside inserted sections."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (tired-select-toggle)
    (should (equal (mapcar #'tired-entry-name (tired--selection-targets))
                   '("inner.txt")))
    (tired-select-none)
    (tired-select-all)
    (should (= 8 (length (tired--selection-targets))))))

(ert-deftest tired-region-drives-targets ()
  "The active region sets the targets when the selection is empty."
  (tired-test--with-fixture
    (tired root)
    (tired-test--mark-row-range "alpha.txt" "beta.txt")
    (should (equal (tired-test--target-names) '("alpha.txt" "beta.txt")))
    (should-not tired--selection)))

(ert-deftest tired-region-includes-the-row-at-point ()
  "A region that ends at a line start keeps that row."
  (tired-test--with-fixture
    (tired root)
    (transient-mark-mode 1)
    (tired-test--goto "link")
    (beginning-of-line)
    (push-mark (point) t t)
    (tired-test--goto "alpha.txt")
    (beginning-of-line)
    (should (equal (tired-test--target-names) '("link" "alpha.txt")))
    (deactivate-mark)
    (tired-test--goto "alpha.txt")
    (beginning-of-line)
    (push-mark (point) t t)
    (tired-test--goto "link")
    (beginning-of-line)
    (should (equal (tired-test--target-names) '("link" "alpha.txt")))))

(ert-deftest tired-region-follows-the-line-motions ()
  "A line motion extends the region to the row that it reaches.
The name motion and the plain motion both add the row at point, so
the indent of the row decides nothing."
  (tired-test--with-fixture
    (tired root)
    (transient-mark-mode 1)
    (tired-test--goto "link")
    (beginning-of-line)
    (push-mark (point) t t)
    (tired-next-line)
    (should (equal (tired-test--target-names) '("link" "alpha.txt")))
    (tired-next-line)
    (should (equal (tired-test--target-names)
                   '("link" "alpha.txt" "beta.txt")))
    (deactivate-mark)
    (tired-test--goto "link")
    (beginning-of-line)
    (push-mark (point) t t)
    (forward-line 1)
    (should (equal (tired-test--target-names) '("link" "alpha.txt")))))

(ert-deftest tired-region-loses-to-the-selection ()
  "An explicit selection wins over the active region."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "link")
    (tired-select-toggle)
    (tired-test--mark-row-range "alpha.txt" "beta.txt")
    (should (equal (tired-test--target-names) '("link")))))

(ert-deftest tired-region-copy-path-copies-every-row ()
  "Copy acts on the region and then deactivates it."
  (tired-test--with-fixture
    (tired root)
    (tired-test--mark-row-range "alpha.txt" "beta.txt")
    (tired-copy-path)
    (should (equal (current-kill 0)
                   (concat (expand-file-name "alpha.txt" root)
                           "\n"
                           (expand-file-name "beta.txt" root))))
    (should-not (use-region-p))))

(ert-deftest tired-region-over-sections-targets-the-file ()
  "A region over the headings of a file reaches that file once.
The file row may lie inside the same region, and it joins once."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* one\n** one-a\n* two\n")
    (tired root)
    (transient-mark-mode 1)
    (tired-expand-file "notes.org")
    (tired-test--goto-section "one")
    (beginning-of-line)
    (push-mark (point) t t)
    (tired-test--goto-section "two")
    (beginning-of-line)
    (should (equal (tired-test--target-names) '("notes.org")))
    (deactivate-mark)
    (tired-test--goto "notes.org")
    (beginning-of-line)
    (push-mark (point) t t)
    (tired-test--goto-section "two")
    (beginning-of-line)
    (should (equal (tired-test--target-names) '("notes.org")))))

(ert-deftest tired-region-drives-insert-subdir ()
  "Insert acts on every directory that the region holds."
  (tired-test--with-fixture
    (make-directory (expand-file-name "extra/zeta" root) t)
    (let ((tired-collapse-single-child nil))
      (tired root)
      (tired-test--mark-row-range "extra" "sub")
      (tired-insert-subdir)
      (should (tired--inserted-p (expand-file-name "extra" root)))
      (should (tired--inserted-p (expand-file-name "sub" root)))
      (should (member "zeta" (tired-test--names)))
      (should (= 2 (length tired--selection))))))

(ert-deftest tired-region-drives-expand-file ()
  "Expand acts on every file with a handler in the region."
  (tired-test--with-fixture
    (tired-test--write "one.org" "* a\n* b\n")
    (tired-test--write "two.org" "* c\n* d\n")
    (tired root)
    (tired-test--mark-row-range "one.org" "two.org")
    (tired-expand-file)
    (should (tired--expanded-p (expand-file-name "one.org" root)))
    (should (tired--expanded-p (expand-file-name "two.org" root)))
    (should (member "a" (mapcar #'car (tired-test--sections))))))

(ert-deftest tired-region-drives-toggle-subdir ()
  "Toggle expands every handled file in the region."
  (tired-test--with-fixture
    (tired-test--write "one.org" "* a\n* b\n")
    (tired-test--write "two.org" "* c\n* d\n")
    (tired root)
    (tired-test--mark-row-range "one.org" "two.org")
    (tired-toggle-subdir)
    (should (tired--expanded-p (expand-file-name "one.org" root)))
    (should (tired--expanded-p (expand-file-name "two.org" root)))))

(ert-deftest tired-select-none-clears-the-region ()
  "Clear drops both target sources, so a region never survives it."
  (tired-test--with-fixture
    (tired root)
    (tired-test--mark-row-range "link" "alpha.txt")
    (should (use-region-p))
    (tired-select-none)
    (should-not (use-region-p))
    (should-not tired--selection)
    (should (equal (tired-test--target-names) '("alpha.txt")))))

(ert-deftest tired-select-none-at-point-unmarks-one-row ()
  "Unmark drops the row at point alone and moves down."
  (tired-test--with-fixture
    (tired root)
    (tired-select-all)
    (tired-test--goto "alpha.txt")
    (let ((line (line-number-at-pos)))
      (tired-select-none-at-point)
      (should (= (line-number-at-pos) (1+ line))))
    (should (= 4 (length tired--selection)))
    (should-not (member (expand-file-name "alpha.txt" root)
                        tired--selection))
    (should (= 4 (tired-test--overlay-count 'tired-selection)))))

(ert-deftest tired-select-none-at-point-keeps-an-unselected-row ()
  "Unmark on a row outside the selection changes nothing but point."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (tired-test--goto "alpha.txt")
    (let ((line (line-number-at-pos)))
      (tired-select-none-at-point)
      (should (= (line-number-at-pos) (1+ line))))
    (should (equal tired--selection
                   (list (expand-file-name "beta.txt" root))))))

(ert-deftest tired-select-none-at-point-refuses-a-section-row ()
  "A section row stands for its file, so unmark signals an error."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* one\n** one-a\n")
    (tired root)
    (tired-expand-file "notes.org")
    (tired-test--goto-section "one")
    (should-error (tired-select-none-at-point) :type 'user-error)))

(ert-deftest tired-select-none-at-point-unflags-a-flagged-row ()
  "Unmark drops the deletion flag of the row at point."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (tired-test--goto "alpha.txt")
        (tired-select-none-at-point)
        (should-not tired--flagged-deletion)
        (should-not tired--delete-timer)
        (should (file-exists-p (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-selection-keys-split-the-row-and-the-whole-listing ()
  "The lower-case key unmarks one row, the capital key clears all."
  (should (eq (lookup-key tired-mode-map "u")
              #'tired-select-none-at-point))
  (should (eq (lookup-key tired-mode-map "U") #'tired-select-none)))

(ert-deftest tired-narrow-to-selection-accepts-a-region ()
  "Narrow reads the region when the selection stays empty."
  (tired-test--with-fixture
    (tired root)
    (tired-test--mark-row-range "alpha.txt" "beta.txt")
    (tired-narrow-to-selection)
    (should (equal (tired-test--names) '("alpha.txt" "beta.txt")))))

(ert-deftest tired-mode-line-reports-the-region-size ()
  "The mode line gives the region the count and the size of a selection.
A directory in the region adds its whole subtree, as a selected
directory does."
  (tired-test--with-fixture
    (tired root)
    (tired-test--flush-sizes)
    (tired-test--mark-row-range "alpha.txt" "beta.txt")
    (tired--update-mode-line)
    (should (string-match-p "2 in region, 43" (tired--mode-line)))
    (deactivate-mark)
    (tired-test--mark-row-range "sub" ".hidden")
    (tired--update-mode-line)
    (should (string-match-p "2 in region, 10" (tired--mode-line)))
    (deactivate-mark)
    (tired-test--mark-row-range ".hidden" "beta.txt")
    (tired--update-mode-line)
    (should (string-match-p "4 in region, 53" (tired--mode-line)))))

(ert-deftest tired-redraw-restores-the-mark-by-path ()
  "Refresh and sort keep the mark on the same entry."
  (tired-test--with-fixture
    (tired root)
    (transient-mark-mode 1)
    (tired-test--goto "beta.txt")
    (beginning-of-line)
    (push-mark (point) t t)
    (tired-refresh)
    (should (equal (tired-entry-name (tired--row-at (mark t)))
                   "beta.txt"))
    (tired--sort-by-column 'size)
    (should (equal (tired-entry-name (tired--row-at (mark t)))
                   "beta.txt"))))

(ert-deftest tired-redraw-keeps-point-in-a-window-that-lost-selection ()
  "A redraw of a background window keeps its point.
The window size hook redraws a listing while another window holds the
selection, so the redraw reads the window point, not the buffer point,
and it puts that window point back after the reprint."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (let* ((listing (selected-window))
           (other (split-window)))
      (unwind-protect
          (progn
            (set-window-buffer other (get-buffer-create " *tired-test-other*"))
            (select-window other)
            (with-current-buffer (window-buffer listing)
              (tired--redraw listing)
              (should (equal "beta.txt"
                             (tired-entry-name
                              (tired--row-at (window-point listing)))))))
        (delete-window other)
        (when (get-buffer " *tired-test-other*")
          (kill-buffer " *tired-test-other*"))))))

(ert-deftest tired-redraw-keeps-the-window-start ()
  "A redraw keeps the scroll position of a long listing.
The reprint erases the buffer, and the erase also collapses the
display start marker, so point would land at the bottom of a window
that starts at the first line."
  (tired-test--with-fixture
    (dotimes (index 40)
      (tired-test--write (format "n%02d.txt" index) "x"))
    (tired root)
    (let ((window (selected-window)))
      (goto-char (point-min))
      (forward-line 9)
      (set-window-start window (point))
      (goto-char (point-min))
      (forward-line 29)
      (set-window-point window (point))
      (tired--redraw window)
      (should (= 10 (line-number-at-pos (window-start window))))
      (should (= 30 (line-number-at-pos (window-point window)))))))

(ert-deftest tired-redraw-walks-the-tree-once ()
  "A redraw builds one row list for the width pass and the print.
Before the cache, the name column width walked the tree and the
printer walked it again, so a redraw cost two walks."
  (tired-test--with-fixture
    (tired root)
    (let ((calls 0)
          (original (symbol-function 'tired--display-rows)))
      (cl-letf (((symbol-function 'tired--display-rows)
                 (lambda (&optional visible-only)
                   (setq calls (1+ calls))
                   (funcall original visible-only))))
        (tired--redraw))
      (should (= calls 1)))))

(ert-deftest tired-redraw-walks-once-for-an-empty-listing ()
  "An empty visible listing still builds its row list only once.
`tired--rows' is nil for an empty listing, so `tired--rows-ready'
must keep the width pass, the print and the size queue from walking
the tree again."
  (tired-test--with-fixture
    (tired root)
    (setq tired--filter "no entry matches this")
    (let ((calls 0)
          (original (symbol-function 'tired--display-rows)))
      (cl-letf (((symbol-function 'tired--display-rows)
                 (lambda (&optional visible-only)
                   (setq calls (1+ calls))
                   (funcall original visible-only))))
        (tired--redraw))
      (should (= calls 1)))))

(ert-deftest tired-mode-line-is-empty-without-state ()
  "A plain listing shows no bracket group in the mode line."
  (tired-test--with-fixture
    (let ((tired-auto-revert t)
          (tired-collapse-single-child t))
      (tired root)
      (should (equal "" (tired--mode-line)))
      (tired-test--goto "alpha.txt")
      (tired-select-toggle)
      (should (string-prefix-p " [1 selected" (tired--mode-line))))))

(ert-deftest tired-mode-line-counts-hidden-entries ()
  "The mode line reports the entries that `tired-hidden-regexps' hides."
  (tired-test--with-fixture
    (let ((tired-hidden-regexps '("\\.txt\\'")))
      (tired root)
      (should (string-match-p "2 hidden" (tired--mode-line))))))

(ert-deftest tired-mode-line-counts-the-region ()
  "The mode line reports the region when the selection is empty."
  (tired-test--with-fixture
    (tired root)
    (tired-test--mark-row-range "link" "alpha.txt")
    (should (string-match-p "2 in region" (tired--mode-line)))
    (tired-select-toggle)
    (should-not (string-match-p "in region" (tired--mode-line)))))

(ert-deftest tired-mode-line-is-a-plain-string ()
  "The mode line data holds a string, not a `:eval' form.
Redisplay therefore formats no string and walks no tree, which the
old `:eval' element did on every frame refresh."
  (tired-test--with-fixture
    (tired root)
    (tired-select-all)
    (should (stringp (car (last mode-line-format))))
    (should (equal (car (last mode-line-format)) (tired--mode-line)))
    (should-not (seq-some (lambda (element)
                            (and (consp element) (eq (car element) :eval)))
                          mode-line-format))))

(ert-deftest tired-mode-line-follows-a-region-change ()
  "A new region updates the cached mode line at once.
A redraw does not run for a region change, so the buffer-local
`post-command-hook' must refresh the string."
  (tired-test--with-fixture
    (tired root)
    (tired-test--mark-row-range "alpha.txt" "beta.txt")
    (should-not (string-match-p "in region" (car (last mode-line-format))))
    ;; Batch Emacs runs no command loop, so the test runs the hook that
    ;; the loop would run.
    (run-hooks 'post-command-hook)
    (should (string-match-p "2 in region" (car (last mode-line-format))))))

(ert-deftest tired-mode-line-escapes-a-percent-sign ()
  "A filter with a percent sign survives the mode line reader.
The reader takes one sign as the start of a substitution, so a
literal one needs two."
  (tired-test--with-fixture
    (tired root)
    (tired--apply-filter "50%")
    (should (string-match-p "50%%" (car (last mode-line-format))))))

(ert-deftest tired-filter-reads-in-the-mode-line-bracket ()
  "The filter joins the hidden count in the one mode line bracket.
The header line reports no filter, so the state reads in one place."
  (tired-test--with-fixture
    (let ((tired-hidden-regexps '("\\.txt\\'")))
      (tired root)
      (tired--apply-filter "alp")
      (should (string-match-p "filter: alp" (tired--mode-line)))
      (should (string-match-p "2 hidden" (tired--mode-line)))
      (should-not (string-match-p "filter" (tired--header-title))))))

(ert-deftest tired-select-invert-flips-visible-entries ()
  "Inverting selects every visible entry that was not selected."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-select-invert)
    (should (equal (sort (mapcar #'tired-entry-name
                                 (tired--selection-targets))
                         #'string<)
                   '(".hidden" "beta.txt" "link" "sub")))))

(ert-deftest tired-selection-size-counts-a-directory-subtree ()
  "The selection size adds file sizes and each directory subtree."
  (tired-test--with-fixture
    (tired root)
    (tired-test--flush-sizes)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (tired-test--goto "sub")
    (tired-select-toggle)
    (should (= 52 (tired--selection-size)))
    (should (string-match-p "3 selected, 52" (tired--mode-line)))))

(ert-deftest tired-selection-size-reads-no-row ()
  "The mode line sums a selection without walking the displayed rows.
A walk per selection change costs more than a whole print of a large
listing, and the parent tables already hold every selected entry."
  (tired-test--with-fixture
    (tired root)
    (tired--set-selection (list (expand-file-name "alpha.txt" root)))
    (let ((walks 0))
      (cl-letf (((symbol-function 'tired--display-rows)
                 (lambda (&rest _)
                   (setq walks (1+ walks))
                   nil)))
        (should (string-match-p "1 selected, 3" (tired--mode-line))))
      (should (= 0 walks)))))

(ert-deftest tired-selection-size-reads-the-rows-for-a-chain-leaf ()
  "A selected chain leaf keeps its size, though no parent table holds it."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/only" root) t)
    (with-temp-file (expand-file-name "chain/only/leaf.txt" root)
      (insert "abcd"))
    (tired root)
    (tired-test--goto "chain/only/leaf.txt")
    (tired-select-toggle)
    (should (= 4 (tired--selection-size)))))

(ert-deftest tired-selection-targets-keep-a-hidden-selected-row ()
  "A hidden selected row stays the target instead of the row at point."
  (tired-test--with-fixture
    (tired root)
    (tired--set-selection (list (expand-file-name "alpha.txt" root)))
    (let ((tired-hidden-regexps '("alpha\\.txt\\'")))
      (tired-refresh)
      (tired-test--goto "beta.txt")
      (should (equal (mapcar #'tired-entry-name
                             (tired--selection-targets))
                     '("alpha.txt"))))))

(ert-deftest tired-selection-keeps-a-hidden-collapsed-chain-leaf ()
  "A hidden collapsed chain leaf stays a selection target with a size."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (tired-test--write "chain/a/b/file.txt" "abcd")
    (tired root)
    (let ((leaf (expand-file-name "chain/a/b/file.txt" root)))
      (tired-test--goto "chain/a/b/file.txt")
      (tired-select-toggle)
      (should (equal tired--selection (list leaf)))
      (let ((tired-hidden-regexps '("file\\.txt\\'")))
        (tired-refresh)
        (should (equal tired--selection (list leaf)))
        (should (equal (mapcar #'tired-entry-name (tired--selection-targets))
                       '("file.txt")))
        (should (= 4 (tired--selection-size)))))))

(ert-deftest tired-selection-size-counts-a-hidden-selected-row ()
  "A selected row that a hidden rule hides still adds its bytes.
The selection keeps the path, so the number of selected rows and the
bytes they add agree."
  (tired-test--with-fixture
    (let ((tired-hidden-regexps '("\\.hidden\\'")))
      (tired root)
      (tired--set-selection (list (expand-file-name ".hidden" root)))
      (should (= 1 (tired--selection-size)))
      (should (string-match-p "1 selected, 1" (tired--mode-line))))))

(ert-deftest tired-narrow-shows-selection-and-widens ()
  "Narrowing hides unselected entries and widening restores them."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (tired-narrow-to-selection)
    (should (equal (tired-test--names) '("alpha.txt" "beta.txt")))
    (should (string-match-p "narrowed" (tired--header-title)))
    (tired-widen)
    (should (= 5 (length (tired-test--names))))))

(ert-deftest tired-narrow-keeps-ancestor-directories ()
  "A narrowed entry inside a section keeps its parent row visible."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (tired-select-toggle)
    (tired-narrow-to-selection)
    (should (equal (tired-test--names) '("sub" "inner.txt")))))

(ert-deftest tired-narrow-prunes-deleted-paths ()
  "Refresh drops narrowed paths that vanished and widens when empty."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (tired-narrow-to-selection)
    (delete-file (expand-file-name "beta.txt" root))
    (tired-refresh)
    (should-not tired--narrowed)
    (should (= 4 (length (tired-test--names))))))

(ert-deftest tired-watch-directories-follow-inserted-sections ()
  "The watch list holds the root, the insertions and the collapsed chains."
  (tired-test--with-fixture
    (let ((tired-auto-revert t))
      (tired root)
      (should (equal (tired--watch-paths)
                     (list (directory-file-name root))))
      (tired-test--goto "sub")
      (tired-insert-subdir)
      ;; `deep` collapses into its one file, so a new sibling there
      ;; breaks the chain and needs its own watch.
      (should (equal (sort (tired--watch-paths) #'string<)
                     (sort (list (directory-file-name root)
                                 (expand-file-name "sub" root)
                                 (expand-file-name "sub/deep" root)
                                 (expand-file-name "sub/deep/leaf.txt" root))
                           #'string<))))))

(ert-deftest tired-read-set-feeds-stamps-watches-and-tables ()
  "Stamps, watches and entry reads share one listing read set.
The root key holds the path-key spelling, so a consumer never sees a
trailing slash beside a plain key."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (let ((paths (tired--watch-paths))
          (tables (tired--read-tables))
          (sub (expand-file-name "sub" root))
          (notes (expand-file-name "notes.org" root)))
      (should (equal paths (mapcar #'car (tired--shown-stamps))))
      (should (member (tired--path-key root) paths))
      (should-not (member root paths))
      (should (member sub paths))
      (should (member notes paths))
      (should (tired--listing-affected-p (list notes)))
      (should (equal (sort (hash-table-keys tables) #'string<)
                     (sort (list (tired--path-key root) sub)
                           #'string<))))))

(ert-deftest tired-sync-watches-adds-and-removes ()
  "Inserted sections gain a watch and removed sections lose it."
  (tired-test--with-fixture
    (let ((tired-auto-revert t) (added nil) (removed nil) (counter 0))
      (cl-letf (((symbol-function 'file-notify-add-watch)
                 (lambda (directory _aspects _callback)
                   (push directory added)
                   (list 'fake (incf counter))))
                ((symbol-function 'file-notify-rm-watch)
                 (lambda (descriptor) (push descriptor removed))))
        (tired root)
        (tired-test--goto "sub")
        (tired-insert-subdir)
        (should (member (expand-file-name "sub" root) added))
        ;; `sub/deep/leaf.txt` collapses, so the skipped directory and
        ;; the leaf file join the watch list.
        (should (member (expand-file-name "sub/deep" root) added))
        (should (member (expand-file-name "sub/deep/leaf.txt" root) added))
        (tired-refresh)
        (should (= 4 (length added)))
        (tired-remove-subdir)
        (should (= 3 (length removed)))))))

(ert-deftest tired-kill-buffer-removes-watches ()
  "Killing a Tired buffer removes its file notification watches."
  (tired-test--with-fixture
    (let ((tired-auto-revert t) (removed nil) (counter 0))
      (cl-letf (((symbol-function 'file-notify-add-watch)
                 (lambda (&rest _) (list 'fake (incf counter))))
                ((symbol-function 'file-notify-rm-watch)
                 (lambda (descriptor) (push descriptor removed))))
        (let ((buffer (tired root)))
          (should (= 1 (hash-table-count tired--watches)))
          (kill-buffer buffer)
          (should (= 1 (length removed))))))))

(ert-deftest tired-sync-watches-skips-a-remote-directory ()
  "A remote directory gains no watch while the option stays nil."
  (tired-test--with-fixture
    (let ((tired-auto-revert t)
          (tired-auto-revert-remote nil)
          (added nil))
      (tired-test--with-remote root added
        (tired root)
        (should-not added)
        (should-not tired--watches)))))

(ert-deftest tired-sync-watches-follows-the-remote-option ()
  "A user who opts in still gets a watch on a remote directory."
  (tired-test--with-fixture
    (let ((tired-auto-revert t)
          (tired-auto-revert-remote t)
          (added nil))
      (tired-test--with-remote root added
        (tired root)
        (should (member (directory-file-name root) added))))))

(ert-deftest tired-toggle-auto-revert-reports-the-remote-state ()
  "The toggle names the state that the buffer really reaches."
  (tired-test--with-fixture
    (let ((tired-auto-revert t)
          (tired-auto-revert-remote nil)
          (added nil))
      (tired-test--with-remote root added
        (tired root)
        ;; A remote directory starts without watches even though the
        ;; global option holds.
        (should-not (tired--auto-revert-enabled-p))
        (tired-toggle-auto-revert)
        (should-not tired-auto-revert)
        ;; The local flag and the remote option decide together.
        (let ((tired-auto-revert-remote t))
          (tired-toggle-auto-revert)
          (should (tired--auto-revert-enabled-p)))))))

(ert-deftest tired-remote-listing-stays-offline ()
  "A mocked remote directory costs no watch, no collapse and no size walk.
The test stubs `file-remote-p', so no TRAMP handler runs and nothing
reaches the network."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/inner" root) t)
    (with-temp-file (expand-file-name "chain/inner/only.txt") (insert "x"))
    (let ((tired-auto-revert t)
          (tired-auto-revert-remote nil)
          (tired-directory-size t)
          (added nil)
          (reads 0)
          (original (symbol-function 'directory-files-and-attributes)))
      (tired-test--with-remote root added
        (cl-letf (((symbol-function 'directory-files-and-attributes)
                   (lambda (&rest args)
                     (setq reads (1+ reads))
                     (apply original args))))
          (tired root)
          (should-not added)
          (let ((entry (tired--entry-for-path (expand-file-name "chain" root))))
            (should-not (tired--collapsed-display-entry root entry)))
          (should (equal "" (tired--size-cell (tired-test--entry "chain"))))
          (setq reads 0)
          (tired-test--flush-sizes)
          (should (equal "" (tired--size-cell (tired-test--entry "chain"))))
          (should (= 0 reads)))))))

(ert-deftest tired-file-change-coalesces-into-one-timer ()
  "A second event keeps the pending timer instead of adding another."
  (tired-test--with-fixture
    (let ((tired-auto-revert t))
      (tired root)
      (tired--file-changed nil)
      (let ((timer tired--revert-timer))
        (should (timerp timer))
        (tired--file-changed nil)
        (should (eq timer tired--revert-timer))
        (cancel-timer timer)
        (setq tired--revert-timer nil)))))

(ert-deftest tired-auto-revert-refreshes-once-and-retries-in-a-minibuffer ()
  "The timer callback refreshes, and a prompt defers that refresh.
The deferred event keeps one retry timer and refreshes once the
prompt closes, so an event that matures in a minibuffer never drops."
  (tired-test--with-fixture
    (let ((tired-auto-revert t) (calls 0))
      (tired root)
      (let ((buffer (current-buffer))
            (timer (run-at-time 100 nil #'ignore))
            (scheduled nil))
        (unwind-protect
            (cl-letf (((symbol-function 'tired-refresh)
                       (lambda () (incf calls)))
                      ((symbol-function 'run-at-time)
                       (lambda (delay _repeat function &rest arguments)
                         (push (list delay function arguments) scheduled)
                         timer)))
              (tired--auto-revert-now buffer)
              (should (= 1 calls))
              (setq calls 0)
              (cl-letf (((symbol-function 'active-minibuffer-window)
                         (lambda () t)))
                (tired--auto-revert-now buffer)
                (should (= 0 calls)))
              ;; The prompt defers the refresh and keeps one timer.
              (should (equal scheduled
                             (list (list tired--revert-retry-delay
                                         #'tired--auto-revert-now
                                         (list buffer)))))
              (should (eq timer tired--revert-timer))
              ;; The prompt closes, so the retry refreshes once.
              (apply (nth 1 (car scheduled)) (nth 2 (car scheduled)))
              (should (= 1 calls))
              (should-not tired--revert-timer)
              (should (= 1 (length scheduled))))
          (when (timerp timer)
            (cancel-timer timer)))))))

(ert-deftest tired-watch-callback-runs-the-event-filter ()
  "The registered callback drops a lockfile event and keeps a real one."
  (tired-test--with-fixture
    (let ((tired-auto-revert t) (callbacks nil) (scheduled 0))
      (tired root)
      (tired--stop-watching)
      (cl-letf (((symbol-function 'file-notify-add-watch)
                 (lambda (_directory _aspects function)
                   (push function callbacks)
                   'fake-descriptor))
                ((symbol-function 'tired--schedule-revert)
                 (lambda () (incf scheduled))))
        (tired--sync-watches)
        (should callbacks)
        (funcall (car callbacks) '(change created "/tmp/.#alpha.txt"))
        (should (= 0 scheduled))
        (funcall (car callbacks) '(change created "/tmp/alpha.txt"))
        (should (= 1 scheduled))
        (funcall (car callbacks) '(change changed "/tmp/beta.txt"))
        (should (= 2 scheduled))))))

(ert-deftest tired-file-change-ignores-lockfiles ()
  "Emacs lock file events do not schedule a refresh."
  (tired-test--with-fixture
    (let ((tired-auto-revert t))
      (tired root)
      (tired--file-changed '(descriptor created "/tmp/.#alpha.txt"))
      (should-not tired--revert-timer))))

(ert-deftest tired-redraw-resolves-the-root-and-a-link-row ()
  "A redraw asks `file-truename' for the root and a link row alone.
A plain directory holds one name in the tree, and a chain follows a
real directory alone, so neither costs a round trip per level: the
root, the three levels of the chain and the one symbolic link of the
fixture would cost five calls if every level resolved."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (tired-test--write "chain/a/b/file.txt" "abc")
    (let ((resolved 0)
          (original (symbol-function 'file-truename)))
      (cl-letf (((symbol-function 'file-truename)
                 (lambda (&rest args)
                   ;; Emacs calls the function again for its own work,
                   ;; and the count covers the calls of Tired alone.
                   (when (= 1 (length args))
                     (setq resolved (1+ resolved)))
                   (apply original args))))
        (tired root))
      (should (= 2 resolved)))))

(ert-deftest tired-collapse-stops-at-the-chain-limit ()
  "A chain walks `tired--chain-limit' levels and no more."
  (tired-test--with-fixture
    (let ((tired--chain-limit 2))
      (make-directory (expand-file-name "chain/a/b" root) t)
      (tired-test--write "chain/a/b/file.txt" "abc")
      (tired root)
      (should (member "chain/a" (tired-test--names)))
      (should-not (member "chain/a/b" (tired-test--names))))))

(ert-deftest tired-collapse-single-entry-chain ()
  "A chain of single-entry directories becomes one file row."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/file.txt")
      (insert "abc"))
    (tired root)
    (should (equal (car (tired-test--names)) "chain/a/b/file.txt"))
    (should-not (member "chain" (tired-test--names)))
    (let* ((row (seq-find
                 (lambda (row)
                   (equal (tired-entry-name (car row))
                          "chain/a/b/file.txt"))
                 (tired--display-rows t)))
           (entry (car row)))
      (should (= 3 (tired-entry-size entry)))
      (should-not (tired-entry-dirp entry))
      (should (equal (tired-entry-path entry)
                     (expand-file-name "chain/a/b/file.txt" root))))
    (tired-test--goto "chain/a/b/file.txt")
    (tired-find-file)
    (should (equal (buffer-file-name)
                   (expand-file-name "chain/a/b/file.txt" root)))
    (kill-buffer (current-buffer))))

(ert-deftest tired-collapse-requires-exactly-one-entry ()
  "A branch or an empty directory stops the chain at its own row."
  (tired-test--with-fixture
    (make-directory (expand-file-name "branch/x" root) t)
    (with-temp-file (expand-file-name "branch/x/one.txt") (insert "1"))
    (with-temp-file (expand-file-name "branch/x/two.txt") (insert "2"))
    (make-directory (expand-file-name "empty" root))
    (tired root)
    (should (member "branch/x" (tired-test--names)))
    (should (member "empty" (tired-test--names)))
    (should-not (member "branch" (tired-test--names)))
    (should-not (member "branch/x/one.txt" (tired-test--names)))))

(ert-deftest tired-collapse-into-a-directory-leaf ()
  "A chain that ends at a branch collapses into that directory row."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (tired-test--write "chain/a/b/one.txt" "1")
    (tired-test--write "chain/a/b/two.txt" "2")
    (tired root)
    (should (equal (car (tired-test--names)) "chain/a/b"))
    (let ((entry (car (seq-find
                       (lambda (row)
                         (equal (tired-entry-name (car row)) "chain/a/b"))
                       (tired--display-rows t)))))
      (should (tired-entry-collapsed entry))
      (should (tired-entry-dirp entry))
      (should (equal (substring-no-properties (tired--name-cell entry))
                     "chain/a/b/")))
    (tired-test--goto "chain/a/b")
    (tired-insert-subdir)
    (should (member "one.txt" (tired-test--names)))
    (should (member "two.txt" (tired-test--names)))))

(ert-deftest tired-collapse-into-an-empty-directory ()
  "A chain that ends at an empty directory collapses to that row."
  (tired-test--with-fixture
    (make-directory (expand-file-name "solo/inner" root) t)
    (tired root)
    (should (member "solo/inner" (tired-test--names)))
    (should-not (member "solo" (tired-test--names)))
    (tired-test--goto "solo/inner")
    (tired-insert-subdir)
    (should (equal (tired-test--names)
                   '("solo/inner" "sub" ".hidden" "link" "alpha.txt"
                     "beta.txt")))))

(ert-deftest tired-collapse-stops-at-a-hidden-link ()
  "A hidden name in the middle of a chain cancels the collapse."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/.secret/b" root) t)
    (tired-test--write "chain/.secret/b/one.txt" "1")
    (tired-test--write "chain/.secret/b/two.txt" "2")
    (let ((tired-hidden-regexps '("^\\.secret\\'")))
      (tired root)
      (should (member "chain" (tired-test--names)))
      (should-not (member "chain/.secret/b" (tired-test--names)))
      ;; The chain result follows the toggle, not the first walk.
      (tired-toggle-hidden)
      (should (member "chain/.secret/b" (tired-test--names))))))

(ert-deftest tired-refresh-notices-a-changed-chain-leaf ()
  "A changed leaf file updates the size on its collapsed row."
  (tired-test--with-fixture
    (make-directory (expand-file-name "deep/a/b" root) t)
    (tired-test--write "deep/a/b/only.txt" "x")
    (tired root)
    (let ((leaf (expand-file-name "deep/a/b/only.txt" root)))
      (should (= 1 (tired-entry-size (tired--entry-for-path leaf))))
      (tired-test--write "deep/a/b/only.txt" "longer")
      (tired-refresh)
      (should (= 6 (tired-entry-size (tired--entry-for-path leaf)))))))

(ert-deftest tired-collapse-hides-a-hidden-first-component ()
  "A hidden starting directory does not slip in as a chain component."
  (tired-test--with-fixture
    (make-directory (expand-file-name ".git" root))
    (tired-test--write ".git/config" "x")
    (let ((tired-hidden-regexps '("\\`\\.git\\'")))
      (tired root)
      (should-not (member ".git/config" (tired-test--names)))
      (should-not (member ".git" (tired-test--names))))))

(ert-deftest tired-collapse-keeps-a-chain-with-a-slash-rule ()
  "A hidden rule with a slash does not match a whole collapsed chain."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a" root) t)
    (tired-test--write "chain/a/file.txt" "x")
    (let ((tired-hidden-regexps '("chain/")))
      (tired root)
      (should (member "chain/a/file.txt" (tired-test--names))))))

(ert-deftest tired-collapse-hidden-final-file ()
  "A collapsed chain whose file is hidden follows the dotfile toggle."  (tired-test--with-fixture
    (make-directory (expand-file-name "secret/a" root) t)
    (with-temp-file (expand-file-name "secret/a/.hiddenfile") (insert "h"))
    (tired root)
    (should (member "secret/a/.hiddenfile" (tired-test--names)))
    (tired-toggle-dotfiles)
    (should-not (member "secret/a/.hiddenfile" (tired-test--names)))))

(ert-deftest tired-collapse-skips-a-remote-directory ()
  "A remote directory keeps its own row instead of a collapsed one.
The chain walk reads one directory per level, and a remote read
costs a network round trip, so the row stays plain.  The row carries
the network state that its directory read, so the listing is read
again under the stub."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/inner" root) t)
    (tired-test--write "chain/inner/only.txt" "x")
    (tired root)
    (should (tired--collapsed-display-entry
             root (tired--entry-for-path (expand-file-name "chain" root))))
    (let ((added nil)
          (tired-refresh-keeps-an-unchanged-listing nil))
      (tired-test--with-remote root added
        (tired root)
        (should-not (tired--collapsed-display-entry
                     root
                     (tired--entry-for-path
                      (expand-file-name "chain" root))))))))

(ert-deftest tired-collapse-paints-the-path-and-the-file-apart ()
  "A collapsed row paints its directory part and its file part apart."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a" root) t)
    (with-temp-file (expand-file-name "chain/a/file.elc") (insert "abc"))
    (tired root)
    (let* ((row (seq-find
                 (lambda (row)
                   (equal (tired-entry-name (car row))
                          "chain/a/file.elc"))
                 (tired--display-rows t)))
           (cell (tired--name-cell (car row)))
           (file-start (length "chain/a/")))
      (should (equal (substring-no-properties cell) "chain/a/file.elc"))
      (should (eq 'dired-directory (get-text-property 0 'face cell)))
      (should (eq 'dired-directory (get-text-property (1- file-start) 'face cell)))
      (should (eq 'dired-ignored (get-text-property file-start 'face cell)))
      (should (eq 'dired-ignored
                  (get-text-property file-start 'font-lock-face cell))))))

(ert-deftest tired-toggle-collapse-shows-real-rows ()
  "C switches between the collapsed row and the directory row."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/file.txt") (insert "abc"))
    (tired root)
    (should (member "chain/a/b/file.txt" (tired-test--names)))
    (tired-toggle-collapse)
    (should (member "chain" (tired-test--names)))
    (should-not (member "chain/a/b/file.txt" (tired-test--names)))
    (should (string-match-p "no collapse" (tired--mode-line)))
    (tired-toggle-collapse)
    (should (member "chain/a/b/file.txt" (tired-test--names)))))

(ert-deftest tired-collapse-cache-clears-on-refresh ()
  "Refresh notices when a former chain gains a second entry."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/file.txt") (insert "abc"))
    (tired root)
    (should (member "chain/a/b/file.txt" (tired-test--names)))
    (with-temp-file (expand-file-name "chain/a/b/other.txt") (insert "x"))
    (tired-refresh)
    (should (member "chain/a/b" (tired-test--names)))
    (should-not (member "chain" (tired-test--names)))
    (should-not (member "chain/a/b/file.txt" (tired-test--names)))))

(ert-deftest tired-find-file-other-window-visits-the-entry ()
  "`tired-find-file-other-window' visits the entry at point."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-find-file-other-window)
    (should (equal buffer-file-name
                   (expand-file-name "alpha.txt" root)))))

(ert-deftest tired-find-file-other-window-splits-for-a-directory ()
  "A directory row splits the window the way Dired does."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (let (shown)
      (cl-letf (((symbol-function 'switch-to-buffer-other-window)
                 (lambda (buffer) (push buffer shown) buffer)))
        (tired-find-file-other-window))
      (should (equal shown
                     (list (tired-noselect (expand-file-name "sub" root))))))))

(ert-deftest tired-toggle-subdir-rejects-a-file-without-subtree ()
  "TAB on a plain file reports that no subtree exists."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should-error (tired-toggle-subdir) :type 'user-error)))

(ert-deftest tired-goto-last-entry-lands-on-the-last-row ()
  "The last command lands on the last row, not on the empty line below."
  (tired-test--with-fixture
    (tired root)
    (goto-char (point-min))
    (tired-goto-last-entry)
    (should (tired-entry-p (tired--row-at-point)))
    (should (equal (tired-entry-name (tired--row-at-point))
                   (car (last (tired-test--names)))))))

(ert-deftest tired-goto-last-entry-keeps-a-numeric-prefix ()
  "A count above one moves to that line, as the evil motion does."
  (tired-test--with-fixture
    (tired root)
    (tired-goto-last-entry 2)
    (should (= 2 (line-number-at-pos)))
    (should (tired-entry-p (tired--row-at-point)))))

(ert-deftest tired-goto-last-entry-remaps-end-of-buffer ()
  "M-> reaches the last row too."
  (tired-test--with-fixture
    (tired root)
    (should (eq (key-binding (key-parse "M->"))
                #'tired-goto-last-entry))))

(ert-deftest tired-next-line-lands-on-the-name ()
  "The line motion stops on the name, past the depth indent."
  (tired-test--with-fixture
    (tired root)
    (tired-insert-subdir)
    (tired-test--goto "sub")
    (tired-next-line)
    (should (equal (tired-entry-name (tired--row-at-point))
                   "deep/leaf.txt"))
    (should (= 2 (current-column)))
    (should (looking-at-p "deep/leaf\\.txt"))))

(ert-deftest tired-next-line-drops-the-column-of-the-old-row ()
  "A motion from the size column lands on the name of the next row."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (end-of-line)
    (tired-next-line)
    (should (equal (tired-entry-name (tired--row-at-point)) "beta.txt"))
    (should (= 0 (current-column)))))

(ert-deftest tired-previous-line-lands-on-the-name ()
  "The line motion up stops on the name of the row above."
  (tired-test--with-fixture
    (tired root)
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (end-of-line)
    (tired-previous-line)
    (should (equal (tired-entry-name (tired--row-at-point)) "loop"))
    (should (= 2 (current-column)))))

(ert-deftest tired-next-line-takes-a-count ()
  "A count moves that many lines and keeps the name position."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-next-line 2)
    (should (equal (tired-entry-name (tired--row-at-point)) "link"))
    (should (= 0 (current-column)))))

(ert-deftest tired-line-motions-keep-the-name-offset-in-a-name-edit ()
  "A name edit keeps point at its column inside the name."
  (tired-test--with-fixture
    (tired root)
    (tired-edit-names)
    (tired-test--goto "alpha.txt")
    (tired--goto-name-offset 3)
    (should (= 3 (tired--name-offset)))
    (tired-next-line)
    (should (equal (tired-entry-name (tired--row-at-point)) "beta.txt"))
    (should (= 3 (tired--name-offset)))
    (should (= 3 (current-column)))
    (tired-previous-line)
    (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt"))
    (should (= 3 (tired--name-offset)))))

(ert-deftest tired-line-motions-stop-at-the-start-of-a-rowless-line ()
  "A line without a row keeps point at its start.
The blank separator of a group holds no name, so the motion stops at
the line start instead of skipping the spaces that the printer pads
its empty cells with."
  (tired-test--with-fixture
    (let ((tired-extra-row-functions
           (list (lambda (_root) (list (cons nil 0))))))
      (tired root)
      (tired-goto-last-entry)
      (tired-next-line)
      (should-not (tired--row-at-point))
      (should (= (point) (line-beginning-position)))
      (tired-previous-line)
      (should (tired-entry-p (tired--row-at-point)))
      (should (= 0 (current-column)))
      (tired-next-line)
      (should (= (point) (line-beginning-position))))))

(ert-deftest tired-name-edit-from-the-padding-of-a-blank-line-lands-on-the-name ()
  "A point inside the padding of a rowless line holds no name offset.
The motion starts the name of the row that it reaches."
  (tired-test--with-fixture
    (let ((tired-extra-row-functions
           (list (lambda (_root) (list (cons nil 0))))))
      (tired root)
      (tired-edit-names)
      (tired-goto-last-entry)
      (tired-next-line)
      (should-not (tired--row-at-point))
      (goto-char (+ (line-beginning-position) 10))
      (tired-previous-line)
      (should (tired-entry-p (tired--row-at-point)))
      (should (= 0 (current-column)))
      (should (= (point) (tired--beginning-of-name))))))

(ert-deftest tired-extra-row-prints-the-children-of-an-outside-directory ()
  "An extra row may name a directory outside the root.
The walk keys a directory by its place below the root, and that rule
cannot name a path outside it: the answer holds an out-of-range
substring when the root was opened through a symbolic link."
  (tired-test--with-fixture
    (let* ((outside (file-name-as-directory
                     (make-temp-file "tired-outside-" t)))
           (link (expand-file-name "rootlink" root))
           (tired-extra-row-functions
            (list (lambda (_root)
                    (list (cons (tired--entry-create
                                 :name "outside"
                                 :path outside
                                 :type 'directory
                                 :dirp t
                                 :mode "drwxr-xr-x")
                                0))))))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "deep.txt" outside)
              (insert "x"))
            (make-symbolic-link root link)
            (tired link)
            (tired-test--goto "outside")
            (tired-toggle-subdir)
            (should (tired--inserted-anywhere-p outside))
            (let ((last (car (last (tired--visible-rows)))))
              (should (equal (tired-entry-name (car last)) "deep.txt"))
              (should (= 1 (cdr last)))))
        (ignore-errors (delete-directory outside t))))))

(ert-deftest tired-section-rows-fall-back-on-a-forward-parent ()
  "A parent line that arrives later uses the level rule instead."
  (tired-test--with-fixture
    (tired-test--write "notes.txt" "A\nB\nC\n")
    (let* ((sections (list (list :label "A" :line 1 :level 0 :kind 'heading)
                           (list :label "B" :line 5 :level 1 :parent 10
                                 :kind 'heading)
                           (list :label "C" :line 10 :level 0 :kind 'heading)))
           (tired-file-handlers
            (list (cons "\\.txt\\'" (lambda (_path) sections)))))
      (tired root)
      (tired-test--goto "notes.txt")
      (tired-toggle-subdir)
      (tired-test--goto-section "A")
      (tired-toggle-subdir)
      (should (assoc "A" (tired-test--sections)))
      (should-not (assoc "B" (tired-test--sections)))
      (should (assoc "C" (tired-test--sections))))))

(ert-deftest tired-row-branches-keep-print-order ()
  "The branch table lists the highest printed copy first."
  (tired-test--with-fixture
    (let* ((outside (directory-file-name
                     (file-name-as-directory
                      (make-temp-file "tired-outside-" t))))
           (tired-extra-row-functions
            (list (lambda (_root)
                    (mapcar (lambda (name)
                              (cons (tired--entry-create
                                     :name name
                                     :path outside
                                     :type 'symlink
                                     :link outside
                                     :mode "lrwxrwxrwx")
                                    0))
                            '("default" "tired")))))
           (entry (tired--entry-create
                   :name "default" :path outside
                   :type 'symlink :link outside :mode "lrwxrwxrwx")))
      (unwind-protect
          (progn
            (tired root)
            (let* ((table (tired--row-branches-by-path))
                   (branches (gethash (tired--row-key entry) table)))
              (should (equal (mapcar #'car branches) '("default" "tired")))
              (should (equal "default"
                             (car (tired--branch-for-entry
                                   entry table nil))))))
        (ignore-errors (delete-directory outside t))))))

(ert-deftest tired-extra-rows-expand-on-their-own ()
  "Two extra rows may name one directory.
Each of them expands its own children, so a key below one of them
leaves the twin collapsed, and a key on a directory inside one of
them reaches that copy alone.  The rows stand outside the tree and
the listing prints one path twice, so point and the mark restore by
rank: a path alone cannot name the row that a redraw started from."
  (tired-test--with-fixture
    (let* ((outside (directory-file-name
                     (file-name-as-directory
                      (make-temp-file "tired-outside-" t))))
           (names (lambda ()
                    (seq-filter
                     (lambda (name) (not (equal name "bin")))
                     (mapcar #'tired-entry-name (tired--visible-entries)))))
           (tired-extra-row-functions
            (list (lambda (_root)
                    (mapcar (lambda (name)
                              (cons (tired--entry-create
                                     :name name
                                     :path outside
                                     :type 'symlink
                                     :link outside
                                     :mode "lrwxrwxrwx")
                                    0))
                            '("default" "tired"))))))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "bin" outside)
              (insert "x"))
            ;; Two entries per directory keep a plain row, so a child
            ;; of a copy stays visible.
            (make-directory (expand-file-name "share/emacs/native-lisp"
                                              outside)
                            t)
            (make-directory (expand-file-name "share/emacs/site-lisp"
                                              outside)
                            t)
            (dolist (name '("native-lisp/one.txt" "native-lisp/two.txt"
                            "site-lisp/one.txt" "site-lisp/two.txt"))
              (with-temp-file (expand-file-name (concat "share/emacs/" name)
                                                outside)
                (insert "x")))
            (tired root)
            (tired-test--goto "tired")
            (tired-toggle-subdir)
            (should (tired--inserted-p outside (cons "tired" outside)))
            (should-not (tired--inserted-p outside (cons "default" outside)))
            (should (equal (tired-entry-name (tired--row-at-point))
                           "tired"))
            (should (equal (last (funcall names) 3)
                           '("default" "tired" "share/emacs")))
            ;; The twin row expands its own copy of the children, and
            ;; keeps its own expansion state.
            (tired-test--goto "default")
            (tired-toggle-subdir)
            (should (tired--inserted-p outside (cons "default" outside)))
            (should (equal (tired-entry-name (tired--row-at-point))
                           "default"))
            (should (equal (last (funcall names) 4)
                           '("default" "share/emacs"
                             "tired" "share/emacs")))
            ;; A key inside the second copy expands that copy alone,
            ;; and the redraw keeps point and the mark on the second
            ;; row of the pair.
            (tired-test--goto "share/emacs" 2)
            (should (= 2 (tired-test--row-occurrence (point))))
            (set-mark (point))
            (tired-toggle-subdir)
            (should (equal (last (funcall names) 6)
                           '("default" "share/emacs"
                             "tired" "share/emacs"
                             "native-lisp" "site-lisp")))
            (should (= 2 (tired-test--row-occurrence (point))))
            (should (= 2 (tired-test--row-occurrence (mark t))))
            ;; The copy above expands on its own, and the copy below
            ;; keeps the children that it already showed.
            (tired-test--goto "share/emacs" 1)
            (tired-toggle-subdir)
            (should (equal (last (funcall names) 8)
                           '("default" "share/emacs" "native-lisp" "site-lisp"
                             "tired" "share/emacs"
                             "native-lisp" "site-lisp")))
            ;; A directory deeper in a branch expands that copy alone.
            (tired-test--goto "native-lisp" 2)
            (tired-toggle-subdir)
            (should (= 1 (seq-count (lambda (name) (equal name "one.txt"))
                                    (funcall names))))
            (tired-toggle-subdir)
            (should (= 0 (seq-count (lambda (name) (equal name "one.txt"))
                                    (funcall names))))
            ;; Each row lets go of the directory alone.
            (tired-test--goto "tired")
            (tired-toggle-subdir)
            (should (tired--inserted-p outside (cons "default" outside)))
            (should-not (tired--inserted-p outside (cons "tired" outside)))
            (should (equal (last (funcall names) 3)
                           '("native-lisp" "site-lisp" "tired")))
            (tired-test--goto "default")
            (tired-toggle-subdir)
            (should-not (tired--inserted-anywhere-p outside))
            (should (equal (last (funcall names) 2)
                           '("default" "tired"))))
        (ignore-errors (delete-directory outside t))))))

(ert-deftest tired-forget-open-state-clears-twin-branches-and-folds ()
  "Forgetting a path clears open state of every branch and section.
Inserted directories, expanded files and folded sections keep one
key shape, and no caller needs that shape to forget a path."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* One\n** Child\n")
    (tired root)
    (let* ((sub (expand-file-name "sub" root))
           (notes (expand-file-name "notes.org" root))
           (branch-a (cons "a" notes))
           (branch-b (cons "b" notes))
           (section (car (tired-file-sections notes t))))
      (tired--set-inserted sub t branch-a)
      (tired--set-inserted sub t branch-b)
      (tired--set-expanded notes t branch-a)
      (tired--set-expanded notes t branch-b)
      (tired--set-folded section t branch-a)
      (tired--set-folded section t branch-b)
      (should (tired--inserted-p sub branch-a))
      (should (tired--inserted-p sub branch-b))
      (should (tired--expanded-p notes branch-a))
      (should (tired--expanded-p notes branch-b))
      (should (tired--section-folded-p section branch-a))
      (should (tired--section-folded-p section branch-b))
      (tired--forget-open-state sub)
      (should-not (tired--inserted-anywhere-p sub))
      (should (tired--expanded-p notes branch-a))
      (should (tired--expanded-p notes branch-b))
      (tired--forget-open-state notes)
      (should-not (tired--expanded-anywhere-p notes))
      (should-not (tired--section-folded-p section branch-a))
      (should-not (tired--section-folded-p section branch-b))
      (should (zerop (hash-table-count tired--folded))))))

(ert-deftest tired-extra-rows-expand-a-file-apart ()
  "Two extra rows may name one file, and its sections follow the row.
A file opens below the printed copy that a command reached, and a
fold belongs to that copy as well, so folding a section in one copy
leaves the section of the twin open."
  (tired-test--with-fixture
    (let* ((outside (directory-file-name
                     (file-name-as-directory
                      (make-temp-file "tired-outside-" t))))
           (tired-extra-row-functions
            (list (lambda (_root)
                    (mapcar (lambda (name)
                              (cons (tired--entry-create
                                     :name name
                                     :path outside
                                     :type 'symlink
                                     :link outside
                                     :mode "lrwxrwxrwx")
                                    0))
                            '("default" "tired"))))))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "notes.org" outside)
              (insert "* One\n** Child\n* Two\n"))
            (tired root)
            (tired-test--goto "tired")
            (tired-toggle-subdir)
            (tired-test--goto "default")
            (tired-toggle-subdir)
            (should (equal (last (mapcar #'tired-entry-name
                                         (tired--visible-entries))
                                 4)
                           '("default" "notes.org" "tired" "notes.org")))
            ;; A file opens below the first copy alone.
            (tired-test--goto "notes.org" 1)
            (tired-expand-file)
            (should (= 3 (length (tired-test--sections))))
            (should (tired--expanded-p (expand-file-name "notes.org" outside)
                                       (cons "default" outside)))
            (should-not (tired--expanded-p
                         (expand-file-name "notes.org" outside)
                         (cons "tired" outside)))
            ;; The second copy opens on its own.
            (tired-test--goto "notes.org" 2)
            (tired-expand-file)
            (should (= 6 (length (tired-test--sections))))
            ;; A fold in the second copy hides the child there alone.
            (goto-char (point-min))
            (let ((seen 0) (found nil))
              (while (and (not found) (not (eobp)))
                (let ((row (tired--row-at-point)))
                  (when (and (tired-section-p row)
                             (equal (tired-section-label row) "One")
                             (= 2 (setq seen (1+ seen))))
                    (setq found t))
                  (unless found (forward-line 1))))
              (should found))
            (tired-toggle-subdir)
            (should (= 1 (seq-count (lambda (row) (equal (car row) "Child"))
                                    (tired-test--sections))))
            (should (= 5 (length (tired-test--sections)))))
        (ignore-errors (delete-directory outside t))))))

(ert-deftest tired-a-row-command-uses-the-branch-of-each-row ()
  "A command on several rows gives each row its own branch.
A selection can hold a tree row while point stands in an extra
branch.  The tree row then expands in the tree, because the state
must land in a branch that prints a row: a key that no row shows
would hide the children and a later key could never reach them
again."
  (tired-test--with-fixture
    (let* ((outside (directory-file-name
                     (file-name-as-directory
                      (make-temp-file "tired-outside-" t))))
           (tired-extra-row-functions
            (list (lambda (_root)
                    (mapcar (lambda (name)
                              (cons (tired--entry-create
                                     :name name
                                     :path outside
                                     :type 'symlink
                                     :link outside
                                     :mode "lrwxrwxrwx")
                                    0))
                            '("default" "tired"))))))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "bin" outside) (insert "x"))
            (tired root)
            (tired-test--goto "tired")
            (tired-toggle-subdir)
            (tired-test--goto "default")
            (tired-toggle-subdir)
            ;; Select a tree row, then run the command from a branch.
            (tired-test--goto "sub")
            (tired-select-toggle)
            (tired-test--goto "tired")
            (tired-toggle-subdir)
            (should (tired--inserted-p (expand-file-name "sub" root)))
            (should (member "deep/leaf.txt" (mapcar #'tired-entry-name
                                                    (tired--visible-entries))))
            ;; The key on the tree row still works, both ways.
            (tired-select-none)
            (tired-test--goto "sub")
            (tired-toggle-subdir)
            (should-not (tired--inserted-p (expand-file-name "sub" root)))
            (tired-toggle-subdir)
            (should (tired--inserted-p (expand-file-name "sub" root))))
        (ignore-errors (delete-directory outside t))))))

(ert-deftest tired-next-line-keeps-the-name-offset-of-a-deep-row ()
  "The offset counts from the name, not from the line start."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-edit-names)
    (tired-test--goto "sub")
    (tired--goto-name-offset 1)
    (should (= 1 (current-column)))
    (tired-next-line)
    (should (equal (tired-entry-name (tired--row-at-point))
                   "deep/leaf.txt"))
    (should (= 1 (tired--name-offset)))
    (should (= 3 (current-column)))))

(ert-deftest tired-line-motions-keep-their-keys ()
  "The listing binds the two motions, as `dired' does."
  (tired-test--with-fixture
    (tired root)
    (should (eq (key-binding (key-parse "n")) #'tired-next-line))
    (should (eq (key-binding (key-parse "p")) #'tired-previous-line))))

(ert-deftest tired-file-sections-keep-no-key ()
  "TAB toggles the sections, so expand and collapse keep no key."
  (tired-test--with-fixture
    (tired root)
    (should-not (eq (key-binding (key-parse "e")) #'tired-expand-file))
    (should-not (eq (key-binding (key-parse "E")) #'tired-collapse-file))
    (should (eq (key-binding (key-parse "TAB")) #'tired-toggle-subdir))))

(ert-deftest tired-path-handlers-read-no-file-copy ()
  "A handler of `tired-section-path-handlers' gets an empty buffer.
Every other handler still reads the file into the buffer that it
parses."
  (tired-test--with-fixture
    (tired-test--write "a.txt" "hello\n")
    (let* ((seen nil)
           (path (expand-file-name "a.txt" root))
           (handler (lambda (_path)
                      (push (buffer-size) seen)
                      (list (list :label "row" :line 1 :level 0
                                  :kind 'column)))))
      (let ((tired-file-handlers (list (cons "\\.txt\\'" handler)))
            (tired-section-path-handlers (list handler)))
        (should (= 1 (length (tired-file-sections path t)))))
      (let ((tired-file-handlers (list (cons "\\.txt\\'" handler)))
            (tired-section-path-handlers nil))
        (should (= 1 (length (tired-file-sections path t)))))
      (should (equal '(6 0) seen)))))

(ert-deftest tired-section-cache-notices-a-new-size ()
  "A file that keeps its time but grows parses again."
  (tired-test--with-fixture
    (tired-test--write "a.txt" "one\n")
    (let* ((path (expand-file-name "a.txt" root))
           (handler (lambda (_path)
                      (list (list :label (number-to-string (buffer-size))
                                  :line 1 :level 0 :kind 'column))))
           (tired-file-handlers (list (cons "\\.txt\\'" handler)))
           (tired--sections (make-hash-table :test #'equal)))
      (should (equal "4" (tired-section-label
                          (car (tired-file-sections path)))))
      ;; Rewrite the file and put its old time back, the way a tool that
      ;; restores timestamps would.
      (let ((time (file-attribute-modification-time (file-attributes path))))
        (tired-test--write "a.txt" "two longer\n")
        (set-file-times path time)
        (should (equal "11" (tired-section-label
                             (car (tired-file-sections path)))))))))

(ert-deftest tired-section-cache-follows-a-symlink-target ()
  "A symlink cache key uses the target that the handler reads."
  (tired-test--with-fixture
    (tired-test--write "real.txt" "one\n")
    (let* ((link (expand-file-name "alias.txt" root))
           (handler (lambda (_path)
                      (list (list :label (number-to-string (buffer-size))
                                  :line 1 :level 0 :kind 'column)))))
      (make-symbolic-link "real.txt" link)
      (let ((tired-file-handlers (list (cons "\\.txt\\'" handler)))
            (tired--sections (make-hash-table :test #'equal)))
        (should (equal "4" (tired-section-label
                             (car (tired-file-sections link)))))
        (tired-test--write "real.txt" "two longer\n")
        (should (equal "11" (tired-section-label
                             (car (tired-file-sections link)))))))))

(ert-deftest tired-refresh-updates-an-expanded-symlink-target ()
  "A changed target refreshes an expanded symlink section row."
  (tired-test--with-fixture
    (let* ((path (expand-file-name "alias.txt" root))
           (handler (lambda (_path)
                      (list (list :label (number-to-string (buffer-size))
                                  :line 1 :level 0 :kind 'column)))))
      (make-symbolic-link "sub/inner.txt" path)
      (let ((tired-file-handlers (list (cons "\\.txt\\'" handler))))
        (tired root)
        (tired-test--goto "alias.txt")
        (tired-toggle-subdir)
        (let ((labels (lambda ()
                        (mapcar (lambda (row)
                                  (tired-section-label (car row)))
                                (seq-filter (lambda (row)
                                              (tired-section-p (car row)))
                                            (tired--display-rows t))))))
          (should (equal (funcall labels) '("5")))
          (tired-test--write "sub/inner.txt" "inner2")
          (tired-refresh)
          (should (equal (funcall labels) '("6"))))))))

(ert-deftest tired-hidden-rules-keep-match-data ()
  "A hidden or dotfile check leaves the caller's match data alone."
  (let ((tired-hidden-regexps '("\\.txt\\'"))
        (entry (tired--entry-create :name "chain/a.txt" :path "/x")))
    (string-match "chain/\\([a-z]+\\)" "chain/a.txt")
    (let ((before (match-data))
          hidden dotfile)
      (setq hidden (tired--hidden-p entry)
            dotfile (tired--name-dotfile-p (tired-entry-name entry)))
      (let ((after (match-data)))
        (should (equal after before))
        (should hidden)
        (should-not dotfile)))))

(ert-deftest tired-thing-at-point-reads-the-row-name ()
  "A filename thing reads the path of the row under point."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "alpha.txt" root)))
    (should (equal (thing-at-point 'existing-filename t)
                   (expand-file-name "alpha.txt" root)))))

(ert-deftest tired-thing-at-point-bounds-cover-the-name ()
  "The bounds stop before the size column and before the link arrow."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let ((bounds (bounds-of-thing-at-point 'filename)))
      (should (equal (buffer-substring (car bounds) (cdr bounds))
                     "alpha.txt")))
    (tired-test--goto "link")
    (let ((bounds (bounds-of-thing-at-point 'filename)))
      (should (equal (buffer-substring (car bounds) (cdr bounds))
                     "link")))
    ;; The target text after the arrow names the link target, and the
    ;; padding before the size column names nothing.
    (search-forward "alpha.txt")
    (should (equal (tired--filename-at-point)
                   (expand-file-name "alpha.txt" root)))
    (forward-char 1)
    (should-not (tired--filename-at-point))
    ;; Neither does the mode column at the end of the line.
    (goto-char (line-end-position))
    (should-not (tired--filename-at-point))))

(ert-deftest tired-thing-at-point-reads-a-link-target ()
  "The target text after the arrow names the file that the link points at.
The bounds cover the printed target alone, so an Embark target
highlights the target text."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "link")
    (search-forward "alpha.txt")
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "alpha.txt" root)))
    (let ((bounds (bounds-of-thing-at-point 'filename)))
      (should (equal (buffer-substring (car bounds) (cdr bounds))
                     "alpha.txt"))
      (should (eq (char-before (car bounds)) ?\s)))
    (let ((target (tired--embark-file-target)))
      (should (eq (car target) 'file))
      (should (equal (cadr target) (expand-file-name "alpha.txt" root)))
      (should (equal (buffer-substring-no-properties
                      (car (cddr target)) (cdr (cddr target)))
                     "alpha.txt")))))

(ert-deftest tired-embark-file-target-ends-in-a-dotted-pair ()
  "The Embark file target reads `(TYPE TARGET START . END)'.
The target ends in a cons of the two positions, because Embark
reads the target only when it ends in a dotted pair.  A proper
list of four elements hands `(END)' to `make-overlay'."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let* ((target (tired--embark-file-target))
           (bounds (cddr target)))
      (should (consp bounds))
      (should (integer-or-marker-p (car bounds)))
      (should (integer-or-marker-p (cdr bounds)))
      (should-not (proper-list-p target)))))

(ert-deftest tired-thing-at-point-reads-a-shortened-link-target ()
  "A shorthand sigil shortens the printed target alone.
The thing answers the recorded target, and its bounds cover the
printed text that holds the sigil."
  (tired-test--with-fixture
    (let ((tired-shorthand-rules '(("\\`alpha" . "@a/"))))
      (tired root)
      (tired-test--goto "link")
      (search-forward "@a/.txt")
      (should (equal (thing-at-point 'filename t)
                     (expand-file-name "alpha.txt" root)))
      (let ((bounds (bounds-of-thing-at-point 'filename)))
        (should (equal (buffer-substring (car bounds) (cdr bounds))
                       "@a/.txt"))))))

(ert-deftest tired-thing-at-point-expands-a-relative-link-target ()
  "A relative target expands from the directory that holds the link."
  (tired-test--with-fixture
    (make-symbolic-link "../alpha.txt" (expand-file-name "sub/up"))
    (tired (expand-file-name "sub" root))
    (tired-test--goto "up")
    (search-forward "../alpha.txt")
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "alpha.txt" root)))))

(ert-deftest tired-thing-at-point-reads-a-broken-link-target ()
  "A broken link still names the target that it records."
  (tired-test--with-fixture
    (make-symbolic-link "gone.txt" (expand-file-name "dangling"))
    (tired root)
    (tired-test--goto "dangling")
    (search-forward "gone.txt")
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "gone.txt" root)))))

(ert-deftest tired-thing-at-point-follows-the-depth-indent ()
  "A nested row gives its name from the start of the name column."
  (tired-test--with-fixture
    (tired root)
    (tired-insert-subdir)
    (tired-test--goto "sub")
    (tired-next-line)
    (should (equal (tired-entry-name (tired--row-at-point))
                   "deep/leaf.txt"))
    ;; The row starts at the depth indent, so point there names the
    ;; first chain component.
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "sub/deep" root)))
    (let ((bounds (bounds-of-thing-at-point 'filename)))
      (should (= 2 (- (car bounds) (line-beginning-position))))
      (should (equal (buffer-substring (car bounds) (cdr bounds))
                     "deep")))
    (search-forward "leaf.txt")
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "sub/deep/leaf.txt" root)))
    (let ((bounds (bounds-of-thing-at-point 'filename)))
      (should (> (- (car bounds) (line-beginning-position)) 2))
      (should (equal (buffer-substring (car bounds) (cdr bounds))
                     "leaf.txt")))))

(ert-deftest tired-thing-at-point-reads-the-file-of-a-section ()
  "A section row names the file that holds it."
  (tired-test--with-fixture
    (tired-test--write "code.el" "(defun code-foo (a) a)\n")
    (tired root)
    (tired-test--goto "code.el")
    (tired-toggle-subdir)
    (tired-test--goto-section "defun code-foo")
    (forward-char (current-indentation))
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "code.el" root)))
    (let ((bounds (bounds-of-thing-at-point 'filename)))
      (should (equal (buffer-substring (car bounds) (cdr bounds))
                     "defun code-foo")))))

(ert-deftest tired-thing-at-point-reads-a-chain-component ()
  "A collapsed row names the chain component under point."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/leaf.txt" root)
      (insert "leaf"))
    (tired root)
    ;; The offsets count from the start of the name text.
    (dolist (part '((0 "chain" "chain")
                    (6 "a" "chain/a")
                    (8 "b" "chain/a/b")
                    (10 "leaf.txt" "chain/a/b/leaf.txt")))
      (tired-test--goto "chain/a/b/leaf.txt")
      (goto-char (+ (car (tired--name-region)) (nth 0 part)))
      (should (equal (thing-at-point 'filename t)
                     (expand-file-name (nth 2 part) root)))
      (let ((bounds (bounds-of-thing-at-point 'filename)))
        (should (equal (buffer-substring (car bounds) (cdr bounds))
                       (nth 1 part)))))))

(ert-deftest tired-thing-at-point-answers-the-left-component-on-a-slash ()
  "Point on a slash answers the component that the slash closes."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/leaf.txt" root)
      (insert "leaf"))
    (tired root)
    (tired-test--goto "chain/a/b/leaf.txt")
    (search-forward "chain")
    (should (eq (char-after) ?/))
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "chain" root)))
    (search-forward "/a")
    (should (eq (char-after) ?/))
    (should (equal (thing-at-point 'filename t)
                   (expand-file-name "chain/a" root)))))

(ert-deftest tired-embark-file-target-reads-the-name-of-the-row ()
  "The Embark target carries the thing value and the name bounds."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (with-temp-file (expand-file-name "chain/a/b/leaf.txt" root)
      (insert "leaf"))
    (tired root)
    (tired-test--goto "chain/a/b/leaf.txt")
    (goto-char (+ (car (tired--name-region)) 6))
    (let ((target (tired--embark-file-target)))
      (should (eq (car target) 'file))
      (should (equal (cadr target) (expand-file-name "chain/a" root)))
      (should (equal (buffer-substring-no-properties
                      (car (cddr target)) (cdr (cddr target)))
                     "a")))))

(ert-deftest tired-embark-target-installer-replaces-the-file-finders ()
  "The installer drops both built-in file finders and stays once."
  (tired-test--with-fixture
    (tired root)
    (let ((embark-target-finders '(embark-target-file-at-point
                                   embark-target-buffer-at-point
                                   embark-target-guess-file-at-point)))
      (tired--install-embark-targets)
      (tired--install-embark-targets)
      (should (eq (car embark-target-finders) #'tired--embark-file-target))
      (should (equal (cdr embark-target-finders)
                     '(embark-target-buffer-at-point))))))

(ert-deftest tired-embark-targets-wait-for-a-late-embark-load ()
  "A listing that started before Embark takes the finder later."
  (tired-test--with-fixture
    (tired root)
    (should-not (local-variable-p 'embark-target-finders))
    (setq-local embark-target-finders '(embark-target-file-at-point
                                        embark-target-buffer-at-point))
    (cl-letf (((symbol-function 'featurep)
               (lambda (feature &optional _subfeature)
                 (eq feature 'embark)))
              ((symbol-function 'remove-hook) #'ignore))
      (tired--enable-embark-targets))
    (should (eq (car embark-target-finders) #'tired--embark-file-target))
    (should (equal (cdr embark-target-finders)
                   '(embark-target-buffer-at-point)))))

(ert-deftest tired-subtree-bounds-covers-a-nested-row ()
  "A deep row answers the bounds of its depth-zero entry."
  (tired-test--with-fixture
    (let ((tired-collapse-single-child nil))
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-test--goto "deep")
      (tired-insert-subdir)
      (tired-test--goto "leaf.txt")
      (should (= 4 (current-indentation)))
      (should (equal (tired-subtree-bounds)
                     (cons (tired-test--line-start "sub")
                           (tired-test--line-start ".hidden"))))
      (should (equal (bounds-of-thing-at-point 'tired-subtree)
                     (tired-subtree-bounds)))
      (should (equal (thing-at-point 'tired-subtree t)
                     (buffer-substring-no-properties
                      (tired-test--line-start "sub")
                      (tired-test--line-start ".hidden")))))))

(ert-deftest tired-subtree-bounds-covers-a-section-row ()
  "A section row answers the bounds of the file that holds it."
  (tired-test--with-fixture
    (make-directory (expand-file-name "solo") t)
    (tired-test--write "solo/notes.org" "* one\n** two\n")
    (tired (expand-file-name "solo" root))
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "two")
    (should (equal (tired-subtree-bounds)
                   (cons (point-min) (point-max))))))

(ert-deftest tired-subtree-bounds-of-the-line-below-the-last-row ()
  "Point below the last row answers the subtree of that row."
  (tired-test--with-fixture
    (tired root)
    (goto-char (point-max))
    (should (equal (tired-subtree-bounds)
                   (cons (tired-test--line-start "beta.txt")
                         (point-max))))))

(ert-deftest tired-subtree-bounds-of-a-listing-without-a-row ()
  "An empty listing answers no bounds."
  (tired-test--with-fixture
    (make-directory (expand-file-name "empty") t)
    (tired (expand-file-name "empty" root))
    (should (equal [] tired--subtree-starts))
    (should-not (tired-subtree-bounds))))

(ert-deftest tired-name-edit-drops-the-subtree-positions ()
  "A name edit empties the vector that the line starts filled."
  (tired-test--with-fixture
    (tired root)
    (should (> (length tired--subtree-starts) 0))
    (tired-edit-names)
    (should (equal [] tired--subtree-starts))
    (should-not (tired-subtree-bounds))
    (tired-abort-edits)
    (should (> (length tired--subtree-starts) 0))))

(ert-deftest tired-forward-thing-steps-by-subtree ()
  "`forward-thing' walks from one subtree to the next."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (forward-thing 'tired-subtree 1)
    (should (equal ".hidden" (tired-entry-name (tired--row-at-point))))
    (forward-thing 'tired-subtree 1)
    (should (equal "link" (tired-entry-name (tired--row-at-point))))
    (forward-thing 'tired-subtree -1)
    (should (equal ".hidden" (tired-entry-name (tired--row-at-point))))
    (forward-thing 'tired-subtree -1)
    (should (equal "sub" (tired-entry-name (tired--row-at-point))))))

(ert-deftest tired-forward-thing-steps-from-a-nested-row ()
  "A nested row moves to the edge of its subtree."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (forward-thing 'tired-subtree 1)
    (should (equal ".hidden" (tired-entry-name (tired--row-at-point))))
    (tired-test--goto "inner.txt")
    (forward-thing 'tired-subtree -1)
    (should (= (point-min) (point)))))

(ert-deftest tired-after-redraw-hook-runs-on-every-print ()
  "The hook runs once per print, and an unchanged refresh runs none."
  (tired-test--with-fixture
    (let ((calls 0))
      (let ((tired-after-redraw-hook
             (list (lambda () (setq calls (1+ calls))))))
        (tired root)
        (should (= 1 calls))
        (tired-sort)
        (should (= 2 calls))
        (tired-refresh)
        (should (= 2 calls))))))

(ert-deftest tired-core-names-no-focus-symbol ()
  "The core library knows nothing about the focus package."
  (let ((file (locate-library "tired-core")))
    (should file)
    (with-temp-buffer
      (insert-file-contents file)
      (should-not (search-forward "focus-" nil t)))))

(ert-deftest tired-flagged-deletion-face-is-removed ()
  "The flag overlay uses the built-in `dired-flagged' face."
  (should-not (facep 'tired-flagged-deletion)))

(ert-deftest tired-delete-flags-the-targets-and-clears-the-selection ()
  "A delayed delete moves the selected rows into the flag set.
The countdown starts once and the files stay on the disk."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-select-toggle)
        (tired-test--goto "beta.txt")
        (tired-select-toggle)
        (tired-delete)
        (should (equal (mapcar #'file-name-nondirectory
                               tired--flagged-deletion)
                       '("alpha.txt" "beta.txt")))
        (should-not tired--selection)
        (should (file-exists-p (expand-file-name "alpha.txt" root)))
        (should (= 1 (length (tired-test--delete-countdowns scheduled))))
        (should (equal 3 (car (car (tired-test--delete-countdowns
                                    scheduled)))))))))

(ert-deftest tired-delete-flag-paints-the-row-whole-line ()
  "A flagged row takes the flag face through a line overlay."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (should (equal (mapcar (lambda (overlay) (overlay-get overlay 'face))
                               (seq-filter
                                (lambda (overlay)
                                  (overlay-get overlay 'tired--flagged-deletion))
                                (overlays-in (point-min) (point-max))))
                       '((dired-flagged (:extend t)))))))))

(ert-deftest tired-redraw-paints-a-flagged-row ()
  "A redraw paints the flag again, because the print erases it."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (remove-overlays (point-min) (point-max)
                         'tired--flagged-deletion t)
        (tired--redraw)
        (should (seq-find (lambda (overlay)
                            (equal (overlay-get overlay 'face)
                                   '(dired-flagged (:extend t))))
                          (overlays-in (point-min) (point-max))))))))

(ert-deftest tired-mode-line-reports-flagged-rows ()
  "The mode line names the rows that the countdown waits for."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (should (string-match-p "1 flagged for deletion"
                                (tired--mode-line)))))))

(ert-deftest tired-select-none-clears-every-flagged-row ()
  "Nothing stays flagged for deletion after the command, so nothing deletes."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (tired-select-none)
        (should-not tired--flagged-deletion)
        (should-not tired--delete-timer)
        (should (memq timer cancelled))
        (should (file-exists-p (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-select-toggle-unflags-a-flagged-row ()
  "A toggle on a flagged row drops the flag and selects nothing."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (tired-test--goto "alpha.txt")
        (tired-select-toggle)
        (should-not tired--flagged-deletion)
        (should-not tired--selection)
        (should-not tired--delete-timer)
        (should (file-exists-p (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-select-all-skips-a-flagged-row ()
  "Select-all never selects a row that the countdown owns."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (tired-select-all)
        (should (= 4 (length tired--selection)))
        (should-not (member "alpha.txt"
                            (tired-test--target-names)))
        (should (tired--flagged-deletion-p
                 (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-select-invert-skips-a-flagged-row ()
  "Invert leaves a flagged row in the flag set alone."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (tired-select-invert)
        (should (= 4 (length tired--selection)))
        (should-not (member "alpha.txt"
                            (tired-test--target-names)))
        (should (tired--flagged-deletion-p
                 (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-region-skips-a-flagged-row ()
  "A region stands aside from a row that the countdown owns."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (tired-test--mark-row-range "alpha.txt" "beta.txt")
        (should (equal (tired-test--target-names) '("beta.txt")))))))

(ert-deftest tired-refresh-drops-a-flagged-path-that-left-the-disk ()
  "A flag whose path vanishes stops counting and stops the countdown."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (delete-file (expand-file-name "alpha.txt" root))
        (tired-refresh)
        (should-not tired--flagged-deletion)
        (should-not tired--delete-timer)))))

(ert-deftest tired-narrow-keeps-a-flagged-row-visible ()
  "A narrow snapshot keeps the rows that wait for a deletion."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (tired-test--goto "beta.txt")
        (tired-select-toggle)
        (tired-narrow-to-selection)
        (should (member "alpha.txt" (tired-test--names)))
        (should (member "beta.txt" (tired-test--names)))))))

(ert-deftest tired-selection-change-restarts-the-countdown ()
  "Every selection change starts the countdown again from zero."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (should (= 1 (length (tired-test--delete-countdowns scheduled))))
        (tired-test--goto "beta.txt")
        (tired-select-toggle)
        (should (= 2 (length (tired-test--delete-countdowns scheduled))))
        (should (memq timer cancelled))))))

(ert-deftest tired-selection-changed-owns-the-follow-up-passes ()
  "A bare `tired--set-selection' changes state alone.
`tired--selection-changed' paints the rows, so a refresh can set the
selection and let the redraw that follows paint it."
  (tired-test--with-fixture
    (tired root)
    (let ((path (expand-file-name "alpha.txt" root)))
      (tired--set-selection (list path))
      (should (equal (list path) tired--selection))
      (should (zerop (tired-test--overlay-count 'tired-selection)))
      (tired--selection-changed)
      (should (= 1 (tired-test--overlay-count 'tired-selection))))))

(provide 'tired-core-test)

;;; tired-core-test.el ends here
