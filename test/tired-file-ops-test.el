;;; tired-file-ops-test.el --- ERT tests for the Tired file commands  -*- lexical-binding: t -*-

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

;; Tests for the file commands, the session trash, the undo stack
;; and the shell command.

;;; Code:

(require 'ert)

(require 'cl-lib)

(require 'seq)

(require 'tired-test-helper)

(ert-deftest tired-copy-file-into-a-directory ()
  "Copy puts a copy of the target file into the destination."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (tired-test--goto "alpha.txt")
        (tired-copy destination)
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "abc"))
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" root))
                       "abc"))
        (should-not tired--selection)))))

(ert-deftest tired-copy-directory-recursively ()
  "Copy of a directory keeps its subtree."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (tired-test--goto "sub")
        (tired-copy destination)
        (should (equal (tired-test--contents
                        (expand-file-name "sub/inner.txt" destination))
                       "inner"))
        (should (equal (tired-test--contents
                        (expand-file-name "sub/deep/leaf.txt" destination))
                       "leaf"))))))

(ert-deftest tired-copy-mixed-selection ()
  "Copy handles a selection that mixes files and directories."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (tired-test--goto "alpha.txt")
        (tired-select-toggle)
        (tired-test--goto "sub")
        (tired-select-toggle)
        (tired-copy destination)
        (should (file-regular-p (expand-file-name "alpha.txt" destination)))
        (should (file-directory-p (expand-file-name "sub" destination)))
        (should-not tired--selection)))))

(ert-deftest tired-copy-failure-keeps-the-old-destination ()
  "A failed copy leaves the old destination and no partial copy."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (with-temp-file (expand-file-name "alpha.txt" destination)
          (insert "old"))
        (tired-test--goto "alpha.txt")
        (cl-letf (((symbol-function 'copy-file)
                   (lambda (_from to &rest _)
                     (with-temp-file to (insert "partial"))
                     (error "Copy failed"))))
          (tired-copy destination))
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "old"))
        (should (equal (directory-files destination nil "\\`[^.]")
                       '("alpha.txt")))
        (should-not (tired-test--trash-entries))
        (should-not tired--undo-actions)))))

(ert-deftest tired-copy-overwrite-moves-old-file-to-trash ()
  "Copy puts a replaced destination into the trash and undo restores it."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (with-temp-file (expand-file-name "alpha.txt" destination)
          (insert "old"))
        (tired-test--goto "alpha.txt")
        (tired-copy destination)
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "abc"))
        (should (= 1 (length (tired-test--trash-entries))))
        (tired-undo)
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "old"))
        (should (= 1 (length (tired-test--trash-entries))))
        (should (equal (tired-test--contents
                        (expand-file-name
                         (car (tired-test--trash-entries))
                         tired-trash-directory))
                       "abc"))))))

(ert-deftest tired-destination-plan-keeps-a-tilde-name-in-the-directory ()
  "A source named ~ lands under the destination directory."
  (let* ((directory (file-name-as-directory
                     (make-temp-file "tired-destination-" t)))
         (path (tired--path-in-directory directory "~")))
    (unwind-protect
        (let ((plan (tired--destination-plan (list path) directory)))
          (should (equal (gethash path plan) path)))
      (delete-directory directory t))))

(ert-deftest tired-copy-and-move-reject-a-shared-destination ()
  "Copy and move refuse a batch whose sources reach one destination.
No source, no destination and no undo action changes."
  (dolist (verb '(tired-copy tired-move))
    (ert-info ((format "%s" verb))
      (tired-test--with-fixture
        (tired-test--with-trash
          (make-directory (expand-file-name "a" root))
          (make-directory (expand-file-name "b" root))
          (tired-test--write "a/same.txt" "A")
          (tired-test--write "b/same.txt" "B")
          (let ((destination (expand-file-name "out" root)))
            (make-directory destination)
            (tired root)
            (tired-insert-subdir (expand-file-name "a" root))
            (tired-insert-subdir (expand-file-name "b" root))
            (tired--set-selection
             (list (expand-file-name "a/same.txt" root)
                   (expand-file-name "b/same.txt" root)))
            (should-error (funcall verb destination) :type 'user-error)
            (should (equal (tired-test--contents
                            (expand-file-name "a/same.txt" root))
                           "A"))
            (should (equal (tired-test--contents
                            (expand-file-name "b/same.txt" root))
                           "B"))
            (should-not (file-exists-p
                         (expand-file-name "same.txt" destination)))
            (should-not tired--undo-actions)
            (should-not (tired-test--trash-entries))))))))

(ert-deftest tired-copy-rejects-two-destinations-that-reach-one-file ()
  "Copy refuses two destinations that a symbolic link makes one file."
  (tired-test--with-fixture
    (tired-test--with-trash
      (make-directory (expand-file-name "a" root))
      (make-directory (expand-file-name "b" root))
      (tired-test--write "a/x.txt" "X")
      (tired-test--write "b/y.txt" "Y")
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (tired-test--write "out/x.txt" "old")
        (make-symbolic-link "x.txt" (expand-file-name "y.txt" destination))
        (tired root)
        (tired-insert-subdir (expand-file-name "a" root))
        (tired-insert-subdir (expand-file-name "b" root))
        (tired--set-selection (list (expand-file-name "a/x.txt" root)
                                    (expand-file-name "b/y.txt" root)))
        (should-error (tired-copy destination) :type 'user-error)
        (should (equal (tired-test--contents
                        (expand-file-name "x.txt" destination))
                       "old"))
        (should-not tired--undo-actions)))))

(ert-deftest tired-move-single-target-renames ()
  "Move with one target reads the destination as the new full path."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "renamed.txt" root)))
        (tired-test--goto "alpha.txt")
        (tired-move destination)
        (should (file-regular-p destination))
        (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
        (tired-undo)
        (should (file-regular-p (expand-file-name "alpha.txt" root)))
        (should-not (file-exists-p destination))))))

(ert-deftest tired-move-of-a-collapsed-leaf-keeps-the-chain-row ()
  "Move of a collapsed leaf keeps the chain row on the same line.
The destination keeps its own row, so point follows that row even
though the moved leaf sits inside the destination directory now."
  (tired-test--with-fixture
    (tired-test--with-trash
      (make-directory (expand-file-name "foo/a/b/c" root) t)
      (make-directory (expand-file-name "dest" root) t)
      (tired-test--write "dest/keep.txt" "k")
      (tired root)
      (tired-test--goto "foo/a/b/c")
      (tired-move (expand-file-name "dest" root))
      (should (file-directory-p (expand-file-name "dest/c" root)))
      (should (equal (tired-entry-name (tired--row-at-point)) "foo/a/b")))))

(ert-deftest tired-rename-file ()
  "Rename changes the name at point and undo returns the old name."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-rename "renamed.txt")
      (should (file-regular-p (expand-file-name "renamed.txt" root)))
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should (equal (tired-entry-name (tired--row-at-point)) "renamed.txt"))
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should-not (file-exists-p (expand-file-name "renamed.txt" root))))))

(ert-deftest tired-rename-renames-a-visiting-buffer ()
  "A renamed file takes its open buffer along, as wdired does.
The buffer keeps the modified flag that the user set."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((buffer (find-file-noselect (expand-file-name "alpha.txt" root)))
            (target (expand-file-name "renamed.txt" root)))
        (unwind-protect
            (progn
              (with-current-buffer buffer
                (insert "more"))
              (tired-test--goto "alpha.txt")
              (tired-rename "renamed.txt")
              (should (equal (buffer-file-name buffer) target))
              (should (equal (buffer-name buffer) "renamed.txt"))
              (should (buffer-modified-p buffer)))
          (kill-buffer buffer))))))

