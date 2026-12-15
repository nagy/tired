;;; tired-evil.el --- Evil bindings for Tired  -*- lexical-binding: t -*-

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

;; This file is optional.  It gives a Tired buffer evil bindings that
;; keep the motions: j, k, gg, C-d, C-u, n and N keep their meaning,
;; and every Tired command gets a direct key.  The two line motions
;; land on the name of the row, like the `n' and `p' keys of
;; `tired-mode-map'.  The two arrow characters walk the sort states,
;; because evil keeps line motion on the arrow keys.  The search
;; key, /, runs `tired-filter' instead of `evil-ex-search-forward'.
;; G reaches the last row through `tired-goto-last-entry', because the
;; plain motion stops on the empty line below the listing.
;;
;;   (require 'tired-evil)
;;   (tired-evil-mode 1)
;;
;; A command acts on the transient selection, and an active region
;; joins it first, so a visual range feeds delete, copy, move and the
;; view commands without an extra step.  A visual range grows one row
;; per `j' or `k', and `V' covers whole rows, because the three line
;; motions carry the `:keep-visual' property.
;;
;; Evil keeps its state maps in `emulation-mode-map-alists', and Emacs
;; checks that list before the major mode map, so `evil-ret' on RET
;; would hide `tired-find-file'.  `evil-define-minor-mode-key' installs
;; these maps ahead of the state maps and restores every Tired key.
;; Emacs activates such a map only while the mode symbol holds a value,
;; so turning `tired-evil-local-mode' on or off needs no
;; `evil-normalize-keymaps' call.
;;
;; The normal table shadows `w', `W' and `P' so the copy commands keep
;; their keys, and it puts the selection on `m' and the move command on
;; `R'.  Shadowing `m' costs the evil mark command, and shadowing `R'
;; keeps the evil replace state out of a read-only listing.  The visual
;; table uses the same `m' and `R', and it stays short because visual
;; state needs its text objects.
;;
;; The middle button opens the row under the pointer, because a
;; read-only listing has nothing to paste.  Evil binds `down-mouse-1' to
;; `evil-mouse-drag-region', which keeps the drag that makes a region,
;; and that command turns a double click into a text selection, so a
;; double click does not toggle a row here.  TAB toggles it.
;;
;; Design notes for a change in this file:
;;
;; - `evil-define-key' is a macro, so this file uses the function
;;   `evil-define-minor-mode-key' with `key-parse'.  `define-key' reads
;;   "RET" as three characters.  A remap entry reads
;;   "<remap> <evil-replace>", because `key-parse' treats the bracket form
;;   as literal characters.  The table of `tired-evil-keys' types the
;;   sort cycling as the literal character `↓'.
;; - The normal table remaps `evil-replace', `evil-goto-line',
;;   `evil-next-line' and `evil-previous-line', so `r' renames and `j',
;;   `k' and `G' stop on a row.  A remap reaches the visual state too, so
;;   the three motion commands carry the `:keep-visual' property:
;;   `evil-visual-pre-command' expands the region for every other
;;   command, and an expanded region turns the line motion into no
;;   motion.
;; - An expanded linewise range covers every selected row and the
;;   newline of the last of them, so its end sits on the row below the
;;   range.  `tired--region-entries' reads point and mark, so it would
;;   take that row too.  Every command that reads the region carries
;;   the `:exclude-newline' property, and evil then leaves point on the
;;   newline of the last selected row.
;; - Evil shadows `i' (text objects), `e' and `E' (word motion) and TAB
;;   (jump forward) in visual state, so `tired-evil-visual-keys' holds no
;;   insert, expand, collapse or toggle key.
;; - `tired-evil-local-mode' puts its normal state map ahead of the name
;;   edit key map, and that map binds every row key, so the edit would
;;   never type a letter.  This file adds `tired-evil--name-edit' to
;;   `tired-name-edit-mode-hook' in each buffer: the edit starts in the
;;   insert state and its end returns to the normal state.  The edit mode
;;   never calls an evil function, so a user without evil runs the same
;;   code.
;; - Evil binds `down-mouse-1' in its motion state map, so only `mouse-2'
;;   needs a key here, and no mouse event goes in the visual table.

