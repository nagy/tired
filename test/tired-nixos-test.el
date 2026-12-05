;;; tired-nixos-test.el --- ERT tests for the flake package rows  -*- lexical-binding: t -*-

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

;; Tests for the optional `tired-nixos' library: the group below the
;; listing, the blank separator, the failed package that prints no row,
;; the buffer-local cache and the `flake.nix' stamp.  Every test stubs
;; `nixos-flake-package-paths', so the suite runs no nix call and
;; needs neither nixos.el nor the nix CLI.  The suite flushes the idle
;; queue by hand, because batch Emacs runs no timer.

;;; Code:

(require 'ert)

(require 'cl-lib)

(require 'seq)

(require 'tired-test-helper)

(require 'tired-nixos)

(defun tired-test--nixos-table (&rest pairs)
  "Return a package table built from PAIRS of NAME and PATH.
A nil PATH marks a package that failed to evaluate."
  (let ((table (make-hash-table :test 'equal)))
    (cl-loop for (name path) on pairs by #'cddr
             do (puthash name path table))
    table))

(defun tired-test--nixos-stub (result &optional calls)
  "Return a stub of `nixos-flake-package-paths' that answers RESULT.
CALLS, when non-nil, is a cons whose car counts the calls."
  (lambda (&rest _arguments)
    (when calls
      (setcar calls (1+ (car calls))))
    result))

(defun tired-test--nixos-write-flake (directory)
  "Write a minimal `flake.nix' into DIRECTORY."
  (with-temp-file (expand-file-name "flake.nix" directory)
    (insert "{ outputs = _: { }; }\n")))

(defun tired-test--nixos-rows ()
  "Return the printed rows of the listing, in display order."
  (mapcar #'car (tired--visible-rows)))

(defun tired-test--nixos-names ()
  "Return the names of the printed entry rows of the listing."
  (mapcar #'tired-entry-name (tired--visible-entries)))

(ert-deftest tired-nixos-flake-packages-print-below-the-listing ()
  "The group follows one blank line, and a failed package prints no row."
  (tired-test--with-fixture
    (let ((calls (list 0))
          (table (tired-test--nixos-table
                  "hello" "/nix/store/aaaa-hello"
                  "tree" nil))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub (cons table "") calls)))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 1 (car calls)))
          (let* ((rows (tired-test--nixos-rows))
                 (package (car (last rows)))
                 (blank (nth (- (length rows) 2) rows)))
            ;; One blank row separates the group from the listing.
            (should (null blank))
            ;; The package row reads like a symbolic link to the store.
            (should (eq (tired-entry-type package) 'symlink))
            (should (equal (tired-entry-name package) "hello"))
            (should (equal (tired-entry-path package)
                           "/nix/store/aaaa-hello"))
            (should (equal (tired-entry-link package)
                           "/nix/store/aaaa-hello"))
            (should (string-match-p
                     " -> /nix/store/aaaa-hello\\'"
                     (substring-no-properties (tired--name-cell package))))
            ;; A symbolic link shows no size and no date.
            (should (equal (aref (tired--row package 0) 1) ""))
            (should (equal (aref (tired--row package 0) 3) ""))
            (should-not (member "tree" (tired-test--nixos-names)))
            ;; The blank line reaches the printed buffer.
            (tired-test--goto "hello")
            (forward-line -1)
            (should (string-blank-p
                     (buffer-substring-no-properties
                      (line-beginning-position) (line-end-position))))))))))

(ert-deftest tired-nixos-failed-package-stays-in-the-cache ()
  "A failed package holds a nil path, so a redraw reads it for free."
  (tired-test--with-fixture
    (let ((calls (list 0))
          (table (tired-test--nixos-table "tree" nil))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub (cons table "") calls)))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 1 (car calls)))
          (should-not (member "tree" (tired-test--nixos-names)))
          (should (hash-table-contains-p
                   "tree" (tired-nixos--flake-packages
                           (gethash root tired-nixos--cache))))
          (tired--redraw)
          (should (= 1 (car calls))))))))