(ert-deftest tired-rename-takes-a-unique-buffer-name ()
  "A taken buffer name takes a suffix, as `rename-buffer' does."
  (tired-test--with-fixture
    (tired-test--with-trash
      ;; Build the plain suffix, because `uniquify' shapes the name
      ;; with the directory whenever that library holds.
      (let ((uniquify-buffer-name-style nil))
        (tired root)
        (let ((buffer (find-file-noselect (expand-file-name "alpha.txt" root)))
              (taken nil))
          (unwind-protect
              (progn
                (setq taken (get-buffer-create "renamed.txt"))
                (tired-test--goto "alpha.txt")
                (tired-rename "renamed.txt")
                (should (equal (buffer-name buffer) "renamed.txt<2>")))
            (kill-buffer buffer)
            (kill-buffer taken)))))))

(ert-deftest tired-rename-leaves-a-buffer-name-alone-when-the-option-is-nil ()
  "A nil option keeps the buffer name and the old visited path."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((tired-rename-visiting-buffer nil)
            (buffer (find-file-noselect (expand-file-name "alpha.txt" root)))
            (name nil))
        (unwind-protect
            (progn
              (setq name (buffer-name buffer))
              (tired-test--goto "alpha.txt")
              (tired-rename "renamed.txt")
              (should (equal (buffer-name buffer) name))
              (should (equal (buffer-file-name buffer)
                             (expand-file-name "alpha.txt" root))))
          (kill-buffer buffer))))))

(ert-deftest tired-rename-renames-a-buffer-below-a-directory ()
  "A directory rename moves the visited path of every buffer below it."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((buffer (find-file-noselect
                     (expand-file-name "sub/deep/leaf.txt" root))))
        (unwind-protect
            (progn
              (tired-test--goto "sub")
              (tired-rename "other")
              (should (equal (buffer-file-name buffer)
                             (expand-file-name "other/deep/leaf.txt" root)))
              (should (equal (buffer-name buffer) "leaf.txt"))
              (should (equal (buffer-local-value 'default-directory buffer)
                             (expand-file-name "other/deep/" root)))
              (should-not (buffer-modified-p buffer)))
          (kill-buffer buffer))))))

(ert-deftest tired-rename-updates-a-tired-buffer-for-the-directory ()
  "A directory rename points a Tired listing of it at the new path."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let* ((old (file-name-as-directory (expand-file-name "sub" root)))
             (new (file-name-as-directory (expand-file-name "other" root)))
             (listing (tired-noselect old)))
        (unwind-protect
            (progn
              (tired-test--goto "sub")
              (tired-rename "other")
              (with-current-buffer listing
                (should (equal tired--directory new))
                (should (equal default-directory new))
                (should (equal list-buffers-directory new))
                (should (equal (buffer-name) (tired--buffer-name new)))))
          (when (buffer-live-p listing)
            (kill-buffer listing)))))))

(ert-deftest tired-move-takes-a-visiting-buffer-along ()
  "A move moves the visited path and `default-directory' of its buffer.
Undo and redo move both back and forward again."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let* ((out (file-name-as-directory (expand-file-name "out" root)))
             (source (expand-file-name "alpha.txt" root))
             (target (expand-file-name "alpha.txt" out))
             (buffer (find-file-noselect source)))
        (make-directory out)
        (unwind-protect
            (progn
              (with-current-buffer buffer
                (insert "more"))
              (tired-test--goto "alpha.txt")
              (tired-move out)
              (should (equal (buffer-file-name buffer) target))
              (should (equal (buffer-local-value 'default-directory buffer)
                             out))
              (should (buffer-modified-p buffer))
              (tired-undo)
              (should (equal (buffer-file-name buffer) source))
              (should (equal (buffer-local-value 'default-directory buffer)
                             root))
              (tired-redo)
              (should (equal (buffer-file-name buffer) target))
              (should (equal (buffer-local-value 'default-directory buffer)
                             out)))
          (kill-buffer buffer))))))

(ert-deftest tired-rename-keeps-the-selection ()
  "Rename reads the row at point and leaves the selection alone."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-select-toggle)
      (tired-test--goto "beta.txt")
      (tired-rename "gamma.txt")
      (should (file-regular-p (expand-file-name "gamma.txt" root)))
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should (= 1 (length tired--selection))))))

(ert-deftest tired-rename-failure-restores-the-destination ()
  "A failed rename puts the trashed destination back."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (let ((source (expand-file-name "alpha.txt" root))
            (target (expand-file-name "beta.txt" root))
            (original (symbol-function 'rename-file)))
        (cl-letf (((symbol-function 'rename-file)
                   (lambda (from to &rest args)
                     (if (equal from source)
                         (error "Rename failed")
                       (apply original from to args)))))
          (should-error (tired-rename "beta.txt")))
        (should (equal (tired-test--contents source) "abc"))
        (should (equal (tired-test--contents target) (make-string 40 ?x)))
        (should-not (tired-test--trash-entries))
        (should-not tired--undo-actions)))))

(ert-deftest tired-rename-keeps-undo-when-a-buffer-update-fails ()
  "A failed visiting-buffer update does not lose the disk rename or undo."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (cl-letf (((symbol-function 'tired--rename-visiting-buffers)
                 (lambda (&rest _) (error "Buffer busy"))))
        (let ((lines (tired-test--with-messages (tired-rename "renamed.txt"))))
          (should (string-match-p "buffer not updated" (car lines)))))
      (should (file-regular-p (expand-file-name "renamed.txt" root)))
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should tired--undo-actions)
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root))))))

(ert-deftest tired-rename-replaces-an-existing-path ()
  "Rename puts the replaced path into the trash and undo restores both."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-rename "beta.txt")
      (should (equal (tired-test--contents
                      (expand-file-name "beta.txt" root))
                     "abc"))
      (should (= 1 (length (tired-test--trash-entries))))
      (tired-undo)
      (should (equal (tired-test--contents
                      (expand-file-name "alpha.txt" root))
                     "abc"))
      (should (equal (tired-test--contents
                      (expand-file-name "beta.txt" root))
                     (make-string 40 ?x))))))

