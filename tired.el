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
;; tables, and
;; SQLite databases yield tables and columns through the built-in
;; `sqlite' support.  TAB expands a file row, and TAB on a section row
;; folds that section.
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

(defun tired--buffer-name (directory)
  "Return the Tired buffer name for DIRECTORY."
  (declare (side-effect-free t))
  (format "Tired: %s" (abbreviate-file-name directory)))

;;;###autoload
(defun tired-noselect (directory)
  "Return a Tired buffer for DIRECTORY, without selecting it.
The buffer name depends on DIRECTORY, so a second call reuses the
same buffer.  The buffer gets DIRECTORY as `default-directory' and
as `list-buffers-directory', so `list-buffers' names the directory
in its file column.  The buffer also tries the whole-tree expansion
once a window shows it, as `tired-expand-all-if-fits' says."
  (let ((directory (file-name-as-directory (expand-file-name directory))))
    (unless (file-directory-p directory)
      (user-error "Not a directory: %s" directory))
    (let ((buffer (get-buffer-create (tired--buffer-name directory))))
      (with-current-buffer buffer
        (unless (derived-mode-p 'tired-mode)
          (tired-mode))
        (unless (equal tired--directory directory)
          (setq tired--inserted (make-hash-table :test #'equal))
          (setq tired--row-branches [])
          (setq tired--expanded (make-hash-table :test #'equal))
          (setq tired--sections (make-hash-table :test #'equal))
          (setq tired--folded (make-hash-table :test #'equal))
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
  "Let `find-file' visit a directory in a Tired buffer.
Turning the mode on puts `tired-noselect' into
`find-directory-functions'.  Turning it off takes that function out
again, so `find-file' falls back to Dired.  The mode starts off, so
no command changes without the user's consent."
  :global t
  :group 'tired
  (if tired-find-file-mode
      (add-to-list 'find-directory-functions #'tired-noselect)
    (setq find-directory-functions
          (delq #'tired-noselect find-directory-functions))))

(defun tired--show-buffer (buffer action)
  "Show BUFFER through ACTION, select its window and return BUFFER.
Select the window that `display-buffer' chose, so `tired-jump' can
move point in the listing after the call.  The command returns the
buffer, as `dired' does, also when ACTION picks no window.  A value
that is not a cons cell becomes a one-element function list, for
`display-buffer' reads such a value as a request for another
window."
  (let ((window (display-buffer buffer
                                (if (consp action)
                                    action
                                  (list action)))))
    (when (window-live-p window)
      (select-window window))
    buffer))

;;;###autoload
(defun tired (directory)
  "Show DIRECTORY in a Tired buffer.
Interactively, offer `default-directory' as the default.  This
command is the short way to open a listing, in the manner of
`dired'.  The listing goes through `tired-display-buffer-action'."
  (interactive
   (list (read-directory-name "Directory: " nil default-directory t)))
  (let ((buffer (tired--show-buffer (tired-noselect directory)
                                    tired-display-buffer-action)))
    (tired--expand-all-in-buffer buffer (selected-window))
    buffer))

;;;###autoload
(defun tired-other-window (directory)
  "Show DIRECTORY in a Tired buffer in another window.
Select the Tired window, the way `dired-other-window' does.  When
the command must split the current window, the user options
`split-height-threshold' and `split-width-threshold' decide whether
the split runs horizontally or vertically."
  (interactive
   (list (read-directory-name "Directory: " nil default-directory t)))
  (let ((buffer (switch-to-buffer-other-window (tired-noselect directory))))
    (tired--expand-all-in-buffer buffer (selected-window))
    buffer))

