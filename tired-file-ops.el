;;; tired-file-ops.el --- File commands for Tired  -*- lexical-binding: t -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy
;; URL: https://github.com/nagy/tired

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

;; The file commands that change the file system: copy, move, rename,
;; delete, mkdir and touch, plus the in-place name edit, undo and redo.
;; Each command pushes one undo action, and the session trash keeps
;; every removed byte.  The shell command lives here too, because it is
;; the one command that runs a shell.
;;
;; Design notes for a change in this file:
;;
;; - `tired--apply-to-targets' runs one function over the paths deepest
;;   first, then clears the selection, refreshes, repairs point and
;;   reports one line.  A row that leaves the listing under point keeps
;;   its line, and otherwise point takes the row below the nearest row
;;   that stays above it.  REFRESH-PATHS names the changed paths that
;;   another buffer may show, and REFRESH-FUNCTION updates the current
;;   buffer from the successful paths alone, as a delete does.
;; - `tired--refresh-buffers' takes the changed paths and refreshes only
;;   a buffer that reads one of them, its parent directory or a
;;   directory below it.  `tired--listing-affected-p' reads the core
;;   read set, so an unrelated listing costs nothing and a copy still
;;   reaches the destination window.  A nil path list keeps the
;;   all-buffer refresh for undo and redo.
;; - A command prints exactly one line through `message` and no
;;   `display-warning' beside it.  `tired--report-operation' builds it
;;   for copy, move, delete and commit.
;; - Removal goes through `tired--trash-move', never through
;;   `delete-file', so undo restores the path.  Its stamp formats through
;;   `tired--format-time'.  The trash usually sits on another file
;;   system, so a move is a copy and a delete, and a reboot loses it.
;;   Never empty the trash inside an undo function.
;; - An action holds two steps that share one lexical state, and every
;;   path parks under one trash name for the whole session through
;;   `tired--parking-slot', so one undo and redo cycle leaves no dead
;;   entry.  `tired-redo' signals a user error while
;;   `tired-undo-push-functions' holds.
;; - A journal holds (TARGET . SOURCE) conses, and `tired--move-pairs'
;;   walks one of them forward.  A pair whose source left the disk or
;;   whose target came back stays put, so a stale journal loses no
;;   path.  `tired--undo-restore' reads the opposite order, (TRASH .
;;   ORIGINAL), and swallows an error, so undo survives a half-moved
;;   journal.
;; - `tired--rename-visiting-buffers' points every file-visiting buffer
;;   at the new path and points Tired buffers listing a renamed
;;   directory at the new directory, as `dired-rename-file' and
;;   `dired-rename-subdir' do.  The file helper calls
;;   `set-visited-file-name', never `rename-buffer', so `uniquify'
;;   shapes a taken name, and `default-directory' follows the file.
;; - `tired-copy' and `tired-move' read their destination from another
;;   Tired window through `tired--other-tired-directory' when
;;   `tired-dwim-target' holds.
;; - `tired--destination-plan' computes every destination before any
;;   target changes the disk, and it refuses two sources that reach one
;;   destination, because the undo journal describes independent paths
;;   alone.  The executor reads the target of a path from that plan, so
;;   one description serves preflight, execution and undo.
;; - `tired-edit-names' marks every character outside a name with a
;;   `read-only' text property and keeps the two ends in
;;   `tired--name-edit-regions' as markers, because the printed column is
;;   stale after an edit.  A `read-only' property alone keeps no name
;;   from growing: mark the character before a name `rear-nonsticky', and
;;   mark the first character of a read-only line `front-sticky'.
;; - Do not guard the edit with `before-change-functions': a signal there
;;   clears that buffer-local hook, so the first refused key would leave
;;   every later key unguarded.
;; - The edit mode keeps the line motions of `tired-mode-map', and
;;   `tired--line-motion' reads `tired--name-edit' to keep the offset of
;;   point inside the name.  A jump to the first character of the new
;;   name would drop the cursor out of the word that the user edits.
;; - `special-mode-map' remaps `self-insert-command' to `undefined', and
;;   `tired-mode-map' inherits that remap, so the edit mode needs its own
;;   `<remap> <self-insert-command>' and one explicit binding per
;;   printable character.
;; - `tired-commit-edits' checks every name before it touches the disk:
;;   blank, a directory part, a control character, a repeated name, a
;;   name that the same commit moves away, a destination that names a
;;   directory, a row that left the disk, and a row that sits inside
;;   another renamed row.  The last rule exists because the commit keeps
;;   display order, so a renamed parent runs before a renamed child and
;;   the child then reaches the source path that the parent left behind;
;;   the whole batch is refused, so the user renames each side alone.  A
;;   rename that fails keeps its row editable and turns the rows that
;;   succeeded read only.
;; - Build every new path with `tired--name-target', never with
;;   `expand-file-name', which reads a name of `~' as the home
;;   directory.
;; - `tired--same-name-entry-p' drops the trash step when the source and
;;   the destination differ in case alone, because the file system
;;   resolves them to one entry, and `tired-undo' cannot move such a path
;;   back.  `tired--rename-region' narrows a collapsed chain row to its
;;   leaf, so a rename moves the leaf alone.
;; - A print paints the help text and the mouse face of a row inside the
;;   print itself, and `tabulated-list-print' clears the modified flag
;;   after the last row, so a listing buffer stays unmodified after a
;;   redraw.  `tired--name-edit' is the flag that says a name edit is
;;   open, so no command reads `buffer-modified-p' for that state.
;; - `tired-delete' waits through a flag set when `tired-delete-delay'
;;   holds a positive number.  `tired--flagged-deletion' stays disjoint
;;   from the selection, because the countdown owns the path.  The
;;   countdown runs in the buffer that scheduled it, so
;;   `tired--delete-flagged' takes the buffer as its argument and checks
;;   `buffer-live-p'.  A flag set to nil or zero leaves the pending flags
;;   alone, because the option governs the next `tired-delete'.
;;   `tired--prune-flags' drops a flag by `file-exists-p' and
;;   `file-symlink-p', never by the listing, or a hidden row would
;;   silently cancel a deletion.  A countdown that ends while a
;;   minibuffer prompt is active retries after
;;   `tired--delete-retry-delay'.  A flag moves point through
;;   `tired--forward-past-flags', never through one `forward-line',
;;   because a flag of a selection would otherwise leave point on the
;;   second flagged row.
;; - `tired-touch' reads an existing path through `set-file-times'
;;   alone, so no byte of it changes, and it writes the empty file of a
;;   new path through `write-region'.  `write-region' truncates, and
;;   the trash never holds the old bytes, so a timestamp change must
;;   never reach it.
;; - `tired-delete', `tired-delete-now' and `tired-delete-flagged' share
;;   `tired--delete-targets', so the trash move, the single undo action
;;   and the report line stay in one place.  `tired-delete-now' ignores
;;   `tired-delete-delay' and never touches the flag set, because the
;;   option governs the next `tired-delete' alone.  The shared body
;;   passes a refresh function that drops the removed paths from the
;;   tables and redraws, so a delete reads no directory.
;;   `tired--forget-deleted-path' removes the parent entry, the section
;;   parse and every branch's open state through
;;   `tired--forget-open-state', so this file reads no open-state key
;;   layout.  The caller bumps `tired--collapse-generation' so a
;;   collapsed chain checks its stamps again.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'tired-core)

(defvar tired--trash-counter 0
  "Counter that makes names inside the session trash unique.")

(defcustom tired-trash-directory nil
  "Directory that holds paths removed during this session."
  :type '(choice (const :tag "Per-session temporary directory" nil)
                 directory)
  :group 'tired)

(defcustom tired-undo-push-functions nil
  "Abnormal hook that takes every undoable Tired action."
  :type 'hook
  :group 'tired)

(defcustom tired-rename-visiting-buffer t
  "When non-nil, file commands follow a moved or renamed path."
  :type 'boolean
  :group 'tired)

(defvar tired--undo-actions nil
  "Stack of actions as (DESCRIPTION UNDO-FUNCTION REDO-FUNCTION) lists.")

(defvar tired--redo-actions nil
  "Stack of actions that `tired-undo' reversed.")

