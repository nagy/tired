;;; tired-nixos.el --- Nix flake packages in a Tired listing  -*- lexical-binding: t -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy
;; URL: https://github.com/nagy/tired
;; Version: 0.1.0
;; Keywords: files convenience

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

;; This file is optional.  It appends the packages of the flake that
;; the listed root directory holds below the directory listing, after
;; one empty line, and prints each package the way a symbolic link to
;; the nix store prints: the name, an arrow and the store path.
;;
;;   (require 'tired-nixos)
;;   (setopt tired-nixos-flake-packages t)
;;
;; The listing prints first and the group follows when the evaluation
;; ends, because the call rides the idle queue of Tired.  A package
;; that fails to evaluate prints no row, so a broken attribute never
;; hides the packages beside it.  The group appears in the buffer of
;; the directory that holds `flake.nix' alone, and a filtered or
;; narrowed listing hides it.
;;
;; The store paths come from nixos.el and its
;; `nixos-flake-package-paths', so this file holds no nix call.  No
;; package is built: the arrow shows the path that a build would
;; produce, and a path that no build reached names no file on the
;; disk yet.
;;
;; Design notes for a change in this file:
;;
;; - One job per directory rides the idle queue, and the record is the
;;   data of that job, so a redraw that runs before the evaluation
;;   ends reads a `pending' record and prints no row.  A second
;;   listing of one directory joins the running job.
;; - `tired-nixos--cache' is buffer-local and keyed by the root
;;   directory.  A record keeps the stamp of `flake.nix' and of
;;   `flake.lock', so an edited flake and a `nix flake update' both
;;   evaluate again and an unchanged flake prints the same rows without
;;   a second call.  A file that another file of the flake imports stays
;;   unseen, because no stamp names it.
;; - The rows stand outside the entry tree, so they join the listing
;;   through `tired-extra-row-functions' and no core code names this
;;   file.  Loading the file alone adds one `file-exists-p' call to the
;;   redraw of a root directory.
;; - A failed package stays in the record as a name with no path, so a
;;   repaint reads the failure and never evaluates it again.  Only the
;;   `flake.nix' stamp drops it.
;; - `nixos.el' is optional, so this file loads none of it.  The step
;;   requires it when a job runs, and a missing or broken nixos.el
;;   finishes the job with the error string and no row.

;;; Code:

(require 'cl-lib)

(require 'tired)

(declare-function nixos-flake-package-paths "nixos" (ref &optional system))

(defcustom tired-nixos-flake-packages nil
  "When non-nil, show the package outputs of the flake of a directory."
  :type 'boolean
  :group 'tired)

(cl-defstruct (tired-nixos--flake (:constructor tired-nixos--flake-create))
  "The flake outputs of one listed directory."
  directory
  stamp
  status
  packages
  error)

(defvar-local tired-nixos--cache nil
  "Hash table of the flake records of this buffer, keyed by directory.")

(defun tired-nixos--stamp (directory)
  "Return the stamp of the flake in DIRECTORY, or nil."
  (declare (side-effect-free t))
  (let ((flake (file-attributes (expand-file-name "flake.nix" directory)))
        (lock (file-attributes (expand-file-name "flake.lock" directory))))
    (when flake
      (list (file-attribute-modification-time flake)
            (and lock (file-attribute-modification-time lock))))))

(defun tired-nixos--cache-table ()
  "Return the cache table of the current buffer, making one when needed."
  (unless (hash-table-p tired-nixos--cache)
    (setq tired-nixos--cache (make-hash-table :test #'equal)))
  tired-nixos--cache)

(defun tired-nixos--queue (directory stamp)
  "Queue an idle evaluation of the flake in DIRECTORY under STAMP."
  (if-let* ((job (tired--queue-job 'flake directory)))
      (progn
        (tired--queue-adopt job (current-buffer))
        (tired--job-data job))
    (let ((record (tired-nixos--flake-create
                   :directory directory
                   :stamp stamp
                   :status 'pending
                   :error "")))
      (tired--queue-enqueue
       (tired--job-create
        :kind 'flake
        :key directory
        :step #'tired-nixos--advance
        :finish #'tired-nixos--finish
        :budget nil
        :owners (list (current-buffer))
        :data record))
      record)))

(defun tired-nixos--record-current-p (directory record stamp)
  "Return non-nil when DIRECTORY's flake is current in RECORD at STAMP."
  (declare (side-effect-free t))
  (and record
       (equal (tired-nixos--flake-stamp record) stamp)
       (or (not (eq (tired-nixos--flake-status record) 'pending))
           (tired--queue-job 'flake directory))))

(defun tired-nixos--record (directory)
  "Return the current flake record of DIRECTORY, queueing a job if needed."
  (let* ((stamp (tired-nixos--stamp directory))
         (record (gethash directory (tired-nixos--cache-table))))
    (if (tired-nixos--record-current-p directory record stamp)
        record
      (puthash directory (tired-nixos--queue directory stamp)
               (tired-nixos--cache-table)))))

(defun tired-nixos--load-nixos-error ()
  "Load nixos.el when no other load provided it."
  (unless (fboundp 'nixos-flake-package-paths)
    (require 'nixos nil t))
  (cond
   ((fboundp 'nixos-flake-package-paths) nil)
   ((featurep 'nixos) "nixos.el holds no nixos-flake-package-paths")
   (t "nixos.el is not installed")))

(defun tired-nixos--advance (job)
  "Evaluate the flake of JOB in one step and store its package outputs."
  (let ((record (tired--job-data job)))
    (condition-case err
        (let ((failure (tired-nixos--load-nixos-error)))
          (unless failure
            (let* ((directory (tired-nixos--flake-directory record))
                   (default-directory directory)
                   (result (nixos-flake-package-paths directory)))
              (if result
                  (setf (tired-nixos--flake-packages record) (car result)
                        failure (or (cdr result) ""))
                (setq failure "no nix executable"))))
          (setf (tired-nixos--flake-error record) failure
                (tired-nixos--flake-status record) 'done)
          :done)
      (error
       (setf (tired-nixos--flake-error record) (error-message-string err)
             (tired-nixos--flake-status record) 'done)
       :done))))

(defun tired-nixos--finish (job)
  "Store the finished record of JOB in the cache of its buffers."
  (let ((record (tired--job-data job)))
    (unless (string-empty-p (or (tired-nixos--flake-error record) ""))
      (display-warning
       'tired
       (format "Flake outputs failed for %s: %s"
               (abbreviate-file-name (tired-nixos--flake-directory record))
               (tired-nixos--flake-error record))
       :warning))
    (dolist (owner (tired--job-owners job))
      (when (buffer-live-p owner)
        (with-current-buffer owner
          (puthash (tired-nixos--flake-directory record) record
                   (tired-nixos--cache-table)))))
    (tired--queue-mark-dirty (tired--job-owners job))))

(defun tired-nixos--entry (name path)
  "Return the listing row that shows package NAME with its store PATH."
  (declare (side-effect-free t))
  (tired--entry-create
   :name name
   :path path
   :type 'symlink
   :link path
   :mode "lrwxrwxrwx"))

(defun tired-nixos--rows (record)
  "Return the listing rows that RECORD adds, or nil without a package."
  (declare (side-effect-free t))
  (let ((packages (tired-nixos--flake-packages record))
        (rows nil))
    (when (hash-table-p packages)
      (maphash (lambda (name path)
                 (when (stringp path)
                   (push (cons (tired-nixos--entry name path) 0) rows)))
               packages))
    (when rows
      (cons (cons nil 0)
            (sort rows
                  (lambda (a b)
                    (string-lessp (tired-entry-name (car a))
                                  (tired-entry-name (car b)))))))))

(defun tired-nixos--extra-rows (directory)
  "Return the rows that the flake of DIRECTORY adds to the listing."
  (when (and tired-nixos-flake-packages
             (null tired--filter)
             (null tired--narrowed)
             (file-exists-p (expand-file-name "flake.nix" directory)))
    (let ((record (tired-nixos--record directory)))
      (when (eq (tired-nixos--flake-status record) 'done)
        (tired-nixos--rows record)))))

(defun tired-nixos-clear-cache ()
  "Drop every flake record and queue the evaluations again."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (derived-mode-p 'tired-mode)
        (setq tired-nixos--cache nil))))
  (tired--queue-drop-where
   (lambda (job) (eq (tired--job-kind job) 'flake))))

(add-to-list 'tired-extra-row-functions #'tired-nixos--extra-rows)

(provide 'tired-nixos)

;;; tired-nixos.el ends here