(ert-deftest tired-nixos-no-package-prints-no-blank-line ()
  "A flake without a package adds no row and no separator."
  (tired-test--with-fixture
    (let ((calls (list 0))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub
                  (cons (tired-test--nixos-table) "") calls)))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 1 (car calls)))
          (should-not (seq-some #'null (tired-test--nixos-rows))))))))

(ert-deftest tired-nixos-option-off-queues-no-job ()
  "A nil option costs no nix call, flake.nix or not."
  (tired-test--with-fixture
    (tired-test--nixos-write-flake root)
    (with-current-buffer (tired-noselect root)
      (should-not (tired-test--queued-jobs 'flake)))))

(ert-deftest tired-nixos-directory-without-flake-queues-no-job ()
  "A directory without flake.nix gets no group, even with the option on."
  (tired-test--with-fixture
    (let ((tired-nixos-flake-packages t))
      (with-current-buffer (tired-noselect root)
        (should-not (tired-test--queued-jobs 'flake))
        (should-not (seq-some #'null (tired-test--nixos-rows)))))))

(ert-deftest tired-nixos-edited-flake-evaluates-again ()
  "A newer flake.nix drops the record, so its packages print again."
  (tired-test--with-fixture
    (let ((calls (list 0))
          (table (tired-test--nixos-table "hello" "/nix/store/aaaa-hello"))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub (cons table "") calls)))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 1 (car calls)))
          (set-file-times (expand-file-name "flake.nix" root)
                          (time-add (current-time) 60))
          (tired--redraw)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 2 (car calls))))))))

(ert-deftest tired-nixos-clear-caches-evaluates-again ()
  "`tired-clear-caches' drops the record, so the next redraw calls again."
  (tired-test--with-fixture
    (let ((calls (list 0))
          (table (tired-test--nixos-table "hello" "/nix/store/aaaa-hello"))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub (cons table "") calls)))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 1 (car calls)))
          (tired-clear-caches)
          (should-not tired-nixos--cache)
          (tired--redraw)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 2 (car calls))))))))

(ert-deftest tired-nixos-filtered-listing-hides-the-group ()
  "A filter or a narrow snapshot leaves the group out."
  (tired-test--with-fixture
    (let ((calls (list 0))
          (table (tired-test--nixos-table "hello" "/nix/store/aaaa-hello"))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub (cons table "") calls)))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (member "hello" (tired-test--nixos-names)))
          (setq tired--filter "alpha")
          (should-not (member "hello" (tired-test--nixos-names)))
          (setq tired--filter nil
                tired--narrowed (list (expand-file-name "alpha.txt" root)))
          (should-not (member "hello" (tired-test--nixos-names))))))))

(ert-deftest tired-nixos-missing-nix-result-prints-no-row ()
  "A missing nix executable finishes the job with an error and no row."
  (tired-test--with-fixture
    (let ((tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub nil))
                ((symbol-function 'display-warning) #'ignore))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (should-not (seq-some #'null (tired-test--nixos-rows)))
          (should (equal (tired-nixos--flake-error
                          (gethash root tired-nixos--cache))
                         "no nix executable")))))))

(ert-deftest tired-nixos-signalling-step-keeps-the-queue ()
  "A step that signals finishes its job and leaves the others alone."
  (tired-test--with-fixture
    (let ((tired-nixos-flake-packages t)
          (warnings 0)
          (other-done nil))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (lambda (&rest _arguments) (error "Boom")))
                ((symbol-function 'display-warning)
                 (lambda (&rest _arguments) (setq warnings (1+ warnings)))))
        (with-current-buffer (tired-noselect root)
          (tired--queue-enqueue
           (tired--job-create
            :kind 'dummy :key "dummy" :step (lambda (_job)
                                              (setq other-done t)
                                              :done)))
          (tired-test--flush-sizes)
          (tired--redraw)
          ;; The step failed alone: the other job ran and no flake job
          ;; waits.
          (should other-done)
          (should-not (tired--queue-job 'flake root))
          ;; The record is done with the error, and it warned once.
          (let ((record (gethash root tired-nixos--cache)))
            (should (eq (tired-nixos--flake-status record) 'done))
            (should (string-match-p "Boom" (tired-nixos--flake-error record))))
          (should (= 1 warnings))
          (tired--redraw)
          (should (= 1 warnings)))))))

(ert-deftest tired-nixos-stale-pending-record-queues-again ()
  "A pending record whose job left the queue starts a new job."
  (tired-test--with-fixture
    (let ((calls (list 0))
          (table (tired-test--nixos-table "hello" "/nix/store/aaaa-hello"))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub (cons table "") calls)))
        (with-current-buffer (tired-noselect root)
          ;; The queue was emptied under a pending record, as a dropped
          ;; job leaves it.
          (setq tired--queue-jobs nil)
          (clrhash tired--queue-index)
          (puthash root (tired-nixos--flake-create
                         :directory root
                         :stamp (tired-nixos--stamp root)
                         :status 'pending
                         :error "")
                   tired-nixos--cache)
          (tired--redraw)
          (should (tired--queue-job 'flake root))
          (tired-test--flush-sizes)
          (tired--redraw)
          (should (= 1 (car calls)))
          (should (member "hello" (tired-test--nixos-names))))))))