(defun tired--origin-path ()
  "Return the path that the calling buffer shows.
In a Tired buffer, the listed directory.  In a buffer that visits a
file, that file.  Elsewhere, `default-directory'."
  (expand-file-name
   (cond ((derived-mode-p 'tired-mode) tired--directory)
         ((buffer-file-name) (buffer-file-name))
         (t default-directory))))

(declare-function project-current "project" (&optional maybe-prompt directory))

;;;###autoload
(defun tired-project ()
  "Show the root directory of the current project in a Tired buffer.
The command mirrors `project-dired'.  Point goes to the row of the
calling buffer, the way `tired-jump' moves it, and the directories
that hide that row expand, so the row shows.  A row that the listing
keeps out, because a hidden rule, the filter or a directory that left
the disk drops it, leaves point on the first line.  It asks for a
project when the current directory belongs to none, so
`M-x tired-project' still opens a listing outside a project.  The
buffer goes through `tired-display-buffer-action', as `tired' does,
and the command returns that buffer."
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
  "Show Magit status for the directory at point.
A directory row runs `magit-status' in that directory, so a repository
inside it wins over one that holds it.  A file row runs it in the
directory that holds the file, and a collapsed row in the chain
component under point.  Point on no row runs it in the listed
directory.  Magit itself walks up to the repository root, so a
directory without a repository shows the one around it.  The mode
menu and the context menu reach the command, and no key does."
  (interactive)
  (unless (fboundp 'magit-status)
    (user-error "Magit is not installed"))
  (tired-run-at-point #'magit-status))

;;;###autoload
(defun tired-jump (&optional other-window)
  "Visit the directory of the current buffer in a Tired buffer.
In a Tired buffer, visit the parent directory and put point on the
directory that was shown.  A parent listing that folds that directory
into a collapsed chain row puts point on the chain component that
names it.  Without a visited file, use `default-directory'.  When
OTHER-WINDOW is non-nil, show the buffer in another window.  The row
of the origin buffer goes to the middle of the window, so a jump
lands on that row and not near an edge.  The command returns the
listing buffer, and a display action that picks no window leaves the
point of the calling buffer alone."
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
  "Drop every cached directory size, file size, element count and section.
Both the windowed caches and the permanent caches of
`tired-persistent-directories' empty, and so does the session table of
`tired-persistent-files', so a path that a wrong rule kept reads
again.  Every Tired buffer redraws, and a shown listing queues the
counts that it shows.  The parsed sections of every Tired buffer
empty too, so a path that a new handler or a new handler option
reaches parses again.  A loaded `tired-nixos' drops its flake
records too, so the next redraw evaluates a flake again.
A shown listing reprints its rows, and a hidden buffer parses on its
next redraw.  The command has no key and no menu entry, so `M-x' alone
reaches it."
  (interactive)
  (tired--size-cache-clear)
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
  "Fill the directory size cache for the rows this listing shows.
Queue one idle walk for every visible directory row that no other
visible row covers, so the walk stores a total that the size column,
the empty-directory mark and the mode line read.  The walks run even
while `tired-directory-size-walk' is nil, because the command is an
explicit request for one reading, and the binding that allows them
ends with the command, so no automatic walk follows.  A total serves
those readers until `tired-size-cache-ttl' expires it.
The mark and the mode line read a total even while
`tired-directory-size' is nil and the column stays hidden, so the
command pays off without the column.  A listing that no window shows
takes the walk anyway, and the next display prints the totals, so the
command reaches a buffer that `tired-noselect' returned.
A young cached total costs no walk, so a second call reads nothing.
FORCE, the prefix argument, recomputes every shown directory, as a
refresh does.  A remote directory and a directory that
`tired-directory-size-exclude' names still take no walk, and a
directory under `tired-persistent-directories' keeps the total that
its rule stored.  The command has no key and no menu entry, so `M-x'
alone reaches it."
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
  "Turn on `tired-evil-mode' when the evil library is present.
The arguments are ignored, so the function fits
`after-load-functions'.  Evil keeps its state maps in
`emulation-mode-map-alists', and Emacs checks those maps before
`tired-mode-map'.  Evil therefore hides `tired-find-file' on RET and
every other Tired key.  `tired-evil' binds the same commands
through the evil map machinery, which puts them back."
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
  "Return the Embark file target for the row at point, or nil.
The target carries the bounds of the name, or of the link target
when point rests on the text after the arrow, so Embark highlights
the text that answers the path.  Embark reads the bounds as
`(TYPE TARGET START . END)', so a proper list of four elements
hands it `(END)' where it wants a position."
  (when-let* ((path (tired--filename-at-point))
              (bounds (tired--filename-bounds)))
    (cons 'file (cons path bounds))))

(defun tired--install-embark-targets ()
  "Point `embark-target-finders' at the Tired file target.
The two built-in file finders go away, because each one answers a
path of its own for a Tired row.  The function does nothing while
Embark stays unloaded, and a second call changes nothing."
  (when (boundp 'embark-target-finders)
    (setq-local embark-target-finders
                (cons #'tired--embark-file-target
                      (delq #'tired--embark-file-target
                            (remq 'embark-target-guess-file-at-point
                                  (remq 'embark-target-file-at-point
                                        embark-target-finders)))))))

(defun tired--enable-embark-targets (&rest _)
  "Install the Tired finder in every Tired buffer.
The arguments are ignored, so the function fits
`after-load-functions'.  Embark keeps the finder list in a buffer
local variable, and a listing that started before Embark loaded
never saw it."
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