(ert-deftest tired-rename-and-edit-names-leave-the-directory-part ()
  "A name names a base name and never a path."
  (dolist (case `((rename-path . ,(lambda ()
                                    (tired-test--goto "alpha.txt")
                                    (tired-rename "sub/inner.txt")))
                  (rename-empty . ,(lambda ()
                                     (tired-test--goto "alpha.txt")
                                     (tired-rename "")))
                  (rename-dot-dot . ,(lambda ()
                                       (tired-test--goto "alpha.txt")
                                       (tired-rename "..")))
                  (edit-path . ,(lambda ()
                                  (tired-edit-names)
                                  (tired-test--edit-name
                                   "alpha.txt" "sub/alpha.txt")
                                  (tired-commit-edits)))))
    (ert-info ((format "%s" (car case)))
      (tired-test--with-fixture
        (tired-test--with-trash
          (tired root)
          (should-error (funcall (cdr case)) :type 'user-error)
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (should-not (file-exists-p
                       (expand-file-name "sub/alpha.txt" root))))))))

(ert-deftest tired-rename-rejects-a-vanished-path ()
  "A row whose path left the disk signals a user error.
An external move removes the path between two refreshes, so the
command reaches a row that the disk no longer holds."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (delete-file (expand-file-name "alpha.txt" root))
      (should-error (tired-rename "renamed.txt") :type 'user-error)
      (should-not (file-exists-p (expand-file-name "renamed.txt" root))))))

(ert-deftest tired-rename-rejects-a-section ()
  "A section row names no file of its own."
  (tired-test--with-fixture
    (tired-test--with-trash
      (with-temp-file (expand-file-name "note.org" root)
        (insert "* One\n"))
      (tired root)
      (tired-test--goto "note.org")
      (tired-expand-file)
      (tired-test--goto-section "One")
      (should-error (tired-rename "other.org") :type 'user-error))))

(ert-deftest tired-edit-names-renames-a-row ()
  "A committed name edit renames the file and undo puts the old name back."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (should tired--name-edit)
      (should-not buffer-read-only)
      (tired-test--edit-name "alpha.txt" "renamed.txt")
      (tired-commit-edits)
      (should (file-regular-p (expand-file-name "renamed.txt" root)))
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should-not tired--name-edit)
      (should buffer-read-only)
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should-not (file-exists-p (expand-file-name "renamed.txt" root))))))

(ert-deftest tired-edit-names-marks-one-undo-action ()
  "A commit of several names lands on the undo stack once."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "one.txt")
      (tired-test--edit-name "beta.txt" "two.txt")
      (tired-commit-edits)
      (should (equal (mapcar #'car tired--undo-actions)
                     '("rename of 2 entries")))
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should (file-regular-p (expand-file-name "beta.txt" root)))
      (should-not (file-exists-p (expand-file-name "one.txt" root)))
      (should-not (file-exists-p (expand-file-name "two.txt" root))))))

(ert-deftest tired-edit-names-keeps-the-other-columns ()
  "Only a name cell accepts a change."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-edit-names)
      (tired-test--goto "inner.txt")
      (goto-char (line-beginning-position))
      (should-error (insert "x") :type 'text-read-only)
      (goto-char (line-end-position))
      (should-error (insert "x") :type 'text-read-only)
      (tired-abort-edits)
      (should (equal (tired-entry-name (tired--row-at-point)) "inner.txt")))))

(ert-deftest tired-edit-names-rejects-a-duplicate-name ()
  "Two rows cannot take the same new name."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "same.txt")
      (tired-test--edit-name "beta.txt" "same.txt")
      (should-error (tired-commit-edits) :type 'user-error)
      (should tired--name-edit)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should (file-regular-p (expand-file-name "beta.txt" root)))
      (should-not (file-exists-p (expand-file-name "same.txt" root))))))

(ert-deftest tired-edit-names-rejects-a-taken-over-name ()
  "A commit refuses a name that another renamed row leaves behind."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "beta.txt")
      (tired-test--edit-name "beta.txt" "gamma.txt")
      (should-error (tired-commit-edits) :type 'user-error)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should (file-regular-p (expand-file-name "beta.txt" root)))
      (should (equal (tired-test--contents
                      (expand-file-name "beta.txt" root))
                     (make-string 40 ?x))))))

(ert-deftest tired-edit-names-rejects-a-vanished-row ()
  "A commit refuses a row whose path left the disk."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "renamed.txt")
      (delete-file (expand-file-name "alpha.txt" root))
      (should-error (tired-commit-edits) :type 'user-error)
      (should tired--name-edit)
      (should-not (file-exists-p (expand-file-name "renamed.txt" root))))))

(ert-deftest tired-edit-names-trashes-an-existing-destination ()
  "A new name that exists on disk goes to the trash first."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "beta.txt")
      (tired-commit-edits)
      (should (equal (tired-test--contents
                      (expand-file-name "beta.txt" root))
                     "abc"))
      (should (= 1 (length (tired-test--trash-entries))))
      (tired-undo)
      (should (equal (tired-test--contents
                      (expand-file-name "alpha.txt" root))
                     "abc"))
      (should (equal (tired-test--contents
                      (expand-file-name "beta.txt" root))
                     (make-string 40 ?x))))))

(ert-deftest tired-edit-names-abort-drops-the-changes ()
  "Abort reprints the names and leaves the edit mode."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "junk.txt")
      (tired-abort-edits)
      (should-not tired--name-edit)
      (should buffer-read-only)
      (should-not (get-text-property (point-min) 'read-only))
      (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt"))
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should-not (file-exists-p (expand-file-name "junk.txt" root))))))

(ert-deftest tired-edit-names-leaves-a-section-read-only ()
  "A section row carries no name of its own."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired-test--write "note.org" "* One\n")
      (tired root)
      (tired-test--goto "note.org")
      (tired-expand-file)
      (tired-edit-names)
      (tired-test--goto-section "One")
      (should-not (tired--rename-region))
      (should-error (insert "x") :type 'text-read-only)
      (tired-abort-edits))))

(ert-deftest tired-edit-names-holds-a-typed-name-across-a-redraw ()
  "A refresh waits while the name edit mode owns the buffer text."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "later.txt")
      (tired-refresh)
      (should tired--name-edit)
      (should (equal (mapcar #'cdr (tired--name-edit-changes))
                     '("later.txt")))
      (tired-commit-edits)
      (should (file-regular-p (expand-file-name "later.txt" root))))))

(ert-deftest tired-edit-names-renames-a-collapsed-leaf ()
  "The editable part of a chain row is the leaf name alone."
  (tired-test--with-fixture
    (tired-test--with-trash
      (make-directory (expand-file-name "foo/a/b/c" root) t)
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "foo/a/b/c" "d")
      (tired-commit-edits)
      (should (file-directory-p (expand-file-name "foo/a/b/d" root)))
      (should-not (file-directory-p (expand-file-name "foo/a/b/c" root)))
      (should (equal (tired-entry-name (tired--row-at-point)) "foo/a/b/d")))))

(ert-deftest tired-edit-names-commit-without-a-change ()
  "A commit that finds no new name leaves the mode and touches nothing."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-commit-edits)
      (should-not tired--name-edit)
      (should buffer-read-only)
      (should-not tired--undo-actions)
      (should (file-regular-p (expand-file-name "alpha.txt" root))))))

(ert-deftest tired-edit-names-refuses-outside-the-edit-mode ()
  "The commit and the abort need the edit mode."
  (tired-test--with-fixture
    (tired root)
    (should-error (tired-commit-edits) :type 'user-error)
    (should-error (tired-abort-edits) :type 'user-error)
    (tired-edit-names)
    (should-error (tired-edit-names) :type 'user-error)
    (tired-abort-edits)))

(ert-deftest tired-name-edit-keys-live-in-the-edit-mode ()
  "The name edit and its commit take the keys of the edit mode alone.
The mode map keeps `D' on the flagging delete, and the immediate
delete takes the menu entry beside it."
  (tired-test--with-fixture
    (tired root)
    (should (eq (lookup-key tired-name-edit-mode-map (kbd "C-c C-c"))
                #'tired-commit-edits))
    (should (eq (lookup-key tired-name-edit-mode-map (kbd "C-c C-k"))
                #'tired-abort-edits))
    (should (eq (lookup-key tired-mode-map (kbd "D")) #'tired-delete))))

(ert-deftest tired-rename-and-edit-names-keep-a-tilde-a-plain-name ()
  "A name of ~ stays a file name in the shown directory.
`expand-file-name' would read it as the home directory, so the
target joins the directory and the name as plain text."
  (dolist (case `((tired-rename . ,(lambda ()
                                  (tired-test--goto "alpha.txt")
                                  (tired-rename "~")))
                  (tired-edit-names . ,(lambda ()
                                        (tired-edit-names)
                                        (tired-test--edit-name "alpha.txt" "~")
                                        (tired-commit-edits)))))
    (ert-info ((format "%s" (car case)))
      (tired-test--with-fixture
        (tired-test--with-trash
          (tired root)
          (funcall (cdr case))
          (should (equal (tired-test--contents (concat root "~")) "abc"))
          (should-not (file-exists-p
                       (expand-file-name "alpha.txt" root))))))))

(ert-deftest tired-rename-and-edit-names-reject-a-directory-target ()
  "A rename and a commit keep the subtree of a directory.
The trash would take the whole subtree, so both signal."
  (dolist (case `((tired-rename . ,(lambda ()
                                  (tired-test--goto "alpha.txt")
                                  (should-error (tired-rename "sub")
                                                :type 'user-error)))
                  (tired-edit-names . ,(lambda ()
                                        (tired-edit-names)
                                        (tired-test--edit-name "alpha.txt" "sub")
                                        (should-error (tired-commit-edits)
                                                      :type 'user-error)
                                        (should tired--name-edit)))))
    (ert-info ((format "%s" (car case)))
      (tired-test--with-fixture
        (tired-test--with-trash
          (tired root)
          (funcall (cdr case))
          (should (file-directory-p (expand-file-name "sub" root)))
          (should (file-regular-p (expand-file-name "sub/inner.txt" root)))
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (when (eq (car case) 'tired-edit-names)
            (tired-abort-edits)))))))

(ert-deftest tired-edit-names-rejects-a-blank-name ()
  "A name of spaces alone counts as an empty name."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (should-error (tired-rename "   ") :type 'user-error)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "   ")
      (should-error (tired-commit-edits) :type 'user-error)
      (should tired--name-edit)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (tired-abort-edits))))

(ert-deftest tired-edit-names-renames-a-plain-directory ()
  "An ordinary directory row edits its own name, not a chain leaf."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "sub" "other")
      (tired-commit-edits)
      (should (file-directory-p (expand-file-name "other" root)))
      (should (file-regular-p (expand-file-name "other/inner.txt" root)))
      (should-not (file-exists-p (expand-file-name "sub" root))))))

(ert-deftest tired-edit-names-rejects-a-renamed-parent-and-child ()
  "A commit refuses a rename of a directory and of an entry inside it."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-edit-names)
      (tired-test--edit-name "sub" "other")
      (tired-test--edit-name "inner.txt" "new.txt")
      (should-error (tired-commit-edits) :type 'user-error)
      (should tired--name-edit)
      (should (equal (tired-test--contents
                      (expand-file-name "sub/inner.txt" root))
                     "inner"))
      (should-not (file-exists-p (expand-file-name "other" root)))
      (should-not (file-exists-p (expand-file-name "sub/new.txt" root)))
      (should-not tired--undo-actions)
      (should (equal (mapcar #'cdr (tired--name-edit-changes))
                     '("other" "new.txt"))))))

(ert-deftest tired-edit-names-rejects-a-renamed-parent-and-descendant ()
  "The same refusal reaches a descendant that no row shows directly."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-insert-subdir (expand-file-name "sub/deep" root))
      (tired-edit-names)
      (tired-test--edit-name "sub" "other")
      (tired-test--edit-name "deep/leaf.txt" "leaf2.txt")
      (should-error (tired-commit-edits) :type 'user-error)
      (should (equal (tired-test--contents
                      (expand-file-name "sub/deep/leaf.txt" root))
                     "leaf"))
      (should-not (file-exists-p (expand-file-name "other" root)))
      (should-not tired--undo-actions))))

(ert-deftest tired-edit-names-renames-independent-siblings ()
  "A sibling rename beside a parent rename stays independent."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "one.txt")
      (tired-test--edit-name "inner.txt" "new.txt")
      (tired-commit-edits)
      (should (file-regular-p (expand-file-name "one.txt" root)))
      (should (file-regular-p (expand-file-name "sub/new.txt" root)))
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should (file-regular-p (expand-file-name "sub/inner.txt" root))))))

(ert-deftest tired-edit-names-keeps-a-failed-name-editable ()
  "A rename that fails keeps its row, and the other rows turn read only.
A name longer than the file system allows makes `rename-file'
signal after the check passed."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (let ((long (concat (make-string 300 ?y) ".txt")))
        (tired-test--edit-name "alpha.txt" "one.txt")
        (tired-test--edit-name "beta.txt" long)
        (let ((lines (tired-test--with-messages (tired-commit-edits))))
          (should (= (length lines) 1))
          (should (string-match-p "1 failed" (car lines))))
        (should tired--name-edit)
        (should (file-regular-p (expand-file-name "one.txt" root)))
        (should (file-regular-p (expand-file-name "beta.txt" root)))
        (should (equal (mapcar #'cdr (tired--name-edit-changes))
                       (list long)))
        (goto-char (point-min))
        (should (search-forward "one.txt" nil t))
        (should (get-text-property (match-beginning 0) 'read-only))
        (goto-char (point-min))
        (should (search-forward (substring long 0 4) nil t))
        (should-not (get-text-property (match-beginning 0) 'read-only))
        (tired-abort-edits)
        (should (file-regular-p (expand-file-name "one.txt" root)))))))

(ert-deftest tired-file-commands-refuse-while-names-are-editable ()
  "A file command signals while the names accept changes.
Its redraw would draw nothing, so the listing would disagree with
the disk."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-edit-names)
      (should-error (tired--apply-to-targets "Ignored" nil #'ignore)
                    :type 'user-error)
      (should-error (tired-delete) :type 'user-error)
      (let ((tired-delete-delay 3))
        (should-error (tired-delete) :type 'user-error))
      (should-error (tired-rename "other.txt") :type 'user-error)
      (should-error (tired-mkdir (expand-file-name "fresh" root))
                    :type 'user-error)
      (should-error (tired-touch (expand-file-name "fresh.txt" root))
                    :type 'user-error)
      (should-error (tired-do-shell-command "touch fresh2.txt")
                    :type 'user-error)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should-not (file-exists-p (expand-file-name "fresh" root)))
      (should-not (file-exists-p (expand-file-name "fresh.txt" root)))
      (should-not (file-exists-p (expand-file-name "fresh2.txt" root)))
      (should-not tired--flagged-deletion)
      (tired-abort-edits)
      (tired-test--goto "alpha.txt")
      (tired-delete)
      (should-not (file-exists-p (expand-file-name "alpha.txt" root))))))

(ert-deftest tired-undo-and-redo-refuse-while-names-are-editable ()
  "Undo and redo leave both their stacks alone during a name edit."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-touch (expand-file-name "fresh.txt" root))
      (should (= 1 (length tired--undo-actions)))
      (tired-edit-names)
      (should-error (tired-undo) :type 'user-error)
      (should (= 1 (length tired--undo-actions)))
      (should (file-regular-p (expand-file-name "fresh.txt" root)))
      (tired-abort-edits)
      (tired-undo)
      (should (= 1 (length tired--redo-actions)))
      (tired-edit-names)
      (should-error (tired-redo) :type 'user-error)
      (should (= 1 (length tired--redo-actions)))
      (should-not (file-exists-p (expand-file-name "fresh.txt" root))))))

(ert-deftest tired-copy-and-move-ask-for-a-destination ()
  "Copy and move ask in the minibuffer when the dwim rule finds no target.
A frame with one window shows no other Tired buffer, and a nil
`tired-dwim-target' asks even when a second window shows one."
  (dolist (case '((tired-copy read-directory-name "out" "out/alpha.txt")
                  (tired-move read-file-name "renamed.txt" "renamed.txt")))
    (pcase-let ((`(,verb ,reader ,answer ,result) case))
      (dolist (situation '((t . nil) (nil . t)))
        (pcase-let ((`(,dwim . ,second) situation))
          (ert-info ((format "%s, dwim %s, second window %s"
                             verb dwim second))
            (tired-test--with-fixture
              (tired-test--with-trash
                (let ((other (file-name-as-directory
                              (make-temp-file "tired-test-other-" t)))
                      (tired-dwim-target dwim)
                      (asked nil)
                      (target (expand-file-name answer root)))
                  (unwind-protect
                      (cl-labels
                          ((run
                             ()
                             (cl-letf (((symbol-function reader)
                                        (lambda (&rest _)
                                          (setq asked t)
                                          target)))
                               (call-interactively verb))))
                        (tired root)
                        (tired-test--goto "alpha.txt")
                        (when (eq verb 'tired-copy)
                          (make-directory target))
                        (if second
                            (tired-test--with-other-window other (run))
                          (run))
                        (should asked)
                        (should (file-regular-p
                                 (expand-file-name result root)))
                        (should-not (file-exists-p
                                     (expand-file-name "alpha.txt" other))))
                    (delete-directory other t)))))))))))

(ert-deftest tired-copy-and-move-use-another-window-directory-at-once ()
  "Copy and move with another Tired window ask no question.
The command acts at once and joins the undo stack, so `tired-undo'
reverses it again."
  (dolist (verb '(tired-copy tired-move))
    (ert-info ((format "%s" verb))
      (tired-test--with-fixture
        (tired-test--with-trash
          (let ((other (file-name-as-directory
                        (make-temp-file "tired-test-other-" t))))
            (unwind-protect
                (progn
                  (tired root)
                  (tired-test--goto "alpha.txt")
                  (tired-test--with-other-window other
                    (cl-letf (((symbol-function 'read-directory-name)
                               (lambda (&rest _)
                                 (ert-fail "asked a question")))
                              ((symbol-function 'read-file-name)
                               (lambda (&rest _)
                                 (ert-fail "asked a question"))))
                      (call-interactively verb)))
                  (should (equal "abc"
                                 (tired-test--contents
                                  (expand-file-name "alpha.txt" other))))
                  (should (eq (and (file-exists-p
                                    (expand-file-name "alpha.txt" root))
                                   t)
                              (eq verb 'tired-copy)))
                  (tired-undo)
                  (should-not (file-exists-p
                               (expand-file-name "alpha.txt" other)))
                  (should (equal "abc"
                                 (tired-test--contents
                                  (expand-file-name "alpha.txt" root)))))
              (delete-directory other t))))))))

(ert-deftest tired-copy-refreshes-the-destination-window ()
  "Copy shows the new entry in the Tired buffer of the destination.
The destination window holds no watch on a path that it does not
list yet, so the command refreshes that listing itself."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((other (file-name-as-directory
                    (make-temp-file "tired-test-other-" t))))
        (unwind-protect
            (progn
              (tired root)
              (tired-test--goto "alpha.txt")
              (tired-test--with-other-window other
                (let ((target (get-buffer (tired--buffer-name other))))
                  (should target)
                  (should-not (with-current-buffer target
                                (tired-test--names)))
                  (tired-copy other)
                  (with-current-buffer target
                    (should (equal (list "alpha.txt")
                                   (tired-test--names)))))))
          (delete-directory other t))))))

(ert-deftest tired-move-many-targets-into-a-directory ()
  "Move with several targets reads the destination as a directory."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (tired-test--goto "alpha.txt")
        (tired-select-toggle)
        (tired-test--goto "beta.txt")
        (tired-select-toggle)
        (tired-move destination)
        (should (file-regular-p (expand-file-name "alpha.txt" destination)))
        (should (file-regular-p (expand-file-name "beta.txt" destination)))
        (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
        (tired-undo)
        (should (file-regular-p (expand-file-name "alpha.txt" root)))
        (should (file-regular-p (expand-file-name "beta.txt" root)))
        (should-not (file-exists-p (expand-file-name "alpha.txt" destination)))))))

(ert-deftest tired-move-overwrite-moves-old-file-to-trash ()
  "Move puts a replaced destination into the trash and undo restores it."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (with-temp-file (expand-file-name "alpha.txt" destination)
          (insert "old"))
        (tired-test--goto "alpha.txt")
        (tired-move (expand-file-name "alpha.txt" destination))
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "abc"))
        (tired-undo)
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "old"))
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" root))
                       "abc"))))))

(ert-deftest tired-other-tired-directory-finds-another-window ()
  "The dwim helper returns the directory of a Tired buffer in another window."
  (tired-test--with-fixture
    (let ((other (file-name-as-directory
                  (make-temp-file "tired-test-other-" t))))
      (unwind-protect
          (progn
            (tired root)
            (tired-test--with-other-window other
              (should (equal (tired--other-tired-directory) other))))
        (delete-directory other t)))))

(ert-deftest tired-other-tired-directory-skips-the-shown-directory ()
  "The dwim helper ignores a window that shows the same directory."
  (tired-test--with-fixture
    (tired root)
    (tired-test--with-other-window root
      (should-not (tired--other-tired-directory)))))

(ert-deftest tired-trash-directory-defaults-to-a-session-directory ()
  "A nil option names a per-process directory under the temp dir.
Two Emacs sessions must not share one trash, so the default name
carries the process id.  A set option wins."
  (let ((tired-trash-directory nil))
    (should (equal (tired--trash-root)
                   (expand-file-name
                    (format "tired-trash-%d-%d/" (user-uid) (emacs-pid))
                    temporary-file-directory))))
  (let ((tired-trash-directory "/tmp/my-trash/"))
    (should (equal (tired--trash-root) "/tmp/my-trash/"))))

(ert-deftest tired-file-ops-options-are-user-options ()
  "Every knob of the file commands reaches Custom and keeps its type.
The undo hook is the one place a global undo package takes over, so
it must be a defcustom and not a plain defvar."
  (dolist (case '((tired-trash-directory . choice)
                  (tired-undo-push-functions . hook)))
    (ert-info ((format "%s" (car case)))
      (should (custom-variable-p (car case)))
      (let ((type (get (car case) 'custom-type)))
        (should (eq (if (consp type) (car type) type) (cdr case)))))))

(ert-deftest tired-delete-keeps-a-tilde-name-inside-the-directory ()
  "Deleting a literal ~ file moves it into the session trash."
  (tired-test--with-fixture
    (tired-test--with-trash
      (with-temp-file (concat root "~") (insert "tilde"))
      (tired root)
      (tired-test--goto "~")
      (tired-delete)
      (should-not (file-exists-p (concat root "~")))
      (should (= 1 (length (tired-test--trash-entries))))
      (tired-undo)
      (should (equal (tired-test--contents (concat root "~")) "tilde")))))

(ert-deftest tired-delete-moves-target-to-trash ()
  "Delete removes the target from the listing and keeps it in the trash."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-delete)
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should (= 1 (length (tired-test--trash-entries))))
      (should-not (member "alpha.txt" (tired-test--names)))
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root))))))

(ert-deftest tired-delete-now-updates-the-cache-without-a-read ()
  "An immediate delete drops the entry from the tables and reads no directory."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (cl-letf (((symbol-function 'tired--read-tables)
                 (lambda (&rest _) (ert-fail "re-read the tables"))))
        (tired-delete-now))
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should-not (member "alpha.txt" (tired-test--names)))
      (should-not (gethash "alpha.txt"
                           (gethash (tired--path-key root) tired--tables))))))

(ert-deftest tired-delete-now-clears-a-folded-section ()
  "Deleting a file drops the folds of its sections as well."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired-test--write "notes.org" "* One\n** Child\n")
      (tired root)
      (tired-test--goto "notes.org")
      (tired-expand-file)
      (tired-test--goto-section "One")
      (tired-toggle-subdir)
      (should (tired--section-folded-p (tired--row-at-point)))
      (should (> (hash-table-count tired--folded) 0))
      (tired-test--goto "notes.org")
      (tired-delete-now)
      (should (zerop (hash-table-count tired--folded)))
      (should-not (tired--expanded-anywhere-p
                   (expand-file-name "notes.org" root))))))