(ert-deftest tired-nixos-point-on-the-blank-line-survives-a-redraw ()
  "A redraw keeps point on the blank line that holds no row."
  (tired-test--with-fixture
    (let ((table (tired-test--nixos-table "hello" "/nix/store/aaaa-hello"))
          (tired-nixos-flake-packages t))
      (tired-test--nixos-write-flake root)
      (cl-letf (((symbol-function 'nixos-flake-package-paths)
                 (tired-test--nixos-stub (cons table ""))))
        (with-current-buffer (tired-noselect root)
          (tired-test--flush-sizes)
          (tired--redraw)
          (tired-test--goto "hello")
          (forward-line -1)
          (should-not (tired--row-at-point))
          (let ((line (line-number-at-pos)))
            (tired--redraw)
            (should (= line (line-number-at-pos)))
            (should-not (tired--row-at-point))))))))

(ert-deftest tired-nixos-package-row-expands-its-store-directory ()
  "A package row expands the store path that it names.
The row stands outside the entry tree, so `tired--display-rows' must
walk the children of the inserted path below the row itself."
  (tired-test--with-fixture
    (let* ((store (file-name-as-directory (make-temp-file "tired-store-" t)))
           (table (tired-test--nixos-table "hello" store))
           (tired-nixos-flake-packages t))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "bin" store) (insert "x"))
            (tired-test--nixos-write-flake root)
            (cl-letf (((symbol-function 'nixos-flake-package-paths)
                       (tired-test--nixos-stub (cons table ""))))
              (with-current-buffer (tired-noselect root)
                (tired-test--flush-sizes)
                (tired--redraw)
                (tired-test--goto "hello")
                (tired-toggle-subdir)
                (should (tired--inserted-p store))
                (let ((last (car (last (tired--visible-rows)))))
                  (should (equal (tired-entry-name (car last)) "bin"))
                  (should (= 1 (cdr last)))))))
        (ignore-errors (delete-directory store t))))))

(ert-deftest tired-nixos-package-row-collapses-its-store-directory ()
  "A second toggle removes the children below the package row."
  (tired-test--with-fixture
    (let* ((store (file-name-as-directory (make-temp-file "tired-store-" t)))
           (table (tired-test--nixos-table "hello" store))
           (tired-nixos-flake-packages t))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "bin" store) (insert "x"))
            (tired-test--nixos-write-flake root)
            (cl-letf (((symbol-function 'nixos-flake-package-paths)
                       (tired-test--nixos-stub (cons table ""))))
              (with-current-buffer (tired-noselect root)
                (tired-test--flush-sizes)
                (tired--redraw)
                (tired-test--goto "hello")
                (tired-toggle-subdir)
                (should (member "bin" (tired-test--nixos-names)))
                (tired-test--goto "hello")
                (tired-toggle-subdir)
                (should-not (tired--inserted-p store))
                (should-not (member "bin" (tired-test--nixos-names))))))
        (ignore-errors (delete-directory store t))))))

(ert-deftest tired-nixos-package-rows-name-one-store-path ()
  "Two package attributes may name one store path.
`TAB' expands the row at point, the twin row shows the children on
its own, and a key below one of them expands the store directory
under both while point stays where it was."
  (tired-test--with-fixture
    (let* ((store (directory-file-name (make-temp-file "tired-store-" t)))
           (names (lambda ()
                    (seq-filter (lambda (name) (not (equal name "bin")))
                                (tired-test--nixos-names))))
           (table (tired-test--nixos-table "default" store "tired" store))
           (tired-nixos-flake-packages t))
      (unwind-protect
          (progn
            (with-temp-file (expand-file-name "bin" store) (insert "x"))
            (make-directory (expand-file-name "share/emacs/native-lisp" store)
                            t)
            (make-directory (expand-file-name "share/emacs/site-lisp" store)
                            t)
            (tired-test--nixos-write-flake root)
            (cl-letf (((symbol-function 'nixos-flake-package-paths)
                       (tired-test--nixos-stub (cons table ""))))
              (with-current-buffer (tired-noselect root)
                (tired-test--flush-sizes)
                (tired--redraw)
                (tired-test--goto "tired")
                (tired-toggle-subdir)
                (should (tired--inserted-p store))
                (should (equal (tired-entry-name (tired--row-at-point))
                               "tired"))
                (should (equal (last (funcall names) 2)
                               '("tired" "share/emacs")))
                (tired-test--goto "default")
                (tired-toggle-subdir)
                (should (equal (last (funcall names) 4)
                               '("default" "share/emacs"
                                 "tired" "share/emacs")))
                ;; The key on the second copy reaches the store path
                ;; that both rows show, and point stays on that copy.
                (tired-test--goto "share/emacs" 2)
                (tired-toggle-subdir)
                (should (equal (last (funcall names) 8)
                               '("default" "share/emacs" "native-lisp"
                                 "site-lisp" "tired" "share/emacs"
                                 "native-lisp" "site-lisp")))
                (should (= 2 (tired-test--row-occurrence (point)))))))
        (ignore-errors (delete-directory store t))))))

(provide 'tired-nixos-test)

;;; tired-nixos-test.el ends here
