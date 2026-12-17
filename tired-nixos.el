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
  "When non-nil, show the package outputs of the flake of a directory.
The rows appear below the directory listing, after one empty line,
and only in the buffer of a root directory that holds `flake.nix'.
Each row reads like a symbolic link to the nix store, and a package
that fails to evaluate prints no row.  The rows appear after the
evaluation of the flake ends, because the call rides the idle queue
of `tired-queue-reprint-delay'."
  :type 'boolean
  :group 'tired)

(cl-defstruct (tired-nixos--flake (:constructor tired-nixos--flake-create))
  "The flake outputs of one listed directory.
DIRECTORY is the absolute name of the root directory.  STAMP is the
modification time of its `flake.nix' when the job started.  STATUS is
`pending' while the job waits or `done' when it ends.  PACKAGES maps a
package name to its store path, or to nil for a package that failed
to evaluate.  ERROR is the error output of the whole flake, empty
when the evaluation succeeded."
  directory
  stamp
  status
  packages
  error)

(defvar-local tired-nixos--cache nil
  "Hash table of the flake records of this buffer, keyed by directory.
`tired-nixos--record' fills one entry per root directory, and the
buffer holds the store paths that its rows print.")

(defun tired-nixos--stamp (directory)
  "Return the stamp of the flake in DIRECTORY, or nil.
The stamp pairs the modification time of `flake.nix' with the one of
`flake.lock', so an edited flake and a `nix flake update' both drop a
record.  A directory without `flake.nix' has no stamp, so no record
of it stays current."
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
  "Queue an idle evaluation of the flake in DIRECTORY under STAMP.
Return the record that the cache holds until the job ends.  The job
keeps that same record as its data, so a redraw that runs before the
evaluation ends reads `pending' and prints no row.  A job that
already waits for DIRECTORY takes the current buffer as one more
owner, so one evaluation serves every listing of that directory."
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
  "Return non-nil when the flake of DIRECTORY is current in RECORD.
STAMP is the stamp of the flake at this redraw.  A `pending' record
whose job left the queue is stale, because no step will ever fill it,
so the next redraw starts a new job instead of waiting forever."
  (declare (side-effect-free t))
  (and record
       (equal (tired-nixos--flake-stamp record) stamp)
       (or (not (eq (tired-nixos--flake-status record) 'pending))
           (tired--queue-job 'flake directory))))

(defun tired-nixos--record (directory)
  "Return the current flake record of DIRECTORY, queueing a job if needed.
A record whose stamp still matches costs no call.  An edited
`flake.nix' or a new `flake.lock' drops the record, so the rows of the
new flake print and a failure that the edit fixed returns."
  (let* ((stamp (tired-nixos--stamp directory))
         (record (gethash directory (tired-nixos--cache-table))))
    (if (tired-nixos--record-current-p directory record stamp)
        record
      (puthash directory (tired-nixos--queue directory stamp)
               (tired-nixos--cache-table)))))

(defun tired-nixos--load-nixos-error ()
  "Load nixos.el when no other load provided it.
Return nil when it answers `nixos-flake-package-paths', and the
error string that stops an evaluation otherwise.  A load that
signals reaches the caller's handler, which stores its message."
  (unless (fboundp 'nixos-flake-package-paths)
    (require 'nixos nil t))
  (cond
   ((fboundp 'nixos-flake-package-paths) nil)
   ((featurep 'nixos) "nixos.el holds no nixos-flake-package-paths")
   (t "nixos.el is not installed")))

(defun tired-nixos--advance (job)
  "Evaluate the flake of JOB in one step and store its package outputs.
A step that signals finishes the job with the error string, so one
broken flake never stops the shared idle queue.  Binds
`default-directory' to the flake, so the child process starts in a
directory that lives: the queue timer runs in whatever buffer the
user happens to sit in."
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
  "Store the finished record of JOB in the cache of its buffers.
Every buffer that waited reads the same record object, so a redraw
after this call prints the rows.  The buffers wait for a repaint.  An
error output reaches the user as one warning per evaluation, because
the row alone cannot explain a flake that evaluated to nothing."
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
  "Return the listing row that shows package NAME with its store PATH.
The row reads like a symbolic link: LINK carries PATH, so the name
cell prints the arrow and the shortened target, TYPE leaves the size
cell empty, and every command reads PATH as the file of the row."
  (declare (side-effect-free t))
  (tired--entry-create
   :name name
   :path path
   :type 'symlink
   :link path
   :mode "lrwxrwxrwx"))

(defun tired-nixos--rows (record)
  "Return the listing rows that RECORD adds, or nil without a package.
The first row is nil, which prints one blank line between the
directory listing and the group.  The packages sort by name, because
the group stands outside `tired--sort-key'."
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
  "Return the rows that the flake of DIRECTORY adds to the listing.
DIRECTORY is the root of the listing.  The group appears alone in a
root directory that holds `flake.nix', and it stays out of a filtered
or narrowed listing, because the rows stand outside the tree that
those commands change."
  (when (and tired-nixos-flake-packages
             (null tired--filter)
             (null tired--narrowed)
             (file-exists-p (expand-file-name "flake.nix" directory)))
    (let ((record (tired-nixos--record directory)))
      (when (eq (tired-nixos--flake-status record) 'done)
        (tired-nixos--rows record)))))

(defun tired-nixos-clear-cache ()
  "Drop every flake record and queue the evaluations again.
`tired-clear-caches' calls this, so a manual clear reaches the store
paths of every listing as it reaches the sizes and the counts.  The
next redraw of a root directory starts a new job."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (derived-mode-p 'tired-mode)
        (setq tired-nixos--cache nil))))
  (tired--queue-drop-where
   (lambda (job) (eq (tired--job-kind job) 'flake))))

(add-to-list 'tired-extra-row-functions #'tired-nixos--extra-rows)

(provide 'tired-nixos)

;;; tired-nixos.el ends here