(ert-deftest tired-delete-now-drops-an-inserted-directory-table ()
  "Deleting an inserted directory drops its table and its rows."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (let ((key (tired--path-key (expand-file-name "sub" root))))
        (should (gethash key tired--tables))
        (should (tired--inserted-p key))
        (tired-test--goto "sub")
        (tired-delete-now)
        (should-not (gethash key tired--tables))
        (should-not (tired--inserted-p key))
        (should-not (member "sub" (tired-test--names)))))))

(ert-deftest tired-delete-refreshes-only-affected-buffers ()
  "A delete refreshes a buffer that lists the removed path alone."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((unrelated (file-name-as-directory
                        (make-temp-file "tired-test-unrelated-" t))))
        (unwind-protect
            (progn
              (tired root)
              (tired-test--goto "sub")
              (tired-insert-subdir)
              (let ((affected (tired-noselect (expand-file-name "sub" root)))
                    (other (tired-noselect unrelated)))
                (unwind-protect
                    (progn
                      (tired-test--goto "inner.txt")
                      (let ((refreshed nil)
                            (original (symbol-function 'tired-refresh)))
                        (cl-letf (((symbol-function 'tired-refresh)
                                   (lambda (&rest args)
                                     (push (current-buffer) refreshed)
                                     (apply original args))))
                          (tired-delete-now))
                        (should (memq affected refreshed))
                        (should-not (memq other refreshed))))
                  (kill-buffer other))))
          (delete-directory unrelated t))))))

(ert-deftest tired-copy-and-move-refresh-the-affected-buffers ()
  "Copy and move refresh the source and the destination, and nothing else."
  (dolist (verb '(tired-copy tired-move))
    (ert-info ((format "%s" verb))
      (tired-test--with-fixture
        (tired-test--with-trash
          (let ((dest (file-name-as-directory
                       (make-temp-file "tired-test-dest-" t)))
                (unrelated (file-name-as-directory
                            (make-temp-file "tired-test-unrelated-" t))))
            (unwind-protect
                (progn
                  (tired root)
                  (tired-test--goto "sub")
                  (tired-insert-subdir)
                  (let ((source (tired-noselect
                                 (expand-file-name "sub" root)))
                        (destination (tired-noselect dest))
                        (other (tired-noselect unrelated)))
                    (unwind-protect
                        (progn
                          (tired-test--goto "inner.txt")
                          (let ((refreshed nil)
                                (original (symbol-function 'tired-refresh)))
                            (cl-letf (((symbol-function 'tired-refresh)
                                       (lambda (&rest args)
                                         (push (current-buffer) refreshed)
                                         (apply original args))))
                              (funcall verb dest))
                            (should (file-regular-p
                                     (expand-file-name "inner.txt" dest)))
                            (should (eq (and (file-exists-p
                                              (expand-file-name
                                               "sub/inner.txt" root))
                                             t)
                                        (eq verb 'tired-copy)))
                            (should (memq source refreshed))
                            (should (memq destination refreshed))
                            (should-not (memq other refreshed))))
                      (kill-buffer source)
                      (kill-buffer destination)
                      (kill-buffer other))))
              (delete-directory dest t)
              (delete-directory unrelated t))))))))

(ert-deftest tired-delete-handles-nested-selection ()
  "Delete removes a directory and its selected child, and undo restores both."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-select-toggle)
      (tired-insert-subdir)
      (tired-test--goto "inner.txt")
      (tired-select-toggle)
      (tired-delete)
      (should-not (file-exists-p (expand-file-name "sub" root)))
      (should (= 2 (length (tired-test--trash-entries))))
      (tired-undo)
      (should (equal (tired-test--contents
                      (expand-file-name "sub/inner.txt" root))
                     "inner"))
      (should (equal (tired-test--contents
                      (expand-file-name "sub/deep/leaf.txt" root))
                     "leaf")))))

(ert-deftest tired-delete-clears-selection-and-refreshes ()
  "Delete clears the selection and drops the rows of the removed entries."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-select-toggle)
      (tired-test--goto "beta.txt")
      (tired-select-toggle)
      (tired-delete)
      (should-not tired--selection)
      (should-not (member "alpha.txt" (tired-test--names)))
      (should-not (member "beta.txt" (tired-test--names))))))

(ert-deftest tired-delete-leaves-point-on-the-next-entry ()
  "Delete moves point to the entry below the removed one."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-delete)
      (should (equal (tired-entry-name (tired--row-at-point)) "beta.txt")))))