(defun tired--trash-root ()
  "Return the directory that holds this session's removed paths."
  (declare (side-effect-free t))
  (or tired-trash-directory
      (expand-file-name (format "tired-trash-%d-%d/" (user-uid) (emacs-pid))
                        temporary-file-directory)))

(defun tired--path-exists-p (path)
  "Return non-nil when PATH exists, including a dangling symbolic link."
  (declare (side-effect-free t))
  (or (file-exists-p path) (file-symlink-p path)))

(defun tired--trash-name (path)
  "Return an unused name for PATH inside the trash directory."
  (let* ((name (file-name-nondirectory (directory-file-name path)))
         (base (tired--path-in-directory (tired--trash-root) name))
         (stamp (tired--format-time "%Y%m%dT%H%M%S" nil))
         candidate)
    (while (progn
             (setq tired--trash-counter (1+ tired--trash-counter))
             (setq candidate (format "%s.%s-%d" base stamp tired--trash-counter))
             (tired--path-exists-p candidate)))
    candidate))

(defun tired--trash-move (path)
  "Move PATH into the trash directory and return the new path."
  (make-directory (tired--trash-root) t)
  (let ((target (tired--trash-name path)))
    (rename-file path target)
    target))

(defun tired--restore-path (trash-path original)
  "Move TRASH-PATH back to ORIGINAL."
  (tired--move-path trash-path original))

(defun tired--move-path (from to)
  "Move FROM to TO and return non-nil when the move happened."
  (when (and (tired--path-exists-p from)
             (not (tired--path-exists-p to)))
    (make-directory (file-name-directory to) t)
    (rename-file from to)
    t))

(defun tired--parking-slot (target slots)
  "Give TARGET a trash slot in SLOTS and return SLOTS."
  (if (assoc target slots)
      slots
    (cons (cons target (tired--trash-name target)) slots)))

(defun tired--push-undo (description undo redo)
  "Record DESCRIPTION on the undo stack with UNDO and REDO as its two sides."
  (setq tired--redo-actions nil)
  (if tired-undo-push-functions
      (run-hook-with-args 'tired-undo-push-functions description undo)
    (push (list description undo redo) tired--undo-actions))
  description)

(defun tired--action-line (verb description count)
  "Return one line that names VERB of DESCRIPTION and COUNT."
  (declare (pure t) (side-effect-free t))
  (format "%s %s%s"
          verb description
          (if (integerp count)
              (format " (%d %s)" count
                      (if (= count 1) "entry" "entries"))
            "")))

(defun tired--refuse-name-edit ()
  "Signal a user error while a name edit holds the buffer text."
  (when tired--name-edit
    (user-error "Commit or abort the name edit first")))

(defun tired-undo ()
  "Undo the last file operation of this session."
  (declare (modes tired-mode))
  (interactive)
  (tired--refuse-name-edit)
  (let ((action (pop tired--undo-actions)))
    (unless action
      (user-error "Nothing for Tired to undo"))
    (push action tired--redo-actions)
    (message "%s" (tired--action-line "Undid" (car action)
                                       (funcall (nth 1 action))))))

(defun tired-redo ()
  "Redo the last file operation that `tired-undo' reversed."
  (declare (modes tired-mode))
  (interactive)
  (tired--refuse-name-edit)
  (when tired-undo-push-functions
    (user-error "`tired-undo-push-functions' owns the actions"))
  (let ((action (pop tired--redo-actions)))
    (unless action
      (user-error "Nothing for Tired to redo"))
    (push action tired--undo-actions)
    (message "%s" (tired--action-line "Redid" (car action)
                                       (funcall (nth 2 action))))))

(defun tired--report-operation (verb place done failures)
  "Print one line that reports VERB at PLACE with DONE successes and FAILURES."
  (message "%s %d %s%s%s"
           verb done (if (= done 1) "entry" "entries")
           (if place (format " to %s" place) "")
           (if (null failures)
               ""
             (format ", %d failed: %s"
                     (length failures)
                     (abbreviate-file-name (car (car failures)))))))

(defun tired--refresh-buffers (&optional skip paths)
  "Refresh live Tired buffers, skipping SKIP and limiting to PATHS."
  (dolist (buffer (buffer-list))
    (unless (eq buffer skip)
      (with-current-buffer buffer
        (when (and (derived-mode-p 'tired-mode)
                   tired--directory
                   (or (null paths)
                       (tired--listing-affected-p paths)))
          (ignore-errors (tired-refresh)))))))

(defun tired--rename-file-buffer (path target)
  "Point the buffer that visits PATH at TARGET."
  (let ((buffer (get-file-buffer path)))
    (when buffer
      (with-current-buffer buffer
        (set-visited-file-name target t t)))))

(defun tired--rename-subtree-buffers (path target)
  "Rewrite the directory PATH to TARGET in every buffer below PATH."
  (let ((from (file-name-as-directory (expand-file-name path)))
        (to (file-name-as-directory (expand-file-name target))))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (and buffer-file-name
                   (not (buffer-base-buffer))
                   (tired--path-under-p buffer-file-name from))
          (let ((name (expand-file-name buffer-file-name)))
            (unless (equal (directory-file-name name)
                           (directory-file-name from))
              (let ((modified (buffer-modified-p)))
                (set-visited-file-name
                 (expand-file-name (substring name (length from)) to))
                (set-buffer-modified-p modified)))))))
    (tired--rename-tired-buffers path target)))