;;; Code:

(require 'evil)
(require 'tired)

;; `tired--filter-quit-on-command' reads `this-command' and not the
;; pressed key, so one entry covers the evil quit path: `ESC' runs
;; `evil-force-normal-state' in every state, and `M-x keyboard-quit'
;; runs the Emacs command.  The clever part is that `C-g' in the filter
;; minibuffer needs no entry at all, because `tired-filter' catches the
;; `quit' signal on its own.
(add-to-list 'tired-filter-quit-commands 'evil-force-normal-state)

(defvar tired-evil-keys
  '(;; Opening a row.
    ("RET" . tired-find-file)
    ("o" . tired-find-file-other-window)
    ("<mouse-2>" . tired-mouse-find-file-other-window)
    ("f" . tired-find-file)
    ("-" . tired-up-directory)
    ("^" . tired-up-directory)
    ("TAB" . tired-toggle-subdir)
    ("gf" . tired-find-file)
    ("gF" . tired-find-file-other-window)
    ("M-f" . tired-find-file-literally)
    ("q" . quit-window)
    ;; Tree and sections.
    ("M-i" . tired-remove-subdir)
    ("C" . tired-toggle-collapse)
    ;; View.
    ("gr" . tired-refresh)
    ("<remap> <evil-replace>" . tired-rename)
    ("<remap> <evil-ex-search-forward>" . tired-filter)
    ("<remap> <evil-search-forward>" . tired-filter)
    ("<remap> <evil-goto-line>" . tired-goto-last-entry)
    ;; A line motion stops on the name, as the `n' and `p' keys of
    ;; `tired-mode-map' do.
    ("<remap> <evil-next-line>" . tired-next-line)
    ("<remap> <evil-previous-line>" . tired-previous-line)
    ("s" . tired-sort)
    ("S" . tired-sort-backward)
    ;; The down arrow character cycles the sort states.  Evil keeps
    ;; its line motion on the arrow keys themselves, so the buffer
    ;; takes the character and `j' and `k' stay motions too.
    ("↓" . tired-sort)
    ("F" . tired-clear-filter)
    ("." . tired-toggle-dotfiles)
    ("~" . tired-toggle-hidden)
    ("N" . tired-toggle-narrow)
    ("A" . tired-toggle-auto-revert)
    ;; Selection.
    ("m" . tired-select-toggle-next)
    ("M-SPC" . tired-select-toggle)
    ("t" . tired-select-all)
    ("%" . tired-select-extension)
    ("u" . tired-select-none-at-point)
    ("U" . tired-select-none)
    ;; Files.
    ("D" . tired-delete)
    ("!" . tired-do-shell-command)
    ("c" . tired-copy)
    ("R" . tired-move)
    ("+" . tired-mkdir)
    ("M-t" . tired-touch)
    ("y" . tired-copy-name)
    ("w" . tired-copy-path)
    ("W" . tired-copy-relative-path)
    ("P" . tired-copy-project-path))
  "Keys that `tired-evil-mode' binds in normal state.
Each entry is a key description and the command it runs.  The
listing commits the region into the selection first, so a visual
range reaches every file command and every view command.")

(defvar tired-evil-visual-keys
  '(("D" . tired-delete)
    ("!" . tired-do-shell-command)
    ("c" . tired-copy)
    ("R" . tired-move)
    ("y" . tired-copy-name)
    ("w" . tired-copy-path)
    ("m" . tired-select-toggle))
  "Keys that `tired-evil-mode' binds in visual state.
A narrow set, because visual state needs its text objects.  Every
command here reads the active region.")

(defun tired-evil--bind (state keys)
  "In STATE, bind KEYS as `tired-evil-local-mode' keys."
  (apply #'evil-define-minor-mode-key state 'tired-evil-local-mode
         (mapcan (lambda (binding)
                   (list (key-parse (car binding)) (cdr binding)))
                 keys)))

;; A visual range grows one row per motion, so the visual state needs
;; the line motions to stay motions.  `evil-visual-pre-command'
;; expands the region for every command that carries no `:keep-visual'
;; property, and an expanded region turns the line motion into no
;; motion at all, so `V j' would never grow the range.  The three
;; motion commands carry the property, and no other command needs it.
(dolist (command '(tired-next-line tired-previous-line
                   tired-goto-last-entry))
  (evil-set-command-property command :keep-visual t))

;; A linewise range lands on the row below the range: evil keeps the
;; last selected row and the newline that closes it, and
;; `evil-visual-expand-region' moves point to the start of the next
;; row.  `tired--region-entries' reads point and mark, so that row
;; would join the targets.  The `:exclude-newline' property leaves
;; point on the newline of the last selected row, and a newline names
;; no other row.
(defvar tired-evil-region-commands
  '(tired-browse-url-of-file
    tired-collapse-file
    tired-copy
    tired-copy-name
    tired-copy-path
    tired-copy-project-path
    tired-copy-relative-path
    tired-delete
    tired-delete-now
    tired-do-shell-command
    tired-expand-file
    tired-export-csv
    tired-export-json
    tired-export-text
    tired-find-file
    tired-find-file-literally
    tired-insert-subdir
    tired-move
    tired-narrow-to-selection
    tired-remove-subdir
    tired-select-toggle
    tired-toggle-narrow
    tired-toggle-subdir)
  "Commands that read the active region.
`tired-evil-mode' gives each one the `:exclude-newline' property, so
an expanded visual range never adds the row below it.  A new command
that reads the region joins this list.")

(dolist (command tired-evil-region-commands)
  (evil-set-command-property command :exclude-newline t))

(defun tired-evil--name-edit ()
  "Keep a name edit in the evil insert state.
The normal state map of `tired-evil-local-mode' binds every row key
ahead of the name edit key map, so the insert state is the one
state where a typed character reaches a name.
`tired-name-edit-mode-hook' runs for both directions, so read
`tired--name-edit', the flag that names the real state."
  (if tired--name-edit
      (evil-insert-state)
    (when (evil-insert-state-p)
      (evil-normal-state))))

(define-minor-mode tired-evil-local-mode
  "Minor mode that installs the evil bindings of `tired-evil-mode'.
Enable `tired-evil-mode' instead of this mode."
  :group 'tired
  :lighter nil
  (unless tired-evil-local-mode
    (remove-hook 'tired-name-edit-mode-hook #'tired-evil--name-edit t)))

(tired-evil--bind 'normal tired-evil-keys)
(tired-evil--bind 'visual tired-evil-visual-keys)

(defun tired-evil--enable-buffer ()
  "Turn on `tired-evil-local-mode' in a Tired buffer."
  (when (derived-mode-p 'tired-mode)
    (tired-evil-local-mode 1)
    (add-hook 'tired-name-edit-mode-hook #'tired-evil--name-edit nil t)
    ;; An edit that started before evil arrived still needs the insert
    ;; state, because the normal state map binds every row key.
    (when tired--name-edit
      (tired-evil--name-edit))))

;;;###autoload
(define-minor-mode tired-evil-mode
  "Global minor mode that gives `tired-mode' buffers evil bindings.
The bindings leave the evil motions alone and put every Tired
command on a direct key.  Turn it off to give the buffer back to
`tired-mode-map'."
  :global t
  :group 'tired
  :lighter nil
  (if tired-evil-mode
      (progn
        (add-hook 'tired-mode-hook #'tired-evil--enable-buffer)
        (dolist (buffer (buffer-list))
          (with-current-buffer buffer
            (tired-evil--enable-buffer))))
    (remove-hook 'tired-mode-hook #'tired-evil--enable-buffer)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (bound-and-true-p tired-evil-local-mode)
          (tired-evil-local-mode -1))))))

(provide 'tired-evil)

;;; tired-evil.el ends here