(ert-deftest tired-delete-of-the-last-entry-keeps-the-row-above ()
  "Delete of the last row leaves point on the last row that stays."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-goto-last-entry)
      (should (equal (tired-entry-name (tired--row-at-point)) "beta.txt"))
      (tired-delete)
      (should (tired-entry-p (tired--row-at-point)))
      (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt")))))

(ert-deftest tired-delete-of-the-only-entry-empties-the-listing ()
  "Delete of the only row leaves an empty listing and no error."
  (let* ((root (file-name-as-directory (make-temp-file "tired-test-" t)))
         (default-directory root)
         (tired-delete-delay nil)
         (tired--size-cache (make-hash-table :test #'equal)))
    (unwind-protect
        (progn
          (with-temp-file (expand-file-name "only.txt") (insert "x"))
          (tired-test--with-trash
            (tired root)
            (tired-goto-last-entry)
            (tired-delete)
            (should-not (tired--row-at-point))
            (should-not (tired--visible-entries))))
      (delete-directory root t))))

(ert-deftest tired-refresh-after-a-vanished-last-row-keeps-the-line ()
  "A refresh whose last row left the disk holds the last row."
  (tired-test--with-fixture
    (tired root)
    (tired-goto-last-entry)
    (should (equal (tired-entry-name (tired--row-at-point)) "beta.txt"))
    (delete-file (expand-file-name "beta.txt" root))
    (tired-refresh)
    (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt"))))

(ert-deftest tired-delete-of-a-directory-leaves-point-on-the-next-entry ()
  "Delete of a directory with rows below it moves point past its subtree."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-delete)
      (should (equal (tired-entry-name (tired--row-at-point)) ".hidden")))))

(ert-deftest tired-delete-of-an-expanded-file-leaves-point-on-the-next-entry ()
  "Delete of an expanded file moves point past the sections of that file."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired-test--write "notes.org" "* Intro\n* Body\n")
      (tired-test--write "zeta.txt" "z")
      (tired root)
      (tired-test--goto "notes.org")
      (tired-toggle-subdir)
      (tired-test--goto-section "Intro")
      (tired-delete)
      (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt")))))

(ert-deftest tired-delete-of-a-collapsed-leaf-keeps-the-chain-row ()
  "Delete of a collapsed leaf keeps the chain row on the same line.
A single-entry chain shows one row for `foo/a/b/c'.  The delete of
the empty directory `c' leaves `foo/a/b' on that line, so point
must stay there instead of moving down to the row below."
  (tired-test--with-fixture
    (tired-test--with-trash
      (make-directory (expand-file-name "foo/a/b/c" root) t)
      (tired root)
      (tired-test--goto "foo/a/b/c")
      (tired-delete)
      (should (equal (tired-entry-name (tired--row-at-point)) "foo/a/b")))))

(ert-deftest tired-delete-of-a-nested-collapsed-leaf-keeps-the-chain-row ()
  "A nested collapsed row keeps its line when its leaf leaves.
The row above it stays, so point follows that row and not the row
far below."
  (tired-test--with-fixture
    (tired-test--with-trash
      (make-directory (expand-file-name "sub/one/two/three" root) t)
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired-test--goto "one/two/three")
      (tired-delete)
      (should (equal (tired-entry-name (tired--row-at-point))
                     "one/two")))))

(ert-deftest tired-delete-of-the-last-expanded-file-keeps-the-row-above ()
  "Delete of the last expanded file stops on the row that remains.
The plain name order puts the Org file below every other file, so
the test binds `tired-sort-by-extension' to nil."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired-test--write "notes.org" "* Intro\n* Body\n")
      (let ((tired-sort-by-extension nil))
        (tired root)
        (tired-test--goto "notes.org")
        (tired-toggle-subdir)
        (tired-test--goto-section "Intro")
        (tired-delete)
        (should (equal (tired-entry-name (tired--row-at-point)) "link"))))))

(ert-deftest tired-delete-past-point-reaches-the-next-surviving-entry ()
  "Delete of a run that covers point moves point below the whole run.
The row below point leaves the listing too, so the plain next row
is gone.  Point must land on the first row that stays below the
run, not on the first line."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto ".hidden")
      (tired-select-toggle)
      (tired-test--goto "alpha.txt")
      (tired-select-toggle)
      (tired-test--goto "beta.txt")
      (tired-select-toggle)
      (tired-test--goto "alpha.txt")
      (tired-delete)
      (should (equal (tired-test--names) '("sub" "link")))
      (should (equal (tired-entry-name (tired--row-at-point)) "link")))))

(ert-deftest tired-delete-of-the-tail-keeps-the-last-remaining-entry ()
  "Delete of every row below point stops on the last row that remains."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "beta.txt")
      (tired-select-toggle)
      (tired-test--goto "link")
      (tired-select-toggle)
      (tired-test--goto "beta.txt")
      (tired-delete)
      (should (equal (tired-test--names) '("sub" ".hidden" "alpha.txt")))
      (should (equal (tired-entry-name (tired--row-at-point)) "alpha.txt")))))

(ert-deftest tired-delete-reports-partial-failure ()
  "A vanished target does not stop the remaining targets.
The command prints one line that names the failed path."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-select-toggle)
      (tired-test--goto "beta.txt")
      (tired-select-toggle)
      (delete-file (expand-file-name "beta.txt" root))
      (let ((lines (tired-test--with-messages (tired-delete))))
        (should (= (length lines) 1))
        (should (string-match-p "beta\\.txt" (car lines)))
        (should (string-match-p "1 failed" (car lines))))
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root))))))

(ert-deftest tired-copy-prints-one-summary-line ()
  "A copy prints one line with the count and the destination."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (tired-test--goto "alpha.txt")
        (should (equal (tired-test--with-messages (tired-copy destination))
                       (list (format "Copied 1 entry to %s"
                                     (abbreviate-file-name destination)))))))))

(ert-deftest tired-undo-and-redo-print-the-moved-count ()
  "Undo and redo print one line with the number of paths that moved."
  (dolist (case '((tired-undo . "Undid") (tired-redo . "Redid")))
    (ert-info ((format "%s" (car case)))
      (tired-test--with-fixture
        (tired-test--with-trash
          (tired root)
          (let ((destination (expand-file-name "out" root)))
            (make-directory destination)
            (tired-test--goto "alpha.txt")
            (tired-select-toggle)
            (tired-test--goto "beta.txt")
            (tired-select-toggle)
            (tired-copy destination)
            (when (eq (car case) 'tired-redo)
              (tired-undo))
            (should (equal (tired-test--with-messages (funcall (car case)))
                           (list (format "%s copy into %s (2 entries)"
                                         (cdr case)
                                         (abbreviate-file-name
                                          destination)))))))))))

(ert-deftest tired-mkdir-creates-a-directory ()
  "Mkdir creates the directory and undo removes it again."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((path (expand-file-name "fresh/nested" root)))
        (tired-mkdir path)
        (should (file-directory-p path))
        (should (member "fresh/nested" (tired-test--names)))
        (tired-undo)
        (should-not (file-exists-p (expand-file-name "fresh" root)))
        (should-not (member "fresh/nested" (tired-test--names)))))))

(ert-deftest tired-mkdir-undo-keeps-a-parent-that-holds-a-dotfile ()
  "Undo leaves a created parent that holds a dotfile, and keeps redo."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let* ((parent (expand-file-name "fresh" root))
             (path (expand-file-name "fresh/nested" root)))
        (tired-mkdir path)
        (with-temp-file (expand-file-name ".hidden" parent)
          (insert "h"))
        (tired-undo)
        (should (file-directory-p parent))
        (should (file-regular-p (expand-file-name ".hidden" parent)))
        (should tired--redo-actions)
        (tired-redo)
        (should (file-directory-p path))))))

(ert-deftest tired-mkdir-rejects-an-existing-path ()
  "Mkdir refuses a path that already exists."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (should-error (tired-mkdir (expand-file-name "alpha.txt" root))
                    :type 'user-error))))

(ert-deftest tired-touch-creates-an-empty-file ()
  "Touch creates a file and undo removes it again."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((path (expand-file-name "fresh.txt" root)))
        (tired-touch path)
        (should (file-regular-p path))
        (should (equal (tired-test--contents path) ""))
        (should (member "fresh.txt" (tired-test--names)))
        (tired-undo)
        (should-not (member "fresh.txt" (tired-test--names)))
        (should-not (file-exists-p path))))))

(ert-deftest tired-touch-keeps-the-bytes-of-an-existing-file ()
  "Touch of an existing file keeps every byte, through undo and redo."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let* ((path (expand-file-name "alpha.txt" root))
             (past (encode-time 0 0 12 1 1 2020)))
        (set-file-times path past)
        (tired-touch path)
        (should (equal (tired-test--contents path) "abc"))
        (should (time-less-p past (file-attribute-modification-time
                                   (file-attributes path))))
        (tired-undo)
        (should (equal (tired-test--contents path) "abc"))
        (should (time-equal-p
                 (file-attribute-modification-time (file-attributes path))
                 past))
        (tired-redo)
        (should (equal (tired-test--contents path) "abc"))
        (should (time-less-p past (file-attribute-modification-time
                                   (file-attributes path))))))))

(ert-deftest tired-touch-leaves-a-dangling-link-alone ()
  "Touch of a link whose target is gone signals and writes nothing."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let* ((link (expand-file-name "dangling" root))
             (target (expand-file-name "missing.txt" root)))
        (make-symbolic-link target link)
        (should-error (tired-touch link) :type 'user-error)
        (should (file-symlink-p link))
        (should-not (file-exists-p target))
        (should-not tired--undo-actions)))))

(ert-deftest tired-touch-a-link-takes-the-time-of-its-target ()
  "Touch of a symbolic link keeps the link and updates its target."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let* ((link (expand-file-name "link" root))
             (target (expand-file-name "alpha.txt" root))
             (past (encode-time 0 0 12 1 1 2020)))
        (set-file-times target past)
        (tired-touch link)
        (should (stringp (file-symlink-p link)))
        (should (equal (tired-test--contents target) "abc"))
        (should (time-less-p past (file-attribute-modification-time
                                   (file-attributes target))))))))

(ert-deftest tired-touch-rejects-a-directory ()
  "Touch refuses a path that already names a directory."
  (tired-test--with-fixture
    (should-error (tired-touch (expand-file-name "sub" root))
                  :type 'user-error)))

(ert-deftest tired-touch-restores-modification-time-on-undo ()
  "Touch undoes the timestamp change of an existing file."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let* ((path (expand-file-name "alpha.txt" root))
             (past (encode-time 0 0 12 1 1 2020)))
        (set-file-times path past)
        (tired-touch path)
        (should (time-less-p past (file-attribute-modification-time
                                   (file-attributes path))))
        (tired-undo)
        (should (time-equal-p
                 (file-attribute-modification-time (file-attributes path))
                 past))
        (should (= (tired-entry-mtime (tired-test--entry "alpha.txt"))
                   (float-time past)))))))

(ert-deftest tired-delete-hands-undo-to-the-hook ()
  "A non-nil `tired-undo-push-functions' takes the action."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((captured nil))
        (let ((tired-undo-push-functions
               (list (lambda (description function)
                       (push (cons description function) captured)))))
          (tired-test--goto "alpha.txt")
          (tired-delete))
        (should-not tired--undo-actions)
        (should (string-match-p "delete" (caar captured)))
        (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
        (funcall (cdar captured))
        (should (file-regular-p (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-undo-and-redo-report-an-empty-stack ()
  "Undo and redo signal a user error when nothing waits for them."
  (dolist (command '(tired-undo tired-redo))
    (ert-info ((format "%s" command))
      (tired-test--with-fixture
        (tired-test--with-trash
          (tired root)
          (should-error (funcall command) :type 'user-error))))))

(ert-deftest tired-redo-errors-while-the-hook-owns-the-actions ()
  "A user with an undo hook takes no redo path."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((tired-undo-push-functions (list #'ignore)))
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (should-not tired--undo-actions)
        (should-error (tired-redo) :type 'user-error)))))

(ert-deftest tired-redo-deletes-the-entry-again ()
  "Redo moves a restored entry back into the trash.
One action keeps one trash name, so a cycle grows no entry and
loses no byte."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-delete)
      (should (= 1 (length (tired-test--trash-entries))))
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should-not (tired-test--trash-entries))
      (tired-redo)
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should (= 1 (length (tired-test--trash-entries))))
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (should-not (tired-test--trash-entries)))))

(ert-deftest tired-redo-moves-the-entry-again ()
  "Redo moves a restored entry to its destination again."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "renamed.txt" root)))
        (tired-test--goto "alpha.txt")
        (tired-move destination)
        (tired-undo)
        (should (file-regular-p (expand-file-name "alpha.txt" root)))
        (tired-redo)
        (should (file-regular-p destination))
        (should-not (file-exists-p (expand-file-name "alpha.txt" root)))))))

(ert-deftest tired-redo-moves-a-directory-and-its-child-apart ()
  "Redo moves a restored child out before moving its restored parent."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((out (file-name-as-directory (expand-file-name "out" root))))
        (make-directory out)
        (tired root)
        (tired-test--goto "sub")
        (tired-insert-subdir)
        (tired--set-selection
         (list (expand-file-name "sub/inner.txt" root)
               (expand-file-name "sub" root)))
        (tired-move out)
        (should (file-directory-p (expand-file-name "out/sub" root)))
        (should (file-regular-p (expand-file-name "out/inner.txt" root)))
        (tired-undo)
        (should (file-regular-p (expand-file-name "sub/inner.txt" root)))
        (tired-redo)
        (should (file-directory-p (expand-file-name "out/sub" root)))
        (should (file-regular-p (expand-file-name "out/inner.txt" root)))
        (should-not (file-exists-p (expand-file-name "out/sub/inner.txt" root)))))))

(ert-deftest tired-redo-deletes-a-directory-and-its-child-apart ()
  "Redo moves a restored child out before moving its restored parent."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (tired--set-selection
       (list (expand-file-name "sub/inner.txt" root)
             (expand-file-name "sub" root)))
      (tired-delete-now)
      (tired-undo)
      (tired-redo)
      (should-not (file-exists-p (expand-file-name "sub" root)))
      (should (= 2 (length (tired-test--trash-entries)))))))

(ert-deftest tired-redo-copies-the-entry-again ()
  "Redo restores the copy from the trash, bytes and all."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (tired-test--goto "alpha.txt")
        (tired-copy destination)
        (tired-undo)
        (should-not (file-exists-p
                     (expand-file-name "alpha.txt" destination)))
        (tired-redo)
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "abc"))
        (should-not (tired-test--trash-entries))))))

