;;; tired.el --- Tabulated list directory editor  -*- lexical-binding: t -*-

;; Copyright (C) 2026  Daniel Nagy

;; SPDX-License-Identifier: AGPL-3.0-or-later

;; Author: Daniel Nagy <danielnagy@posteo.de>
;; URL: https://github.com/nagy/tired
;; Version: 0.1.0
;; Keywords: files convenience
;; Package-Requires: ((emacs "31.1"))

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

;; Tired is a directory editor built on `tabulated-list-mode'.  It
;; reads directory contents with Emacs primitives and never parses
;; the output of `ls -l'.
;;
;; Entry points:
;;
;;   M-x tired
;;   M-x tired-other-window
;;
;; `M-x tired-find-file-mode' makes `find-file' visit a directory in a
;; Tired buffer.  The mode starts off, so the user opts in.
;;
;; Key bindings in `tired-mode':
;;
;;   RET     visit the entry at point, or every selected file
;;   o       same, in another window
;;   ^       go to the parent directory
;;   g       refresh the listing
;;   i       insert the children of the directory at point
;;   TAB     insert, expand or fold the subtree at point
;;   e       expand the sections of the file at point
;;   E       collapse the sections of the file at point
;;   j       visit the entry at point, like RET
;;   J       the same, in another window
;;   M-f     visit the file at point literally
;;   M-i     remove the inserted children of the directory at point
;;   s       sort the listing
;;   SPC     toggle selection, then move to the next line
;;   M-SPC   toggle selection of the entry at point
;;   t       toggle the selection of every visible entry
;;   u       clear the selection
;;   ~       show or hide the entries that a regexp hides
;;   N       narrow to the selection, or widen again
;;   A       toggle automatic refresh on directory changes
;;   C       toggle single-child directory collapse
;;   f       narrow the listing while typing a filter
;;   F       remove the filter
;;   .       toggle hidden entries
;;   y       copy the name of the targets
;;   w       copy the full path of the targets
;;   W       copy paths relative to the shown directory
;;   P       copy paths relative to the project root
;;   c       copy the targets into a directory
;;   m       move the targets
;;   D       delete the targets, without a confirmation
;;   !       run a shell command on the targets
;;   +       create a directory
;;   M-t     create an empty file
;;   U       undo the last file operation
;;   q       bury the buffer
;;
;; Related commands:
;;
;;   M-x tired-jump     visit the directory of the current buffer
;;   M-x tired-project  show the root of the current project, and the
;;                      row of the current buffer in it
;;   M-x tired-magit-status  show Magit status for the row at point
;;
;; Export commands:
;;
;;   M-x tired-export-csv   the four listing columns as CSV
;;   M-x tired-export-text  the view with a relative path on every line
;;   M-x tired-export-json  the array that `rclone lsjson' prints
;;
;; An export reads the selection, then the active region, then the
;; whole visible view, and writes a read-only buffer.  Section rows
;; stay out, because a section is not a file.
;;
;; The mode sets `bookmark-make-record-function', so `bookmark-set'
;; records a Tired buffer and `bookmark-jump' restores it, filter and
;; all.
;;
;; The selection is transient.  It lives only in the buffer, it is
;; pruned when entries disappear, and a command that acts on files
;; clears it afterwards.  An active region joins it: mark a row, move
;; with S-<down> or the mouse, and every row in between becomes a
;; selection before the command acts, so one source feeds copy,
;; delete, move, the shell command and the view commands.  A
;; non-empty selection wins over the region, and `u' clears both.
;;
;; A file row opens into sections when a handler claims the file.
;; `tired-file-handlers' maps a regexp on the absolute file name to a
;; function.  The function reads the file in a temporary buffer and
;; returns a list of plists with `:label', `:line', `:level' and
;; `:kind'.  Org files yield headings, Emacs Lisp files yield top-level
;; forms, Rust, Python and Markdown files yield items through
;; tree-sitter, Cargo manifests yield the four dependency and feature
;; tables, SQLite databases yield tables and columns through the
;; built-in `sqlite' support, Parquet files yield their schema, PMTiles
;; archives yield their vector layers, and ELF files yield their section
;; table.  TAB expands a file row,
;; and TAB on a section row folds that section.
;;
;; The Elements column counts the items that a row holds.  A redraw
;; prints the cached number and queues the rest, so one global idle
;; queue reads each file in small steps.  `tired-elements-functions'
;; holds the dissectors, so a user extends the column with
;; `add-hook'.
;;
;; File operations act at once, without a confirmation question.
;; Delete moves each path into `tired-trash-directory', and a copy or
;; a move that replaces a path puts the old path there first.  Each
;; command hands an undo function to `tired-undo-push-functions', so a
;; global undo system can own the action.  While that hook is empty,
;; `tired-undo' pops the action from `tired--undo-actions'.