(defun tired--rename-visiting-buffers (path target)
  "Rename every buffer associated with PATH to TARGET."
  (when tired-rename-visiting-buffer
    (if (file-directory-p target)
        (tired--rename-subtree-buffers path target)
      (tired--rename-file-buffer path target))))

(defun tired--surviving-row-above (row doomed)
  "Return the nearest row above ROW that avoids DOOMED's paths."
  (let ((from (and row (tired--row-position row))))
    (when from
      (save-excursion
        (goto-char from)
        (let (result)
          (while (and (not result) (zerop (forward-line -1)))
            (let ((here (tired--row-at-point)))
              (when (and here
                         (tired--path-exists-p (tired--row-path here))
                         (not (cl-some (lambda (path)
                                         (tired--path-under-p
                                          (tired--row-path here) path))
                                       doomed)))
                (setq result here))))
          result)))))

(defun tired--goto-row-below (row)
  "Move point to the row below ROW, clamped to the last row."
  (let ((position (and row (tired--row-position row))))
    (cond
     (position
      (goto-char position)
      (forward-line 1)
      (when (eobp)
        (goto-char (or (tired--last-row-position) (point-min)))))
     ((null row)
      (goto-char (point-min))))))

(defun tired--apply-to-targets (verb place function &optional paths keep-selection
                                     refresh-paths refresh-function)
  "Act on VERB's targets at PLACE with FUNCTION.
PATHS defaults to the targets; KEEP-SELECTION keeps the selection;
REFRESH-PATHS and REFRESH-FUNCTION refresh the current buffer."
  (tired--refuse-name-edit)
  (let ((paths (or paths (mapcar #'tired-entry-path (tired--targets)))))
    (unless paths
      (user-error "No entry at point"))
    (setq paths
          (sort (copy-sequence paths)
                (lambda (a b) (> (length a) (length b)))))
    (let* ((done 0)
           (failures nil)
           (successes nil)
           (point-row (tired--row-at-point))
           (anchor (tired--surviving-row-above point-row paths)))
      (dolist (path paths)
        (condition-case err
            (progn (funcall function path)
                   (setq done (1+ done)))
          (error (push (cons path (error-message-string err)) failures))))
      (let ((failed (make-hash-table :test #'equal)))
        (dolist (failure failures)
          (puthash (car failure) t failed))
        (setq successes
              (cl-remove-if (lambda (path) (gethash path failed)) paths)))
      (unless keep-selection
        (tired--clear-selection))
      ;; A failure can leave a half-moved path, so only a clean run takes
      ;; the incremental refresh.  A failure reads the disk again.
      (if (and refresh-function (null failures))
          (funcall refresh-function successes)
        (tired-refresh))
      ;; A command reaches the listing of another window, because a
      ;; copy or a move writes into a directory that the dwim target
      ;; or the minibuffer question named.  Refresh a buffer that
      ;; reads a changed path, and leave an unrelated one alone.  A
      ;; failure widens the set to every target, because a half-moved
      ;; path may have changed a directory that the successes miss.
      (let ((changed-paths (if failures
                               (or refresh-paths paths)
                             (or refresh-paths successes))))
        (when changed-paths
          (tired--refresh-buffers (current-buffer) changed-paths)))
      (unless (tired--row-position point-row)
        (tired--goto-row-below anchor))
      (deactivate-mark)
      (tired--report-operation verb place done (nreverse failures)))))

(defun tired--move-pairs (pairs)
  "Move each (TARGET . SOURCE) pair of PAIRS from its source to its target."
  (let ((moved 0))
    (dolist (pair pairs moved)
      (when (tired--move-path (cdr pair) (car pair))
        (setq moved (1+ moved))))))

(defun tired--undo-restore (pairs)
  "Put every PAIRS entry back and return the number restored."
  (let ((restored 0))
    (dolist (pair pairs)
      (when (ignore-errors (tired--restore-path (car pair) (cdr pair)))
        (setq restored (1+ restored))))
    restored))

(defun tired--undo-copy (created slots trashed)
  "Record CREATED paths in SLOTS, move them to the trash, and restore TRASHED."
  (let ((restored 0))
    (dolist (path created)
      (setq slots (tired--parking-slot path slots))
      (when (tired--move-path path (cdr (assoc path slots)))
        (setq restored (1+ restored))))
    (setq restored (+ restored (tired--undo-restore trashed)))
    (tired--refresh-buffers)
    (cons restored slots)))

(defun tired--redo-copy (slots trashed)
  "Restore SLOTS copies, then move TRASHED paths into the trash again."
  (let ((restored (+ (tired--move-pairs trashed)
                     (tired--move-pairs slots))))
    (tired--refresh-buffers)
    restored))

(defun tired--undo-move (moved trashed)
  "Move every MOVED pair back, put TRASHED paths back and return the count."
  (let ((restored 0))
    (dolist (pair moved)
      (when (ignore-errors (tired--restore-path (car pair) (cdr pair)))
        (setq restored (1+ restored))
        (ignore-errors
          (tired--rename-visiting-buffers (car pair) (cdr pair)))))
    (setq restored (+ restored (tired--undo-restore trashed)))
    (tired--refresh-buffers)
    restored))

(defun tired--redo-move (moved trashed)
  "Move every MOVED pair forward and park TRASHED again."
  (let ((restored (tired--move-pairs trashed)))
    (dolist (pair (reverse moved))
      (when (tired--move-path (cdr pair) (car pair))
        (setq restored (1+ restored))
        (ignore-errors
          (tired--rename-visiting-buffers (cdr pair) (car pair)))))
    (tired--refresh-buffers)
    restored))

(defun tired--undo-delete (trashed)
  "Put every TRASHED pair back, parents first, and return the count."
  (let ((restored (tired--undo-restore trashed)))
    (tired--refresh-buffers)
    restored))

(defun tired--redo-delete (trashed)
  "Move the original path of every TRASHED pair into the trash again."
  (let ((trashed-count (tired--move-pairs (reverse trashed))))
    (tired--refresh-buffers)
    trashed-count))

(defun tired--replace-with-trash (path)
  "Move PATH into the session trash and return the new name."
  (when (tired--path-exists-p path)
    (tired--trash-move path)))

(defun tired--restore-destination (previous target)
  "Restore PREVIOUS to TARGET, or signal when the move fails."
  (unless (tired--restore-path previous target)
    (signal 'file-error
            (list "Cannot restore" target "from" previous))))

(defun tired--name-target (path name)
  "Return the path that PATH becomes when its base name is NAME."
  (declare (pure t) (side-effect-free t))
  (concat (file-name-as-directory
           (file-name-directory (directory-file-name path)))
          name))

(defun tired--same-name-entry-p (path target)
  "Return non-nil when PATH and TARGET name the same file."
  (declare (side-effect-free t))
  (let ((path (directory-file-name path)))
    (and (string-equal-ignore-case path target)
         (file-equal-p path target))))

(defun tired--other-tired-directory ()
  "Return the directory of a Tired buffer in another window."
  (declare (side-effect-free t))
  (let ((here tired--directory))
    (catch 'found
      (dolist (window (window-list-1 (next-window nil 'nomini) 'nomini))
        (unless (eq window (selected-window))
          (with-current-buffer (window-buffer window)
            (when (and (derived-mode-p 'tired-mode)
                       tired--directory
                       (not (equal tired--directory here)))
              (throw 'found tired--directory))))))))

(defun tired--destination-key (target)
  "Return a key that two names of destination TARGET share."
  (declare (side-effect-free t))
  (let* ((true (ignore-errors (file-truename target)))
         (attributes (and true
                          (file-exists-p true)
                          (ignore-errors (file-attributes true)))))
    (if (and attributes
             (file-attribute-device-number attributes)
             (file-attribute-inode-number attributes))
        (cons (file-attribute-device-number attributes)
              (file-attribute-inode-number attributes))
      (concat "path:" (directory-file-name target)))))

(defun tired--destination-plan (paths directory &optional full-path)
  "Return a table of PATHS to DIRECTORY destinations, with FULL-PATH for one."
  (declare (side-effect-free t))
  (let ((plan (make-hash-table :test #'equal))
        (seen (make-hash-table :test #'equal)))
    (dolist (path paths plan)
      (let* ((target (or full-path
                         (tired--path-in-directory
                          directory
                          (file-name-nondirectory
                           (directory-file-name path)))))
             (key (tired--destination-key target))
             (other (gethash key seen)))
        (when other
          (user-error "%s and %s share the destination %s"
                      (abbreviate-file-name other)
                      (abbreviate-file-name path)
                      (abbreviate-file-name (directory-file-name target))))
        (puthash key path seen)
        (puthash path target plan)))))

(defun tired--plan-targets (plan)
  "Return the destination paths of PLAN, a table from source to target."
  (declare (pure t) (side-effect-free t))
  (let (targets)
    (maphash (lambda (_source target) (push target targets)) plan)
    (nreverse targets)))

(defun tired-copy (directory)
  "Copy the targets into DIRECTORY."
  (declare (modes tired-mode))
  (interactive
   (let ((targets (tired--selection-targets))
         (dwim (and tired-dwim-target (tired--other-tired-directory))))
     (unless targets
       (user-error "No entry at point"))
     (if dwim
         (list dwim)
       (list (read-directory-name "Copy targets to: " tired--directory)))))
  (let* ((destination (file-name-as-directory (expand-file-name directory)))
         (paths (mapcar #'tired-entry-path (tired--targets)))
         (plan (tired--destination-plan paths destination))
         (targets (tired--plan-targets plan))
         (created nil)
         (trashed nil)
         (slots nil))
    (tired--apply-to-targets
     "Copied" (abbreviate-file-name (directory-file-name destination))
     (lambda (path)
       (let* ((target (gethash path plan))
              (staging-root (make-temp-file
                             (expand-file-name "tired-copy-"
                                               (file-name-directory target))
                             t))
              (staging (tired--path-in-directory
                        staging-root
                        (file-name-nondirectory
                         (directory-file-name target))))
              previous)
         (unwind-protect
             (progn
               (if (file-directory-p path)
                   (copy-directory path staging)
                 (copy-file path staging))
               (setq previous (tired--replace-with-trash target))
               (condition-case err
                   (rename-file staging target)
                 (error
                  (when previous
                    (tired--restore-destination previous target))
                  (signal err)))
               (when previous
                 (push (cons previous target) trashed))
               (push target created))
           (when (tired--path-exists-p staging-root)
             (delete-directory staging-root t)))))
     paths
     nil
     (append paths targets))
    (when created
      (tired--push-undo
       (format "copy into %s"
               (abbreviate-file-name (directory-file-name destination)))
       (lambda ()
         (let ((result (tired--undo-copy created slots trashed)))
           (setq slots (cdr result))
           (car result)))
       (lambda () (tired--redo-copy slots trashed))))))

(defun tired-move (destination)
  "Move the targets to DESTINATION."
  (declare (modes tired-mode))
  (interactive
   (let ((targets (tired--selection-targets))
         (dwim (and tired-dwim-target (tired--other-tired-directory))))
     (unless targets
       (user-error "No entry at point"))
     (cond
      (dwim (list dwim))
      ((null (cdr targets))
       (list (read-file-name
              "Move to: " tired--directory nil nil
              (file-name-nondirectory
               (directory-file-name (tired-entry-path (car targets)))))))
      (t (list (read-directory-name "Move targets to: " tired--directory))))))
  (let* ((sources (mapcar #'tired-entry-path (tired--targets)))
         (single (null (cdr sources)))
         (destination (expand-file-name destination))
         (full-path (and single
                         (not (file-directory-p destination))
                         (not (directory-name-p destination))
                         destination))
         (directory (file-name-as-directory
                     (or (and full-path (file-name-directory full-path))
                         destination)))
         (plan (tired--destination-plan sources directory full-path))
         (targets (tired--plan-targets plan))
         (moved nil)
         (trashed nil))
    (tired--apply-to-targets
     "Moved" (abbreviate-file-name (directory-file-name directory))
     (lambda (path)
       (let* ((target (gethash path plan))
              (same (equal (directory-file-name path)
                           (directory-file-name target)))
              (previous (unless same
                          (tired--replace-with-trash target))))
         (when previous
           (push (cons previous target) trashed))
         (condition-case err
             (unless same
               (rename-file path target))
           (error
            (when previous
              (setq trashed (delete (assoc previous trashed) trashed))
              (ignore-errors (tired--restore-path previous target)))
            (signal err)))
         (push (cons target path) moved)
         (unless same
           (ignore-errors
             (tired--rename-visiting-buffers path target)))))
     sources
     nil
     (append sources targets))
    (when moved
      (tired--push-undo
       (format "move to %s"
               (abbreviate-file-name (directory-file-name directory)))
       (lambda () (tired--undo-move moved trashed))
       (lambda () (tired--redo-move moved trashed))))))

(defun tired-rename (name)
  "Rename the entry at point to NAME."
  (declare (modes tired-mode))
  (interactive
   (if tired--name-edit
       (user-error "Commit or abort the name edit first")
     (let ((row (tired--row-at-point)))
       (unless row
         (user-error "No entry at point"))
       (when (tired-section-p row)
         (user-error "Cannot rename a section"))
       (let ((old (file-name-nondirectory
                   (directory-file-name (tired-entry-path row)))))
         (list (read-string (format "Rename %s to: " old) old))))))
  (let ((row (tired--row-at-point)))
    (when tired--name-edit
      (user-error "Commit or abort the name edit first"))
    (unless row
      (user-error "No entry at point"))
    (unless (tired-entry-p row)
      (user-error "Cannot rename a section"))
    (let* ((path (tired-entry-path row))
           (old (file-name-nondirectory (directory-file-name path)))
           (target (tired--name-target path name)))
      (unless (tired--path-exists-p path)
        (user-error "%s left the disk" (abbreviate-file-name path)))
      (when (or (string-empty-p (string-trim name))
                (member name '("." "..")))
        (user-error "Invalid name %s" name))
      (when (file-name-directory name)
        (user-error "A name holds no directory part: %s" name))
      (if (equal (directory-file-name target) (directory-file-name path))
          (message "Name unchanged")
        (when (file-directory-p target)
          (user-error "%s names a directory" name))
        (let ((previous (unless (tired--same-name-entry-p path target)
                          (tired--replace-with-trash target)))
              (moved nil)
              (trashed nil))
          (condition-case err
              (rename-file path target)
            (error
             (when previous
               (tired--restore-destination previous target))
             (signal err)))
          (setq moved (list (cons target path)))
          (when previous
            (setq trashed (list (cons previous target))))
          (tired--push-undo
           (format "rename %s to %s" old name)
           (lambda () (tired--undo-move moved trashed))
           (lambda () (tired--redo-move moved trashed)))
          (let ((buffer-error nil))
            (condition-case err
                (tired--rename-visiting-buffers path target)
              (error
               (setq buffer-error (error-message-string err))))
            (tired-refresh)
            (tired--goto-path target)
            (tired--refresh-buffers (current-buffer) (list path target))
            (message "Renamed %s to %s%s" old name
                     (if buffer-error
                         (format " (buffer not updated: %s)" buffer-error)
                       ""))))))))

;;; Name edits

(defvar tired-name-edit-mode-map
  (let ((map (make-sparse-keymap)))
    (dolist (char (number-sequence ?\s ?~))
      (define-key map (char-to-string char) #'tired--name-self-insert))
    (define-key map [remap self-insert-command] #'tired--name-self-insert)
    (define-key map "\C-c\C-c" #'tired-commit-edits)
    (define-key map "\C-c\C-k" #'tired-abort-edits)
    ;; A newline would split a row, and TAB would toggle a subtree.
    (dolist (key '("TAB" "RET" "C-j" "C-o"))
      (define-key map (kbd key) #'undefined))
    map)
  "Key map for `tired-name-edit-mode'.")

(defun tired--name-self-insert (&optional arg)
  "Insert ARG copies of the typed character at point."
  (declare (modes tired-name-edit-mode))
  (interactive "*p")
  (self-insert-command (or arg 1)))

(defvar-local tired--name-edit-regions nil
  "Alist of entry, start marker and end marker for the name edit.")

(defvar-local tired--name-edit-sticky nil
  "List of (START . END) regions that the name edit made sticky.")

(defun tired--rename-region ()
  "Return the buffer region that a name edit changes on this line."
  (let ((row (tired--row-at-point))
        (region (tired--name-region)))
    (when (and region (tired-entry-p row) (< (car region) (cdr region)))
      (cons (save-excursion
              (goto-char (cdr region))
              (if (search-backward "/" (car region) t)
                  (1+ (point))
                (car region)))
            (cdr region)))))

(defun tired--mark-name-edits (regions)
  "Make each region in REGIONS the only writable text of the buffer."
  (let ((inhibit-read-only t))
    (add-text-properties (point-min) (point-max) '(read-only t))
    (dolist (region regions)
      (remove-text-properties (car region) (cdr region) '(read-only t))
      (when (> (car region) (point-min))
        (add-text-properties (1- (car region)) (car region)
                             '(rear-nonsticky (read-only)))
        (push (cons (1- (car region)) (car region))
              tired--name-edit-sticky)))
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (when (get-text-property (point) 'read-only)
          (add-text-properties (point) (1+ (point))
                               '(front-sticky (read-only)))
          (push (cons (point) (1+ (point))) tired--name-edit-sticky))
        (forward-line 1)))))

(defun tired--start-name-edit ()
  "Record every name cell and make the listing accept name changes."
  (setq buffer-read-only nil)
  (setq tired--name-edit-regions nil)
  (setq tired--name-edit-sticky nil)
  ;; A longer name moves every later line start, so the subtree
  ;; positions of the last print no longer name a line.
  (setq tired--subtree-starts [])
  (let (regions)
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (let ((row (tired--row-at-point))
              (region (tired--rename-region)))
          (when region
            (push region regions)
            (push (list row
                        (copy-marker (car region) nil)
                        (copy-marker (cdr region) t))
                  tired--name-edit-regions)))
        (forward-line 1)))
    (setq tired--name-edit-regions (nreverse tired--name-edit-regions))
    (setq tired--name-edit t)
    (tired--mark-name-edits (nreverse regions))))

(defun tired--stop-name-edit ()
  "Drop the name markers and make the listing read only again."
  (let ((inhibit-read-only t))
    (remove-text-properties (point-min) (point-max) '(read-only nil))
    (dolist (region tired--name-edit-sticky)
      (remove-text-properties
       (max (point-min) (car region))
       (min (point-max) (cdr region))
       '(front-sticky nil rear-nonsticky nil))))
  (setq tired--name-edit-regions nil)
  (setq tired--name-edit-sticky nil)
  (setq tired--name-edit nil)
  (setq buffer-read-only t))

(define-minor-mode tired-name-edit-mode
  "Minor mode that makes the name cells of a listing editable."
  :lighter " Edit"
  :keymap tired-name-edit-mode-map
  :group 'tired
  :interactive (tired-mode)
  (cond
   ((not tired-name-edit-mode)
    (when tired--name-edit
      (tired--stop-name-edit)))
   ((not (derived-mode-p 'tired-mode))
    (setq tired-name-edit-mode nil)
    (user-error "Not a Tired listing"))
   (t (tired--start-name-edit))))

(defun tired-edit-names ()
  "Edit the names of the listed entries in place."
  (declare (modes tired-mode))
  (interactive)
  (unless tired--directory
    (user-error "Not in a Tired buffer"))
  (when tired--name-edit
    (user-error "Names are editable already"))
  (unless (tired--visible-entries)
    (user-error "No entry to edit"))
  (tired--clear-flags)
  (tired-name-edit-mode 1)
  (message "Edit names, C-c C-c renames, C-c C-k drops the changes"))

(defun tired-abort-edits ()
  "Drop every edited name and leave the name edit mode."
  (declare (modes tired-mode))
  (interactive)
  (unless tired--name-edit
    (user-error "Names are not editable"))
  (tired-name-edit-mode -1)
  ;; The name edit emptied the subtree positions, and a listing that
  ;; the disk did not change keeps its printed rows, so force the
  ;; reprint that fills them again.  The reprint also drops the names
  ;; that the user typed.
  (setq tired--listing-stamps nil)
  (tired-refresh)
  (message "Names unchanged"))

(defun tired--name-edit-changes ()
  "Return (ENTRY . NAME) conses for every row whose name changed."
  (declare (side-effect-free t))
  (let (changes)
    (dolist (record tired--name-edit-regions)
      (let* ((entry (nth 0 record))
             (name (buffer-substring-no-properties
                    (marker-position (nth 1 record))
                    (marker-position (nth 2 record))))
             (old (file-name-nondirectory
                   (directory-file-name (tired-entry-path entry)))))
        (unless (equal old name)
          (push (cons entry name) changes))))
    (nreverse changes)))

(defun tired--rename-source-above (path sources)
  "Return the change for PATH among SOURCES, or nil."
  (declare (pure t) (side-effect-free t))
  (let ((parent (file-name-directory (directory-file-name path)))
        found)
    (while (and parent (not found))
      (setq found (gethash (directory-file-name parent) sources))
      (let ((up (file-name-directory (directory-file-name parent))))
        (setq parent (unless (equal up parent) up))))
    found))

(defun tired--check-name-edits (changes)
  "Signal a user error when CHANGES cannot reach the disk."
  (let ((sources (make-hash-table :test #'equal))
        (targets (make-hash-table :test #'equal)))
    (dolist (change changes)
      (puthash (tired--path-key (tired-entry-path (car change)))
               change sources))
    (dolist (change changes)
      (let* ((entry (car change))
             (name (cdr change))
             (path (expand-file-name (tired-entry-path entry)))
             (target (tired--name-target path name)))
        (when (string-empty-p (string-trim name))
          (user-error "A name is empty"))
        (when (member name '("." ".."))
          (user-error "Invalid name %s" name))
        (when (file-name-directory name)
          (user-error "A name holds no directory part: %s" name))
        (when (cl-some (lambda (char) (or (< char 32) (= char 127))) name)
          (user-error "A name holds no control character: %s" name))
        (unless (tired--path-exists-p path)
          (user-error "%s left the disk" (abbreviate-file-name path)))
        (let ((holder (tired--rename-source-above path sources)))
          (when holder
            (user-error "One commit cannot rename %s and the entry %s inside it"
                        (abbreviate-file-name (tired-entry-path (car holder)))
                        (abbreviate-file-name path))))
        (when (file-directory-p target)
          (user-error "%s names a directory" name))
        (when (gethash target targets)
          (user-error "Two entries take the name %s" name))
        (let ((other (gethash target sources)))
          (when (and other (not (eq other change)))
            (user-error "The name %s belongs to a renamed entry" name)))
        (puthash target change targets)))))

(defun tired-commit-edits ()
  "Rename every entry whose name changed."
  (declare (modes tired-mode))
  (interactive)
  (unless tired--name-edit
    (user-error "Names are not editable"))
  (let ((changes (tired--name-edit-changes)))
    (tired--check-name-edits changes)
    (if (null changes)
        (progn
          (tired-name-edit-mode -1)
          ;; The name edit emptied the subtree positions, so force the
          ;; reprint that fills them again.
          (setq tired--listing-stamps nil)
          (tired-refresh)
          (message "No name changed"))
      (let ((done 0)
            (renames nil)
            (trashed nil)
            (settled nil)
            (failures nil))
        (dolist (change changes)
          (let* ((entry (car change))
                 (name (cdr change))
                 (path (tired-entry-path entry))
                 (target (tired--name-target path name))
                 (previous nil)
                 (renamed nil))
            (condition-case err
                (progn
                  (setq previous (unless (tired--same-name-entry-p path target)
                                   (tired--replace-with-trash target)))
                  (when previous
                    (push (cons previous target) trashed))
                  (rename-file path target)
                  (setq renamed t)
                  (ignore-errors
                    (tired--rename-visiting-buffers path target))
                  (push (cons target path) renames)
                  (push entry settled)
                  (setq done (1+ done)))
              (error
               (unless renamed
                 (when previous
                   (setq trashed (delete (assoc previous trashed) trashed))
                   (ignore-errors (tired--restore-path previous target))))
               (push (cons path (error-message-string err)) failures)))))
        (when renames
          (tired--push-undo
           (format "rename of %d %s" (length renames)
                   (if (= (length renames) 1) "entry" "entries"))
           (lambda () (tired--undo-move renames trashed))
           (lambda () (tired--redo-move renames trashed))))
        (setq failures (nreverse failures))
        (if failures
            ;; The rows that failed keep their typed name, so the edit
            ;; mode stays and the other rows turn read only.
            (progn
              (setq tired--name-edit-regions
                    (cl-remove-if (lambda (record)
                                    (memq (nth 0 record) settled))
                                  tired--name-edit-regions))
              (tired--mark-name-edits
               (mapcar (lambda (record)
                         (cons (marker-position (nth 1 record))
                               (marker-position (nth 2 record))))
                       tired--name-edit-regions))
              (tired-refresh))
          (tired-name-edit-mode -1)
          (tired-refresh))
        (when renames
          (tired--refresh-buffers
           (current-buffer)
           (append (mapcar #'car renames) (mapcar #'cdr renames))))
        (tired--report-operation "Renamed" nil done failures)))))

(defun tired--record-delete (trashed)
  "Push one undo action for TRASHED, a list of (TRASH . PATH) conses."
  (when trashed
    (tired--push-undo
     (format "delete of %d %s" (length trashed)
             (if (= (length trashed) 1) "entry" "entries"))
     (lambda () (tired--undo-delete trashed))
     (lambda () (tired--redo-delete trashed)))))

(defun tired--forget-deleted-path (path)
  "Drop PATH from the listing tables after a successful removal."
  (let* ((key (tired--path-key path))
         (parent (tired--path-key (file-name-directory key)))
         (name (file-name-nondirectory key))
         (table (and (hash-table-p tired--tables)
                     (gethash parent tired--tables))))
    (when table
      (remhash name table))
    (when (hash-table-p tired--sections)
      (let (gone)
        (maphash (lambda (other _ignore)
                   (when (tired--path-under-p other key)
                     (push other gone)))
                 tired--sections)
        (dolist (other gone)
          (remhash other tired--sections))))
    (tired--forget-open-state key)))

(defun tired--refresh-after-delete (paths)
  "Refresh the current listing after PATHS left the disk."
  (when paths
    (dolist (path paths)
      (tired--forget-deleted-path path))
    (tired--invalidate-listing)
    (tired--refresh-redraw)))

(defun tired--delete-targets (&optional paths keep-selection)
  "Trash PATHS with one undo action; KEEP-SELECTION keeps the selection."
  (let ((trashed nil))
    (tired--apply-to-targets
     "Deleted" "trash"
     (lambda (path)
       (push (cons (tired--trash-move path) path) trashed))
     paths
     keep-selection
     nil
     (lambda (successes)
       (tired--refresh-after-delete successes)))
    (tired--record-delete trashed)))

(defun tired-delete-flagged (paths)
  "Delete PATHS, the rows that a delayed `tired-delete' flagged."
  (tired--delete-targets (copy-sequence paths) t))

(defun tired-delete-now ()
  "Delete the targets at once, whatever `tired-delete-delay' holds."
  (declare (modes tired-mode))
  (interactive)
  (tired--delete-targets))

(defun tired-delete ()
  "Delete the targets, or flag them for a delayed deletion."
  (declare (modes tired-mode))
  (interactive)
  (tired--refuse-name-edit)
  (if (and (numberp tired-delete-delay) (> tired-delete-delay 0))
      (progn
        (tired--flag-deletion (mapcar #'tired-entry-path (tired--targets)))
        (tired--forward-past-flags))
    (tired--delete-targets)))

(defun tired-mkdir (directory)
  "Create DIRECTORY and its parents."
  (declare (modes tired-mode))
  (interactive
   (progn
     (tired--refuse-name-edit)
     (list (read-file-name "Create directory: " tired--directory nil nil))))
  (tired--refuse-name-edit)
  (let* ((path (tired--path-key directory))
         (parent (file-name-directory path))
         (missing nil)
         (slots nil))
    (when (tired--path-exists-p path)
      (user-error "%s already exists" path))
    (while (and parent (not (file-directory-p parent)))
      (push (directory-file-name parent) missing)
      (setq parent (file-name-directory (directory-file-name parent))))
    (make-directory path t)
    (tired--push-undo
     (format "mkdir %s" (abbreviate-file-name path))
     (lambda ()
       (let ((removed 0))
         (setq slots (tired--parking-slot path slots))
         (when (tired--move-path path (cdr (assoc path slots)))
           (setq removed 1))
         (dolist (dir (reverse missing))
           (when (and (file-directory-p dir)
                      (let ((read (tired--directory-read dir)))
                        (and (cdr read) (null (car read)))))
             (delete-directory dir)
             (setq removed (1+ removed))))
         (tired--refresh-buffers)
         removed))
     (lambda ()
       (let ((made 0))
         (dolist (dir (reverse missing))
           (unless (file-directory-p dir)
             (make-directory dir t)
             (setq made (1+ made))))
         (when (and slots (tired--move-path (cdr (assoc path slots)) path))
           (setq made (1+ made)))
         (tired--refresh-buffers)
         made)))
    (tired-refresh)
    (message "Created %s" (abbreviate-file-name path))))

(defun tired-touch (file)
  "Create FILE, or update its modification time when it exists."
  (declare (modes tired-mode))
  (interactive
   (progn
     (tired--refuse-name-edit)
     (list (read-file-name "Create empty file: " tired--directory nil nil))))
  (tired--refuse-name-edit)
  (let* ((path (expand-file-name file))
         (exists (tired--path-exists-p path))
         (mtime (and exists
                     (file-regular-p path)
                     (file-attribute-modification-time (file-attributes path))))
         (slots nil))
    (when (file-directory-p path)
      (user-error "%s is a directory" path))
    ;; `set-file-times' alone changes an existing entry, and
    ;; `write-region' would truncate its bytes with no copy in the
    ;; trash that undo could put back.  A symbolic link follows its
    ;; target and a dangling link fails, so no link changes its
    ;; kind or its target.
    (if exists
        (unless (ignore-errors (set-file-times path))
          (user-error "Cannot update the time of %s"
                      (abbreviate-file-name path)))
      (write-region "" nil path nil 'silent))
    (tired--push-undo
     (format "touch %s" (abbreviate-file-name path))
     (lambda ()
       (let ((moved (cond ((not exists)
                           (setq slots (tired--parking-slot path slots))
                           (if (tired--move-path path
                                                 (cdr (assoc path slots)))
                               1
                             0))
                          (mtime
                           (if (ignore-errors (set-file-times path mtime) t)
                               1
                             0)))))
         (tired--refresh-buffers)
         moved))
     (lambda ()
       (let ((moved (cond ((not exists)
                           (if (and slots
                                    (tired--move-path
                                     (cdr (assoc path slots)) path))
                               1
                             0))
                          (mtime
                           (if (ignore-errors (set-file-times path nil) t)
                               1
                             0)))))
         (tired--refresh-buffers)
         moved)))
    (tired-refresh)
    (message "%s %s" (if exists "Touched" "Created")
             (abbreviate-file-name path))))

(defvar tired-shell-command-history nil
  "History list for `tired-do-shell-command'.")

(defcustom tired-confirm-shell-command t
  "When non-nil, `tired-do-shell-command' asks about a mark that stays."
  :type 'boolean
  :group 'tired)

;; A mark needs whitespace or a string end beside it.  Do not match a
;; bare `[*?]' class: a glob pattern such as `*.txt' must reach the
;; shell unchanged.
(defun tired--shell-regexp ()
  "Return the regexp that matches one substitution mark."
  (declare (pure t) (side-effect-free t))
  (concat "\\(?1:\\`\\|[ \t]\\)\\(?2:[*?]\\)\\(?3:[ \t]\\|\\'\\)"
          "\\|\\(?1:\\)\\(?2:`\\?`\\)\\(?3:\\)"))

(defun tired--shell-inside-quotes-p (string position)
  "Return non-nil when STRING at POSITION lies inside shell quotes."
  (declare (pure t) (side-effect-free t))
  (let ((index 0)
        (quote nil)
        (stack nil))
    (while (< index position)
      (let ((char (aref string index))
            (next (and (< (1+ index) (length string))
                       (aref string (1+ index)))))
        (cond
         ((eq quote 'single)
          (when (eq char ?\')
            (setq quote nil))
          (setq index (1+ index)))
         ((eq quote 'double)
          (cond
           ((eq char ?\\) (setq index (+ index 2)))
           ((and (eq char ?$) (eq next ?\())
            (push quote stack)
            (setq quote nil
                  index (+ index 2)))
           ((eq char ?\") (setq quote nil)
            (setq index (1+ index)))
           (t (setq index (1+ index)))))
         (t
          (cond
           ((eq char ?\\) (setq index (+ index 2)))
           ((eq char ?\') (setq quote 'single)
            (setq index (1+ index)))
           ((eq char ?\") (setq quote 'double)
            (setq index (1+ index)))
           ((and (eq char ?$) (eq next ?\())
            (push quote stack)
            (setq index (+ index 2)))
           ((and (eq char ?\)) stack)
            (setq quote (pop stack)
                  index (1+ index)))
           (t (setq index (1+ index))))))))
    (and quote t)))

(defun tired--shell-marks (string)
  "Return the substitution marks of STRING as a list of strings."
  (let ((regexp (tired--shell-regexp))
        (start 0)
        (marks nil))
    (while (string-match regexp string start)
      (let ((mark-start (match-beginning 2)))
        (unless (tired--shell-inside-quotes-p string mark-start)
          (push (match-string 2 string) marks)))
      (setq start (match-end 2)))
    (nreverse marks)))

(defun tired--shell-mark-count (string mark)
  "Return the number of characters in STRING that match MARK."
  (let ((regexp (regexp-quote mark))
        (start 0)
        (count 0))
    (while (string-match regexp string start)
      (setq count (1+ count)
            start (match-end 0)))
    count))

(defun tired--shell-mark-match-p (string mark)
  "Return non-nil when STRING holds MARK where whitespace isolates it."
  (seq-some (lambda (text)
              (or (null mark) (string-search mark text)))
            (tired--shell-marks string)))

(defun tired--shell-fill-marks (command text)
  "Return COMMAND with every substitution mark replaced by TEXT."
  (let ((regexp (tired--shell-regexp))
        (search 0)
        (start 0)
        (parts nil))
    (while (string-match regexp command search)
      (let ((mark-start (match-beginning 2))
            (mark-end (match-end 2)))
        (unless (tired--shell-inside-quotes-p command mark-start)
          (push (substring command start mark-start) parts)
          (push text parts)
          (setq start mark-end))
        (setq search mark-end)))
    (push (substring command start) parts)
    (apply #'concat (nreverse parts))))

(defun tired--shell-keeps-mark-p (command mark)
  "Return non-nil when COMMAND passes MARK to the shell."
  (let ((isolated 0))
    (dolist (text (tired--shell-marks command))
      (when (string-search mark text)
        (setq isolated (1+ isolated))))
    (< isolated (tired--shell-mark-count command mark))))

(defun tired--shell-file-name (path)
  "Return PATH as a name to hand to a shell command."
  (declare (side-effect-free t))
  (let ((name (file-relative-name path tired--directory)))
    (if (string-prefix-p "-" name) (concat "./" name) name)))

(defun tired--shell-parts (command)
  "Split COMMAND into its body and the flags of its last characters."
  (let ((body command)
        (background nil)
        (sequential nil))
    (when (string-match "[ \t]*&[ \t]*\\'" body)
      (setq body (substring body 0 (match-beginning 0))
            background t))
    (when (string-match "[ \t]*;[ \t]*\\'" body)
      (setq body (substring body 0 (match-beginning 0))
            sequential t))
    (list body (or background sequential) sequential)))

(defun tired--shell-on-each (command files)
  "Return one shell command body from COMMAND for every path in FILES."
  (let ((substitutes (tired--shell-mark-match-p command "?"))
        (names (mapcar (lambda (path)
                         (shell-quote-argument (tired--shell-file-name path)))
                       files)))
    (mapcar (lambda (name)
              (if substitutes
                  (tired--shell-fill-marks command name)
                (concat command " " name)))
            names)))

(defun tired--shell-once (command files)
  "Return one shell command body from COMMAND for the list in FILES."
  (let ((names (mapconcat (lambda (path)
                            (shell-quote-argument (tired--shell-file-name path)))
                          files " ")))
    (if (tired--shell-mark-match-p command nil)
        (tired--shell-fill-marks command names)
      (concat command " " names))))

(defun tired--shell-command-line (command files background sequential)
  "Return a command line for COMMAND over FILES, with BACKGROUND and SEQUENTIAL."
  (if (tired--shell-mark-match-p command "*")
      (concat (tired--shell-once command files)
              (if background " &" ""))
    (let ((bodies (tired--shell-on-each command files)))
      (cond
       ((not background) (mapconcat #'identity bodies "; "))
       (sequential (concat "( " (mapconcat #'identity bodies "; ") " ) &"))
       (t (concat (mapconcat #'identity bodies " & ") " & wait"))))))

(defun tired--shell-target-label (targets)
  "Return a description of TARGETS for a shell command prompt."
  (declare (pure t) (side-effect-free t))
  (if (null (cdr targets))
      (file-name-nondirectory
       (directory-file-name (tired-entry-path (car targets))))
    (format "%d entries" (length targets))))

(defun tired-do-shell-command (command)
  "Run shell COMMAND on the target entries."
  (declare (modes tired-mode))
  (interactive
   (progn
     (tired--refuse-name-edit)
     (let ((targets (tired--selection-targets)))
       (unless targets
         (user-error "No entry at point"))
       (list (read-shell-command
              (format "! on %s: " (tired--shell-target-label targets))
              nil 'tired-shell-command-history)))))
  (tired--refuse-name-edit)
  (let ((targets (tired--targets)))
    (unless targets
      (user-error "No entry at point"))
    (cl-destructuring-bind (body background sequential)
        (tired--shell-parts command)
      (when (string-blank-p body)
        (user-error "Empty shell command"))
      (when (and (tired--shell-mark-match-p body "*")
                 (tired--shell-mark-match-p body "?"))
        (user-error "Do not combine `*' and `?' marks"))
      (when (and tired-confirm-shell-command
                 (or (tired--shell-keeps-mark-p body "*")
                     (tired--shell-keeps-mark-p body "?"))
                 (not (y-or-n-p
                       "A `*' or `?' stays for the shell.  Run the command? ")))
        (user-error "Command canceled"))
      (let ((default-directory (file-name-as-directory tired--directory)))
        (shell-command
         (tired--shell-command-line body (mapcar #'tired-entry-path targets)
                                    background sequential)))
      (tired--clear-selection)
      (deactivate-mark)
      (unless background
        (tired-refresh)))))

(provide 'tired-file-ops)

;;; tired-file-ops.el ends here