(ert-deftest tired-redo-copy-parks-the-replaced-file-again ()
  "Redo of an overwriting copy takes the old file back out again."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((destination (expand-file-name "out" root)))
        (make-directory destination)
        (with-temp-file (expand-file-name "alpha.txt" destination)
          (insert "old"))
        (tired-test--goto "alpha.txt")
        (tired-copy destination)
        (tired-undo)
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "old"))
        (tired-redo)
        (should (equal (tired-test--contents
                        (expand-file-name "alpha.txt" destination))
                       "abc"))
        (should (= 1 (length (tired-test--trash-entries))))
        (should (equal (tired-test--contents
                        (expand-file-name
                         (car (tired-test--trash-entries))
                         tired-trash-directory))
                       "old"))))))

(ert-deftest tired-redo-renames-the-entry-again ()
  "Redo returns the new name after an undo."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-rename "renamed.txt")
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (tired-redo)
      (should (file-regular-p (expand-file-name "renamed.txt" root)))
      (should-not (file-exists-p (expand-file-name "alpha.txt" root))))))

(ert-deftest tired-redo-commits-the-name-edits-again ()
  "Redo of a commit renames every row of the commit."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-edit-names)
      (tired-test--edit-name "alpha.txt" "one.txt")
      (tired-test--edit-name "beta.txt" "two.txt")
      (tired-commit-edits)
      (tired-undo)
      (should (file-regular-p (expand-file-name "alpha.txt" root)))
      (tired-redo)
      (should (file-regular-p (expand-file-name "one.txt" root)))
      (should (file-regular-p (expand-file-name "two.txt" root)))
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should-not (file-exists-p (expand-file-name "beta.txt" root))))))