;;; Code:

(require 'tired-core)
(require 'tired-sections)
(require 'tired-elements)
(require 'tired-file-ops)
(require 'tired-export)

(declare-function recentf-add-file "recentf" (filename))

;;; Entry points

;; The autoload cookies live here, not in the libraries they call, so a
;; `package.el' install loads every library before the first command
;; runs.  A cookie in `tired-core' would generate an autoload that
;; loads that file alone, and then `tired-file-handlers' would name a
;; void section handler and the file commands would signal.

;;;###autoload
(autoload 'tired-undo "tired-file-ops"
  "Reverse the last Tired file operation." t)

;;;###autoload
(autoload 'tired-redo "tired-file-ops"
  "Redo the last Tired file operation that undo reversed." t)

;;;###autoload
(defun tired-noselect (directory)
  "Return a Tired buffer for DIRECTORY, without selecting it."
  (let ((directory (file-name-as-directory (expand-file-name directory))))
    (unless (file-directory-p directory)
      (user-error "Not a directory: %s" directory))
    (let ((buffer (get-buffer-create (tired--buffer-name directory))))
      (with-current-buffer buffer
        (unless (derived-mode-p 'tired-mode)
          (tired-mode))
        (unless (equal tired--directory directory)
          (tired--reset-open-state)
          (setq tired--row-branches [])
          (setq tired--sections (make-hash-table :test #'equal))
          (tired--set-selection nil))
        (setq tired--directory directory)
        (setq default-directory directory)
        ;; A Tired buffer visits no file, so `list-buffers' reads this
        ;; variable for its file column.
        (setq list-buffers-directory directory)
        (tired-refresh)
        (tired--expand-all-when-shown)
        ;; `recentf-mode' records files that a buffer visits, and a
        ;; Tired buffer visits a directory.
        (when (bound-and-true-p recentf-mode)
          (recentf-add-file directory)))
      buffer)))

;;;###autoload
(define-minor-mode tired-find-file-mode
  "Let `find-file' visit a directory in a Tired buffer."
  :global t
  :group 'tired
  (if tired-find-file-mode
      (add-to-list 'find-directory-functions #'tired-noselect)
    (setq find-directory-functions
          (delq #'tired-noselect find-directory-functions))))

(defun tired--show-buffer (buffer action)
  "Show BUFFER through ACTION, select its window and return BUFFER."
  (let ((window (display-buffer buffer
                                (if (consp action)
                                    action
                                  (list action)))))
    (when (window-live-p window)
      (select-window window))
    buffer))

;;;###autoload
(defun tired (directory)
  "Show DIRECTORY in a Tired buffer."
  (interactive
   (list (read-directory-name "Directory: " nil default-directory t)))
  (let ((buffer (tired--show-buffer (tired-noselect directory)
                                    tired-display-buffer-action)))
    (tired--expand-all-in-buffer buffer (selected-window))
    buffer))

;;;###autoload
(defun tired-other-window (directory)
  "Show DIRECTORY in a Tired buffer in another window."
  (interactive
   (list (read-directory-name "Directory: " nil default-directory t)))
  (let ((buffer (switch-to-buffer-other-window (tired-noselect directory))))
    (tired--expand-all-in-buffer buffer (selected-window))
    buffer))

(defun tired--origin-path ()
  "Return the path that the calling buffer shows."
  (declare (side-effect-free t))
  (expand-file-name
   (cond ((derived-mode-p 'tired-mode) tired--directory)
         ((buffer-file-name) (buffer-file-name))
         (t default-directory))))

(declare-function project-current "project" (&optional maybe-prompt directory))

;;;###autoload
(defun tired-project ()
  "Show the root directory of the current project in a Tired buffer."
  (interactive)
  (let ((here (tired--origin-path))
        (buffer (tired (project-root (project-current t)))))
    (with-current-buffer buffer
      (when (tired--reveal-path here)
        (when (eq (window-buffer) (current-buffer))
          (recenter))))
    buffer))

(declare-function magit-status "magit-status" (&optional directory))

;;;###autoload
(defun tired-magit-status ()
  "Show Magit status for the directory at point."
  (declare (modes tired-mode))
  (interactive)
  (unless (fboundp 'magit-status)
    (user-error "Magit is not installed"))
  (tired-run-at-point #'magit-status))

;;;###autoload
(defun tired-jump (&optional other-window)
  "Visit the current buffer's directory in Tired, using OTHER-WINDOW."
  (interactive "P")
  (let* ((here (tired--origin-path))
         (directory-p (file-directory-p here))
         (directory (if (and directory-p (derived-mode-p 'tired-mode))
                        (file-name-directory (directory-file-name here))
                      (if directory-p
                          here
                        (file-name-directory here))))
         (anchor (cond ((derived-mode-p 'tired-mode)
                        (directory-file-name here))
                       (directory-p nil)
                       (t (directory-file-name here))))
         (buffer (if other-window
                     (tired-other-window directory)
                   (tired directory))))
    (with-current-buffer buffer
      (when (tired--goto-path anchor)
        ;; A window that shows another buffer keeps its own point, so
        ;; only the window of the listing recenters.
        (when (eq (window-buffer) (current-buffer))
          (recenter))))
    buffer))

;;; Cache

;; `tired-nixos' is optional, so its cache goes through a declaration
;; and an `fboundp' guard.
(declare-function tired-nixos-clear-cache "tired-nixos" ())

;;;###autoload
(defun tired-clear-caches ()
  "Drop every cached directory size, file size, element count and section."
  (interactive)
  (tired--size-cache-clear)
  (tired--magic-handler-clear)
  (tired--queue-drop-where #'tired--size-walk-job-p)
  (tired-elements-clear-cache)
  (when (fboundp 'tired-nixos-clear-cache)
    (tired-nixos-clear-cache))
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (and (derived-mode-p 'tired-mode)
                 (hash-table-p tired--sections))
        (setq tired--sections (make-hash-table :test #'equal))
        ;; A shown listing reprints its rows, so the new parse reaches
        ;; the screen.  A hidden buffer empties its table alone and
        ;; parses when a redraw reads it.
        (when (get-buffer-window buffer t)
          (setq tired--listing-stamps nil)
          (tired-refresh))))))

;;;###autoload
(defun tired-compute-sizes (&optional force)
  "Fill the shown directory size cache, recomputing every directory with FORCE."
  (declare (modes tired-mode))
  (interactive "P")
  (unless tired--directory
    (user-error "Not in a Tired buffer"))
  (when force
    (setq tired--size-forced (float-time)))
  (let ((tired--size-walk-once t))
    (tired--size-queue)))

;;; Evil integration

;; The definitions below follow `provide', so `(require 'tired)' inside
;; `tired-evil' returns at once instead of loading this file again.

(declare-function tired-evil-mode "tired-evil" (&optional arg))

(defun tired--enable-evil-bindings (&rest _)
  "Turn on `tired-evil-mode' when the evil library is present."
  (when (and (featurep 'evil)
             (require 'tired-evil nil t))
    (remove-hook 'after-load-functions #'tired--enable-evil-bindings)
    (tired-evil-mode 1)))

;; The hook below runs at the end of this very load too, so a user
;; with evil already loaded takes the bindings at once, and a user who
;; loads Tired first waits for the evil library to arrive.
(add-hook 'after-load-functions #'tired--enable-evil-bindings)

;;; Embark integration

;; Embark reads the thing at point for its file target, but its two
;; built-in finders ask `ffap-file-at-point' and that function resolves
;; the printed text against `default-directory'.  A row inside an
;; inserted directory names a file below that directory, so ffap answers
;; nil there, and a chain component names a path that ffap never reads.
;; The finder below answers the thing at point and its bounds alone, so
;; Embark agrees with `thing-at-point'.

(defvar embark-target-finders)

(defun tired--embark-file-target ()
  "Return the Embark file target for the row at point, or nil."
  (when-let* ((path (tired--filename-at-point))
              (bounds (tired--filename-bounds)))
    (cons 'file (cons path bounds))))

(defun tired--install-embark-targets ()
  "Point `embark-target-finders' at the Tired file target."
  (when (boundp 'embark-target-finders)
    (setq-local embark-target-finders
                (cons #'tired--embark-file-target
                      (delq #'tired--embark-file-target
                            (remq 'embark-target-guess-file-at-point
                                  (remq 'embark-target-file-at-point
                                        embark-target-finders)))))))

(defun tired--enable-embark-targets (&rest _)
  "Install the Tired finder in every Tired buffer."
  (when (featurep 'embark)
    (remove-hook 'after-load-functions #'tired--enable-embark-targets)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (derived-mode-p 'tired-mode)
          (tired--install-embark-targets))))))

(add-hook 'tired-mode-hook #'tired--install-embark-targets)

;; The hook below runs at the end of this very load too, so a user with
;; Embark already loaded takes the finder at once, and a user who loads
;; Tired first waits for the Embark library to arrive.
(add-hook 'after-load-functions #'tired--enable-embark-targets)

(provide 'tired)

;;; tired.el ends here