(ert-deftest tired-redo-restores-a-created-directory-with-its-content ()
  "Redo of a mkdir brings the directory back from the trash."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-mkdir (expand-file-name "new/deep" root))
      (with-temp-file (expand-file-name "new/deep/keep.txt" root)
        (insert "kept"))
      (tired-undo)
      (should-not (file-exists-p (expand-file-name "new" root)))
      (tired-redo)
      (should (file-directory-p (expand-file-name "new/deep" root)))
      (should (equal (tired-test--contents
                      (expand-file-name "new/deep/keep.txt" root))
                     "kept")))))

(ert-deftest tired-redo-creates-the-empty-file-again ()
  "Redo of an undo of a touch creates the file again."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let ((path (expand-file-name "new.txt" root)))
        (tired-touch path)
        (tired-undo)
        (should-not (file-exists-p path))
        (tired-redo)
        (should (file-regular-p path))
        (should (= 0 (file-attribute-size (file-attributes path))))))))

(ert-deftest tired-redo-touches-an-existing-file-again ()
  "Redo of an undone touch moves the modification time forward."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (let* ((path (expand-file-name "alpha.txt" root))
             (past (time-subtract (current-time) (days-to-time 3))))
        (set-file-times path past)
        (tired-touch path)
        (tired-undo)
        (should (time-equal-p
                 (file-attribute-modification-time (file-attributes path))
                 past))
        (tired-redo)
        (should (time-less-p
                 past
                 (file-attribute-modification-time
                  (file-attributes path))))))))

(ert-deftest tired-redo-stack-clears-on-a-new-file-command ()
  "A new action invalidates every undone one."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "alpha.txt")
      (tired-delete)
      (tired-undo)
      (should tired--redo-actions)
      (tired-test--goto "beta.txt")
      (tired-delete)
      (should-not tired--redo-actions)
      (should-error (tired-redo) :type 'user-error))))

(ert-deftest tired-undo-and-redo-reach-the-user-through-a-keysym ()
  "The undo and redo keysyms run their command.
A keyboard that carries the key sends the event, so the command
needs no `M-x' visit."
  (dolist (case '(("<redo>" . tired-redo) ("<undo>" . tired-undo)))
    (ert-info ((format "%s" (car case)))
      (tired-test--with-fixture
        (tired root)
        (should (eq (key-binding (kbd (car case))) (cdr case)))
        (should (commandp (cdr case)))))))

(ert-deftest tired-delete-keeps-no-shell-dependency ()
  "Delete moves the target into the trash without a shell command."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--goto "beta.txt")
      (cl-letf (((symbol-function 'shell-command) #'ignore)
                ((symbol-function 'call-process) #'ignore))
        (tired-delete))
      (should-not (file-exists-p (expand-file-name "beta.txt" root)))
      (should (string-prefix-p "beta.txt" (car (tired-test--trash-entries)))))))

(ert-deftest tired-do-shell-command-appends-the-file-name ()
  "A command without a mark runs once per target, with its name."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let ((result (tired-test--shell-run "wc")))
      (should (equal (car result) '("wc alpha.txt")))
      (should (= 1 (cdr result))))))

(ert-deftest tired-do-shell-command-acts-on-a-collapsed-section ()
  "A section of a collapsed chain runs the command on its file."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (tired-test--write "chain/a/b/file.el" "(defun chain-foo (a) a)\n")
    (tired root)
    (tired-test--goto "chain/a/b/file.el")
    (tired-expand-file)
    (tired-test--goto-section "defun chain-foo")
    (let ((result (tired-test--shell-run "wc")))
      (should (equal (car result) '("wc chain/a/b/file.el")))
      (should (= 1 (cdr result))))))

(ert-deftest tired-do-shell-command-runs-a-star-mark-once ()
  "A `*' mark takes the whole selected file list and runs one command."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (let ((result (tired-test--shell-run "du -sh *")))
      (should (equal (car result) '("du -sh alpha.txt beta.txt")))
      (should (= 1 (cdr result)))
      (should-not tired--selection))))

(ert-deftest tired-do-shell-command-runs-a-question-mark-per-file ()
  "A `?' mark takes one file name, so the command runs once per target."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (should (equal (car (tired-test--shell-run "gzip ?"))
                   '("gzip alpha.txt; gzip beta.txt")))))

(ert-deftest tired-do-shell-command-backgrounds-with-a-trailing-ampersand ()
  "A trailing `&' gives one background job per file and no refresh."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (let ((result (tired-test--shell-run "gzip ? &")))
      (should (equal (car result)
                     '("gzip alpha.txt & gzip beta.txt & wait")))
      (should (= 0 (cdr result))))))

(ert-deftest tired-do-shell-command-backgrounds-the-file-list-once ()
  "A `*' mark with a trailing `&' makes one background job."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (should (equal (car (tired-test--shell-run "du -sh * &"))
                   '("du -sh alpha.txt beta.txt &")))))

(ert-deftest tired-do-shell-command-sequences-a-trailing-semicolon ()
  "A trailing `;' runs the files one after another in one background job."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (tired-select-toggle)
    (tired-test--goto "beta.txt")
    (tired-select-toggle)
    (let ((result (tired-test--shell-run "gzip ?;")))
      (should (equal (car result)
                     '("( gzip alpha.txt; gzip beta.txt ) &")))
      (should (= 0 (cdr result))))))

(ert-deftest tired-do-shell-command-refreshes-after-a-sync-run ()
  "A synchronous command refreshes the listing once."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should (= 1 (cdr (tired-test--shell-run "touch"))))))

(ert-deftest tired-do-shell-command-asks-about-a-bare-mark ()
  "A `*' inside a word stays for the shell, so tired asks first."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (let ((asked nil))
      (cl-letf (((symbol-function 'y-or-n-p)
                 (lambda (&rest _) (setq asked t) nil)))
        (should-error (tired-do-shell-command "ls *.txt") :type 'user-error))
      (should asked))
    (let ((tired-confirm-shell-command nil))
      (should (equal (car (tired-test--shell-run "ls *.txt"))
                     '("ls *.txt alpha.txt"))))))

(ert-deftest tired-do-shell-command-rejects-two-mark-kinds ()
  "Both substitution marks in one command signal a user error."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should-error (tired-do-shell-command "echo * ?") :type 'user-error)))

(ert-deftest tired-do-shell-command-protects-a-leading-dash ()
  "A name that starts with a dash takes a leading `./'."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name "-dash.txt" root) (insert "dash"))
    (tired root)
    (tired-test--goto "-dash.txt")
    (should (equal (car (tired-test--shell-run "rm"))
                   '("rm ./-dash.txt")))))

(ert-deftest tired-do-shell-command-names-an-inserted-subdirectory ()
  "A target below the shown directory takes a relative name."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--goto "inner.txt")
    (should (equal (car (tired-test--shell-run "wc"))
                   '("wc sub/inner.txt")))))

(ert-deftest tired-shell-marks-skip-quotes-in-command-substitution ()
  "A quote inside `$()` does not close the surrounding double quote."
  (should (equal (tired-test--shell-mark-fills
                  "echo \"$(echo \" ? \")\" ?" "F")
                 "echo \"$(echo \" ? \")\" F")))

(ert-deftest tired-shell-marks-stay-inside-single-and-double-quotes ()
  "A mark inside shell quotes reaches the shell untouched."
  (should (equal (tired-test--shell-mark-fills "echo \" ? \" ?" "F")
                 "echo \" ? \" F"))
  (should (equal (tired-test--shell-mark-fills "echo ' ? ' ?" "F")
                 "echo ' ? ' F")))

(ert-deftest tired-do-shell-command-keeps-a-quoted-mark-for-the-shell ()
  "A quoted mark stays quoted and the target name is appended safely."
  (tired-test--with-fixture
    (with-temp-file (expand-file-name "a b.txt" root) (insert "x"))
    (tired root)
    (tired-test--goto "a b.txt")
    (let ((asked nil))
      (cl-letf (((symbol-function 'y-or-n-p)
                 (lambda (&rest _) (setq asked t) t)))
        (let ((result (tired-test--shell-run "echo \" ? \"")))
          (should asked)
          (should (equal (car result)
                         '("echo \" ? \" a\\ b.txt"))))))))

(ert-deftest tired-do-shell-command-quotes-a-newline-file-name ()
  "A quoted mark does not let a newline file name escape the quote."
  (tired-test--with-fixture
    (let ((tired--directory root)
          (path (expand-file-name "x\nid\n" root)))
      (should (equal (tired--shell-command-line "echo ' ? '" (list path)
                                                nil nil)
                     (concat "echo ' ? ' "
                             (shell-quote-argument "x\nid\n")))))))

(ert-deftest tired-shell-marks-fill-every-isolated-mark ()
  "Two marks that one space separates both take the file name."
  (should (equal (tired-test--shell-mark-fills "mv * *" "F") "mv F F"))
  (should (equal (tired-test--shell-mark-fills "cp `?` x" "F") "cp F x"))
  ;; A mark inside the replacement text never fills again.
  (should (equal (tired-test--shell-mark-fills "ls *" "*") "ls *"))
  (should-not (tired--shell-keeps-mark-p "ls *" "*"))
  (should (tired--shell-keeps-mark-p "ls *.txt" "*"))
  (should (tired--shell-keeps-mark-p "ls ?.txt" "?")))

(ert-deftest tired-mode-binds-the-shell-command ()
  "`!' runs the shell command, the way `dired-do-shell-command' does."
  (tired-test--with-fixture
    (tired root)
    (should (eq (key-binding (key-parse "!")) #'tired-do-shell-command))))

(ert-deftest tired-region-delete-acts-on-every-row ()
  "Delete removes every row of the region."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (tired-test--mark-row-range "alpha.txt" "beta.txt")
      (tired-delete)
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should-not (file-exists-p (expand-file-name "beta.txt" root)))
      (should-not (use-region-p)))))

(ert-deftest tired-delete-with-a-nil-delay-deletes-at-once ()
  "A nil delay keeps the old behaviour: one command, no flag."
  (tired-test--with-fixture
    (tired-test--with-trash
      (tired root)
      (should-not tired-delete-delay)
      (tired-test--goto "alpha.txt")
      (tired-delete)
      (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
      (should-not tired--flagged-deletion))))

(ert-deftest tired-delete-with-a-zero-delay-deletes-at-once ()
  "A zero delay deletes at once, so a flag can never wait."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 0))
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
        (should-not tired--flagged-deletion)))))

(ert-deftest tired-delete-now-deletes-at-once-despite-the-delay ()
  "The command removes the target at once and pushes one undo action."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-delete-now)
          (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
          (should-not (tired-test--delete-countdowns scheduled))
          (should-not tired--flagged-deletion)
          (should (equal (mapcar #'car tired--undo-actions)
                         '("delete of 1 entry")))
          (tired-undo)
          (should (file-regular-p (expand-file-name "alpha.txt" root))))))))

(ert-deftest tired-delete-now-keeps-a-pending-deletion ()
  "A row that waits for the countdown stays flagged and stays on disk."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-delete)
          (tired-test--goto "beta.txt")
          (tired-delete-now)
          (should-not (file-exists-p (expand-file-name "beta.txt" root)))
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (should (tired--flagged-deletion-p
                   (expand-file-name "alpha.txt" root)))
          (should (= 2 (length (tired-test--delete-countdowns
                                scheduled)))))))))

(ert-deftest tired-delete-delay-keeps-the-files-until-the-countdown-ends ()
  "A delayed delete flags the row, keeps the file and stores no undo yet."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-delete)
          (should (tired--flagged-deletion-p
                   (expand-file-name "alpha.txt" root)))
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (should-not (tired-test--trash-entries))
          (should-not tired--undo-actions)
          (should (= 1 (length (tired-test--delete-countdowns
                                scheduled)))))))))

(ert-deftest tired-delete-delay-adds-a-second-batch ()
  "A second delete joins the flag set and starts the countdown again."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-delete)
          (tired-test--goto "beta.txt")
          (tired-delete)
          (should (= 2 (length tired--flagged-deletion)))
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (should (file-regular-p (expand-file-name "beta.txt" root)))
          (should (= 2 (length (tired-test--delete-countdowns
                                scheduled)))))))))

(ert-deftest tired-delete-flag-moves-point-to-the-next-entry ()
  "A flag moves point down one row, so a run takes one key per row."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "alpha.txt")
        (tired-delete)
        (should (equal (tired-entry-name (tired--row-at-point))
                       "beta.txt"))))))

(ert-deftest tired-delete-flag-moves-point-past-the-flagged-rows ()
  "A flag of a selection leaves point below every flagged row."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto ".hidden")
        (tired-select-toggle)
        (tired-test--goto "link")
        (tired-select-toggle)
        (tired-test--goto ".hidden")
        (tired-delete)
        (should (equal (tired-entry-name (tired--row-at-point))
                       "alpha.txt"))
        (should (equal (mapcar #'file-name-nondirectory
                               tired--flagged-deletion)
                       '(".hidden" "link")))))))

(ert-deftest tired-delete-flag-skips-an-already-flagged-row ()
  "A deletion flag below point skips a row that an earlier flag holds."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "link")
        (tired-delete)
        (should (equal (tired-entry-name (tired--row-at-point))
                       "alpha.txt"))
        (tired-test--goto ".hidden")
        (tired-delete)
        (should (equal (tired-entry-name (tired--row-at-point))
                       "alpha.txt"))
        (should (equal (mapcar #'file-name-nondirectory
                               tired--flagged-deletion)
                       '("link" ".hidden")))))))

(ert-deftest tired-delete-flag-adds-each-path-once ()
  "A duplicate path in one flag batch lands in the flag set once."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (let ((alpha (expand-file-name "alpha.txt" root))
                (beta (expand-file-name "beta.txt" root)))
            (tired--flag-deletion (list alpha beta alpha))
            (should (equal (sort (mapcar #'file-name-nondirectory
                                         tired--flagged-deletion)
                                 #'string<)
                           '("alpha.txt" "beta.txt")))))))))

(ert-deftest tired-delete-flag-clamps-point-to-the-last-row ()
  "A flag of every row below point stops on the last row."
  (tired-test--with-fixture
    (let ((tired-delete-delay 3))
      (tired-test--with-delete-timers
        (tired root)
        (tired-test--goto "beta.txt")
        (tired-delete)
        (should (equal (tired-entry-name (tired--row-at-point))
                       "beta.txt"))))))

(ert-deftest tired-delete-flagged-removes-exactly-the-flagged-paths ()
  "The countdown removes the flagged rows and no other selected row."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-select-toggle)
          (tired-test--goto "beta.txt")
          (tired-select-toggle)
          (tired-delete)
          (tired-test--goto "sub")
          (tired-select-toggle)
          (should (equal (tired-test--target-names) '("sub")))
          (tired--delete-flagged (current-buffer))
          (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
          (should-not (file-exists-p (expand-file-name "beta.txt" root)))
          (should (file-directory-p (expand-file-name "sub" root)))
          (should (equal (tired-test--target-names) '("sub")))
          (should-not tired--flagged-deletion)
          (should-not tired--delete-timer)
          (should (= 2 (length (tired-test--trash-entries)))))))))

(ert-deftest tired-delete-flagged-pushes-one-undo-action ()
  "One undo action covers the whole countdown, and it restores each path."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-select-toggle)
          (tired-test--goto "beta.txt")
          (tired-select-toggle)
          (tired-delete)
          (tired--delete-flagged (current-buffer))
          (should (= 1 (length tired--undo-actions)))
          (tired-undo)
          (should (equal (tired-test--contents
                          (expand-file-name "alpha.txt" root))
                         "abc"))
          (should (equal (tired-test--contents
                          (expand-file-name "beta.txt" root))
                         (make-string 40 ?x))))))))

(ert-deftest tired-delete-flagged-waits-for-a-minibuffer ()
  "A countdown that ends inside a prompt waits and retries later."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-delete)
          (cl-letf (((symbol-function 'active-minibuffer-window)
                     (lambda () (selected-window))))
            (tired--delete-flagged (current-buffer)))
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (should (tired--flagged-deletion-p
                   (expand-file-name "alpha.txt" root)))
          (should (= 2 (length (tired-test--delete-countdowns
                                scheduled))))
          (tired--delete-flagged (current-buffer))
          (should-not (file-exists-p (expand-file-name "alpha.txt" root)))
          (should-not tired--flagged-deletion))))))

(ert-deftest tired-edit-names-cancels-a-delayed-delete ()
  "An in-place name edit drops the flags and stops the countdown."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-delete)
          (tired-edit-names)
          (should-not tired--flagged-deletion)
          (should-not tired--delete-timer)
          (should (memq timer cancelled))
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (tired-abort-edits))))))

(ert-deftest tired-killing-a-buffer-cancels-a-delayed-delete ()
  "Killing the listing stops the countdown, so no dead buffer deletes."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3))
        (tired-test--with-delete-timers
          (tired root)
          (tired-test--goto "alpha.txt")
          (tired-delete)
          (kill-buffer (current-buffer))
          (should (memq timer cancelled))
          (should (file-regular-p (expand-file-name "alpha.txt" root))))))))

(ert-deftest tired-copy-ignores-a-flagged-row ()
  "A copy acts on the selection alone and leaves the flag set waiting."
  (tired-test--with-fixture
    (tired-test--with-trash
      (let ((tired-delete-delay 3)
            (destination (expand-file-name "out" root)))
        (tired-test--with-delete-timers
          (tired root)
          (make-directory destination)
          (tired-test--goto "alpha.txt")
          (tired-select-toggle)
          (tired-test--goto "beta.txt")
          (tired-select-toggle)
          (tired-delete)
          (tired-test--goto "sub")
          (tired-select-toggle)
          (should (equal (tired-test--target-names) '("sub")))
          (tired-copy destination)
          (should (file-directory-p (expand-file-name "sub" destination)))
          (should-not (file-exists-p (expand-file-name "alpha.txt"
                                                       destination)))
          (should (file-regular-p (expand-file-name "alpha.txt" root)))
          (should (tired--flagged-deletion-p
                   (expand-file-name "alpha.txt" root))))))))

(provide 'tired-file-ops-test)

;;; tired-file-ops-test.el ends here
