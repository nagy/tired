;;; tired-core.el --- Core listing and display for Tired  -*- lexical-binding: t -*-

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

;; The listing itself: entries, sorting, single-child collapse, the
;; file section framework, name faces, sizes, rows, selection,
;; point restore, file notification watches, the redraw and
;; `tired-mode'.  The idle queue that the size walks ride lives in
;; `tired-queue'.  `tired.el' is the entry point and requires this
;; library, so a user still loads `tired'.
;;
;; Design notes for a change in this file:
;;
;; - `tired--path-key' is the one identity of a path.  Every table that
;;   keys a path joins it: the entry tables, the inserted set, the
;;   collapse cache, the expanded set, the size caches and the
;;   Elements cache.  Two spellings of one file must reach one key, so
;;   a caller never calls `directory-file-name' and `expand-file-name'
;;   by hand.  The result is a key alone, so no caller turns it back
;;   into a path that it renames to: `tired--name-target' stays out,
;;   because `expand-file-name' reads a name of `~' as the home
;;   directory.
;; - `tired--read-entries' builds one hash table per shown directory
;;   from `directory-files-and-attributes', so a file costs one stat.
;;   `tired--tables' holds the tables and `tired--inserted' the
;;   directories whose children show.
;; - The sort runs here and not in `tabulated-list', because the sorter
;;   of that package reads a flat list at print time and a column
;;   predicate cannot keep the tree.  `tired--sort-row' decorates one
;;   entry with the value that the column prints, so one redraw parses
;;   each extension once.  `tired--sort-rows' then ranks those values and
;;   gives every row one key string, because a Lisp predicate per
;;   comparison costs more than a whole print of a large listing, and
;;   `string<' and `sort' compare inside C.  A sort key must read the
;;   value that the row prints, or the column reads out of order.  See
;;   `docs/adr/0002-sort-in-elisp.md',
;;   `docs/adr/0014-sort-on-the-value-the-row-prints.md' and
;;   `docs/adr/0040-sort-a-level-through-one-key-string.md'.
;; - `tired--display-rows' walks depth first and returns (ROW . DEPTH)
;;   conses.  `tired--directory-entry-p' decides whether a row takes
;;   children, so a symlink that resolves to a directory counts.  A plain
;;   directory keeps its own name in the visited set, and only a
;;   directory that a link reached takes a `file-truename' call, which
;;   reads every level of the path.  A listing that a link opened swaps
;;   its true root onto each plain name, so both spellings of one
;;   directory meet.  See `docs/adr/0042'.
;; - `tired--collapsed-display-entry' swaps a directory row for the
;;   leaf of a single-entry chain before the sort.  It caches a
;;   `tired--chain' with one (MTIME . SIZE) stamp per level, and a
;;   refresh bumps `tired--collapse-generation', so the first redraw
;;   after it checks a stamp instead of reading a directory.  It skips
;;   a remote directory, because each read there costs a network round
;;   trip.
;; - `tired--redraw' walks the tree once into `tired--rows', sizes the
;;   name column, prints vector rows, restores point by row key and
;;   rank, the mark and the window views, then repaints and syncs the
;;   watches.  A rank counts the printed rows above one that show the
;;   same file, because an extra row walks a branch of its own: two
;;   package rows that name one store path print one directory twice,
;;   and a path alone then names no printed row.
;;   It binds `tired--name-cells', so one row builds its cell once for
;;   the width pass, the print and the mouse region, and it records the
;;   window width in `tired--name-column-window-width', so a resize
;;   check costs one `window-width' call.  `tired--rows' belongs to one
;;   redraw alone: the filter, the insert set and the fold set change
;;   without a refresh.  `tired--rows-ready' tells an empty redraw from
;;   no redraw, so an empty listing walks the tree once.
;; - The expansion of a directory, the sections of a file and the fold
;;   of a section key on the branch beside the path.  The walk passes the
;;   branch that it prints below, the redraw saves it per printed line
;;   in `tired--row-branches', and a command reads it there, because a
;;   printed row carries no branch of its own.  The branch-keyed
;;   open-state module owns the three tables, their key shape, open and
;;   close dispatch and forgetting descendants by path.  A directory
;;   reads once and a file parses once, so `tired--tables' and
;;   `tired--sections' stay keyed by the path alone.  See
;;   `docs/adr/0048'.
;; - `tired-close-fold' reads the fold that holds point from the
;;   printed depth and no stored parent: the printed cell minus its
;;   name cell gives two spaces per level, and the nearest row above
;;   with a smaller depth holds the row at point.  A line without a
;;   row prints no depth and is skipped.  The command closes that row
;;   through `tired--close-fold' and lands on it by key and rank, so a
;;   repeated call climbs one level outward.  See `docs/adr/0050'.
;; - `tired--listing-read-set' derives the paths that the listing
;;   reads once: the shown directory, each inserted directory, each
;;   expanded file and each collapsed chain level.  `tired--shown-stamps',
;;   `tired--watch-paths', `tired--read-tables' and
;;   `tired--listing-affected-p' consume that read set, so a new read
;;   path reaches every consumer together.  The root key is the
;;   `tired--path-key' spelling everywhere.  `tired--invalidate-listing'
;;   owns the side effects that a reload and a delete refresh share.
;; - `tired-refresh' compares `tired--shown-stamps' with
;;   `tired--listing-stamps' first, so a listing that keeps every stamp
;;   reads no directory.  A path whose change reaches a printed row
;;   belongs in `tired--listing-read-set': the shown directory, each
;;   inserted directory, each chain level and each expanded file.  A
;;   stamp of a directory moves alone with a child that arrives or
;;   leaves, so a write to an existing file keeps it.  A refresh that
;;   keeps every stamp then reads `tired--read-tables' and compares it
;;   with `tired--tables', and it prints no row while the entries
;;   match.  The read costs alone; the sort and the print stay away.
;; - A shown directory that a move took away holds no entry table, so
;;   a refresh prints an empty listing and the timer prints no error.
;;   `tired--shown-stamps' keeps its `(PATH . nil)' stamp, so a
;;   directory that comes back changes the stamps and reaches the
;;   rows again.
;; - The selection holds paths and `tired--selection-set' mirrors them.
;;   `tired--targets' commits an active region into the selection and
;;   then reads the selection, the region and the row at point, so
;;   every command body reads that function.  `tired--selection-targets'
;;   reads the same rows and changes nothing, so a menu :active form and
;;   an interactive spec call it.  `tired--selected-entries' reads the
;;   parent tables and walks no row while the selection is empty, so a
;;   hidden selected path stays a target and a command on the row at
;;   point pays nothing for the selection lookup.  A region reads point
;;   and mark and never `region-end', because a linewise evil range
;;   ends with the newline of the row at point.
;; - A command that changes the selection calls `tired--set-selection'
;;   and then `tired--selection-changed', which repaints the rows,
;;   restarts the deletion countdown and updates the mode line.  No
;;   command repeats those three calls, so their order lives in one
;;   place.  `tired--set-selection' stays a state change alone, because
;;   `tired-refresh' sets the selection and the redraw that follows
;;   paints it from `tired--rows'.
;; - `tired--sync-watches' compares one hash set of wanted paths with
;;   one table of live watches, so the pass stays linear: a collapsed
;;   listing watches thousands of directories.  `tired--watches' stays
;;   nil while no watch exists.  The callback of every watch calls
;;   `tired--file-changed', so the lockfile filter reaches the real
;;   notification path and not a unit test alone.
;; - `tired--auto-revert-now' refreshes the buffer that the timer names.
;;   A prompt puts the refresh back through `tired--revert-retry-delay'
;;   instead of dropping the event, because no later notification may
;;   arrive.  The retry keeps one pending timer, because only the timer
;;   schedules its successor.
;; - `tired-filter' reads the minibuffer and schedules a redraw through
;;   `tired-filter-delay'.  The buffer-local `pre-command-hook' entry
;;   clears a kept filter before a quit command runs, and it reads
;;   `this-command' and never a key.  See
;;   `docs/adr/0021-clear-the-filter-on-a-quit-command.md'.
;; - The idle queue and the shape of a pass live in `tired-queue'.
;;   This file queues the size walks there, and the queue calls
;;   `tired--redraw' for the reprint.  A reload invalidates the walks
;;   below its own directory through `tired--size-drop-stale' and never
;;   every walk: a walk of another tree keeps its place, and a shared
;;   walk keeps every owner that the reload did not read.  A forced
;;   requeue carries the owners of the walk that it replaces.
;; - Two tables answer a directory size: `tired--size-cache' and
;;   `tired--size-cache-permanent', which `tired-persistent-directories'
;;   fills.  `tired--directory-total' reads both and matches no rule,
;;   because one match per row would cost one `expand-file-name' per
;;   row.  A size path reads `tired--size-skip-p' alone, so the remote
;;   test and the exclusion rule agree.  The same walk fills
;;   `tired--child-cache', so a directory count costs no second read.
;;   See `docs/adr/0018', `docs/adr/0019' and `docs/adr/0020'.
;; - The size walk reads the size memo alone and never blocks a redraw.
;;   Key that memo with `tired--path-key', never with `file-truename'.
;;   Do not add a `post-gc-hook' clear: one walk triggers several
;;   collections.  The walk itself rides the idle queue, so it takes
;;   one step per name list, batch or frame.
;; - `tired--subtree-starts' is a vector of buffer positions that one
;;   print filled, so `tired-subtree-bounds' costs one search and no
;;   line read.  `tired-mode' registers `tired-subtree' in the two
;;   thingatpt alists.
;; - `tired-mode' sets no `font-lock-defaults': the printer built every
;;   string, so color belongs in the entry data.  A name cell carries
;;   `face' and `font-lock-face', and each face inherits its `dired-'
;;   partner, so a Dired theme reaches a Tired row.
;; - The Mode cell dims in `tired-ignored-face' when its bits match
;;   `tired--mode-expected' for the entry type.  A dimmed run paints no
;;   write face, because `777' covers a symbolic link whole.  The sort
;;   keeps reading `tired--mode-octal' alone, so a new expectation
;;   belongs in that one function.
;; - The Modified cell dims the same way when a path of
;;   `tired-ignored-date-directory' carries the epoch, which a Nix
;;   build stamps on every path that it puts in the store.  The rule
;;   reads the path and the time, so a date that a build chose reads
;;   like the Mode bits that a type expects, and the sort still reads
;;   `tired-entry-mtime' alone.
;; - `tabulated-list-print-col' pads a right-aligned cell with a
;;   `display' property of `(space :align-to COLUMN)', so a text
;;   terminal stretches that run to an absolute column.  The raw space
;;   count of a row therefore does not measure the rendered layout,
;;   and the pad of one row costs no room in another.  The Mode column
;;   takes four places, one more than the three digits of `755', so
;;   `755' and `4755' end at the same column and the shorter cell holds
;;   the pad.  The Modified column takes the width of its stamp, so the
;;   default `tired-date-format' gives sixteen places and
;;   `tired-short-date' gives the ten of `tired--short-date-format'.
;;   Its pad-right space alone keeps one space before the Mode cell, and
;;   `tired--modified-places' measures the stamp, so a longer format
;;   widens the column instead of sliding the Mode cell right.  The name
;;   column takes the window width minus every other column, so
;;   `tired--fixed-column-width' counts the pad space of the name, the
;;   size, the elements and the modified column: a column that joins
;;   the line belongs in that sum, or the row passes the window and the
;;   Mode column loses its last digits at the right edge.
;; - The name column start is the line start and its cell holds two
;;   spaces per depth level.  `tired--beginning-of-name' skips those
;;   spaces through `forward-line', which the byte compiler accepts
;;   where it rejects `next-line'.
;; - `tabulated-list-print' erases the buffer, and the erase collapses
;;   every overlay that another library set on the text.  Such a
;;   library paints again from `tired-after-redraw-hook' and runs no
;;   view command there, or a redraw loops forever.  The erase also
;;   moves the mark, point and the window start, so `tired--redraw'
;;   restores all three through `set-marker' and clamps the line to the
;;   last row.  A point on the empty line below the last row, and a mark
;;   there, come back below the last row, because the print holds no id
;;   for such a line and would move point to the first line.
;; - `tired--pin-width-window' pins the window that renders the
;;   listing, because `tabulated-list-format' is permanent-local and one
;;   width serves every window.  Only a window that decides the width
;;   repaints, so a second frame keeps the pinned column.
;; - `tired-noselect' redraws before a window exists, so it queues no
;;   size walk.  A `window-buffer-change-functions' entry schedules the
;;   reprint through a timer, because redisplay runs that hook.
;; - The whole-tree expansion tries once per buffer.  It fills the
;;   window level by level: it inserts the expandable rows of one depth
;;   and then the rows of the next, so the tree grows in display order
;;   and no deep subtree takes the rows of its siblings.  It walks with
;;   the row budget as the LIMIT of `tired--display-rows', and it drops
;;   the insert that passed the budget, so a fill keeps the rows that
;;   fit.  The budget divides the body pixels by `default-line-height',
;;   so `line-spacing' and the frame font reach it, and a face that
;;   stands taller needs the printed check, which then drops rows from
;;   the tail of the fill.  A directory that stays collapsed for the
;;   budget or for the printed check sets `tired--expand-fits-cut',
;;   and the mode line reports the cut tree.  `tired-noselect' sets `tired--expand-fits-pending'
;;   when no window shows the listing, and the window hook finishes the
;;   attempt through a zero delay timer.  See
;;   `docs/adr/0027-expand-a-whole-tree-that-fits.md' and
;;   `docs/adr/0031-fill-the-window-by-level-and-mark-the-cut.md'.
;; - A printed row carries `mouse-face' on its name alone, and
;;   `tabulated-list-mode' turns a click there into a link click unless
;;   `follow-link' says no.  `tired-mode-map' binds `follow-link' to
;;   `tired--click-selects-row', which returns nil.
;; - `tired--column-label' propertizes a header label with a key map for
;;   both header mouse buttons, because `follow-link' can turn a click
;;   into the second one.  `tired--sort-indicator' reads the two
;;   `tabulated-list' indicator options, so a text terminal shows the
;;   tty partner that the package maps in `glyphless-char-display'.
;; - `tired--elements-value-function', `tired--elements-queue-function'
;;   and `tired--elements-prune-function' stay nil in this file, so core
;;   redraws alone without `tired-elements'.  A redraw reads the element
;;   cache alone and never calls a dissector.
;; - A refresh forces a walk of every shown directory:
;;   `tired--reload-tables' sets `tired--size-forced' and
;;   `tired--size-queue' passes it on, so a young total cannot keep a
;;   cell or a face that the refresh contradicted.
;; - The cached mode-line part doubles the percent sign, because the
;;   mode line reader starts a substitution at one sign and a filter can
;;   hold any text.  Do not escape `tired--header-base', which holds the
;;   substitutions that `tabulated-list-init-header' wrote.
;; - `minibuffer-contents' returns the current buffer text outside a
;;   minibuffer, so read it before `with-current-buffer'.
;; - `tired-file-sections' picks a handler through `tired-file-handlers',
;;   runs it in a temporary buffer with VISIT set, so the buffer carries a
;;   file name and no modified flag, and turns the plists into
;;   `tired-section' structs.  The result caches under a key of the
;;   modification time, the handler and the options that handler reads,
;;   so a replaced handler or a new `tired-python-section-depth' reaches
;;   an unchanged file, and the handler compares by identity because
;;   `equal' compares two closures by their code.  A handler of another
;;   package reaches the same effect through `tired-clear-caches', which
;;   empties the table of every Tired buffer.  A
;;   section row takes its count from the `count' slot and never through
;;   `tired-elements-functions', because a dissector reads the file again.
;; - A section that names a parent line takes its depth and its fold from
;;   that parent row, and a section without one falls back to `:level'.
;;   The line is the parent identity, because the fold set keys on the
;;   same line, so a handler needs no second key.  `:level' alone cannot
;;   name a parent that sits above another row: the Go handler indents a
;;   method under a type that a function may separate from it.
;; - `tired--print-row' is the `tabulated-list-printer' of the mode, so
;;   every printed line takes its `help-echo' and its `mouse-face' as
;;   the print inserts it, and no second pass walks the buffer.
;;   `tired--click-row' reads the row under a click from the buffer of
;;   the clicked window.  A menu click leaves point alone, so each row
;;   command goes through `tired--context-command' and moves to the
;;   clicked position first, and the `context-menu-functions' guard
;;   reads `(boundp 'context-menu-functions)', because `mouse.el' owns
;;   that variable.
;; - `tired--redraw' draws nothing while `tired--name-edit' holds, or a
;;   reprint would erase the typed names.  `tired--start-name-edit'
;;   empties `tired--subtree-starts', so a typed name moves no bounds, and
;;   the abort and a commit that changes no name force a print through
;;   `tired--listing-stamps'.  `tired--line-motion' keeps the name offset
;;   across a line while that flag holds, so a motion never pulls the
;;   cursor out of a name that the user edits.
;; - A hidden row drops before its sections read, even when VISIBLE-ONLY
;;   holds nil, so the width pass and the selection never see a hidden
;;   path.  A hidden name also ends a chain before that level.
;; - A collapsed row takes the leaf of the chain, so
;;   `tired-entry-path' names the leaf, and the leaf can be a directory:
;;   `tired--display-rows' walks the children of `display' and not of
;;   `entry'.  `tired--chain-paths' feeds the watch, and
;;   `tired--parent-entry-for-path' reads a parent table by file name, so
;;   the leaf alone answers no such lookup: `tired--entry-for-path' falls
;;   back to one read of the displayed rows, and `tired--prune-selection'
;;   reads that table once for the whole list.  Drop a chain result when
;;   its directory leaves the tree, or the watch outlives the row.
;; - A nil sort value lists last in both directions, and
;;   `tired--sort-key' breaks a two-nil tie by name, or the rows would
;;   keep the hash order.  The Elements header label with its arrow is
;;   ten characters wide, so the column and its share of
;;   `tired--fixed-column-width' are ten.
;; - A nil `tired-directory-size-walk' stops the walk at
;;   `tired--size-queue' and `tired--size-enqueue', so no idle pass
;;   reads a directory.  `tired--size-skip-p' stays out of it, because
;;   that predicate answers the display questions too.  The Custom
;;   setter drops the queued walks, empties the totals and the child
;;   counts that earlier walks stored, and redraws every Tired buffer,
;;   so no row keeps a size that the option stops Tired from
;;   computing.  Turning the value back on queues every Tired buffer
;;   again, so a hidden listing keeps its deferred state for its next
;;   display.  A plain `setq' runs no setter, so a walk that already
;;   waits still runs and its total stays on screen.  The command
;;   `tired-compute-sizes' binds `tired--size-walk-once', so a user who
;;   stopped every automatic walk still asks for one reading.  The
;;   binding is dynamic and ends with the command: the idle pass that
;;   runs later reads the option alone, so a total lands in the cache
;;   and no second walk follows.  See `docs/adr/0037'.
;; - `tired--entries-size' counts a directory by its subtree, adds nothing
;;   for a remote directory or for a directory that
;;   `tired-directory-size-exclude' names, and adds zero until the walk
;;   lands.  The mode line rebuilds on a region change through
;;   `post-command-hook'.
;; - A walk that signals stores a zero total for its root, so a broken
;;   tree costs one pass.  `tired--size-queue' queues the topmost visible
;;   directory row of a chain alone and skips a remote directory, an
;;   excluded one and one with a young total.
;; - One size step reads one name list, one batch of
;;   `tired--size-walk-batch' names, or one frame, so the idle queue
;;   tests its budget and pending input between reads.  A directory
;;   above `tired--size-walk-single-read-limit' takes the batched
;;   path, because `directory-files-and-attributes' holds the
;;   interpreter for its whole loop and a Lisp loop over its names
;;   holds it too.  That path costs about three times the
;;   whole-directory read per name.  A batch stops at
;;   `tired--size-walk-batch-seconds' as well as at its name count, so
;;   a slow medium bounds the step by the clock.  See `docs/adr/0029'
;;   and `docs/adr/0043'.
;; - `tired-persistent-files' keeps the size of a file whose name
;;   carries its hash, so a warm walk of a Git object directory pays
;;   one name read per directory and no attribute read.  The table
;;   holds regular files alone, so a hit answers "file, N bytes" and
;;   never a subtree.  Join the rules into one alternation per walk
;;   and use no `:set' hook, because a `setq' on the option must reach
;;   the next walk.  See `docs/adr/0030'.
;; - A path that `tired-persistent-directories' matches takes no watch, so
;;   no event reports a new child there and a fresh total reaches the
;;   listing through `tired-refresh' alone.
;; - A signal inside a command hook removes that function from the hook of
;;   the buffer, so `tired--filter-quit-on-command' guards its clear
;;   against `quit' and `error'.  The guard covers the redraw alone, and a
;;   command that follows still quits.
;; - A view command keeps the row at point and the column of the name:
;;   `tired--redraw-buffer' records the distance from the name start to
;;   point before the print, and `tired--restore-window-views' puts every
;;   window back on that column after it.  The distance stops at the line
;;   end, so a point in the middle of a name survives a reprint that a
;;   size walk or an idle reprint runs.  The empty line below the last
;;   row holds no id, so `tired--redraw-buffer' keys it on the flag that
;;   says that point stood below the listing, and a redraw never lands
;;   point on a row that arrived under it.  A path that a view command
;;   asks for reaches a folded chain through
;;   `tired--goto-chain-component', because such a row alone stands for
;;   every level of its chain and the level of the path has no line of
;;   its own.  See `docs/adr/0046'.
;; - A row name is the `filename' thing through
;;   `tired--filename-at-point' and `tired--filename-bounds'.  A provider
;;   that returns nil cannot veto the plain Emacs guess.  A collapsed row
;;   answers the chain component under point, so point on `a' in
;;   `a/b/c' names the directory `a', and point on a slash names the
;;   component that the slash closes.
;; - Point on the target text of a symbolic link names the link target,
;;   through `tired--link-region' and `tired--link-path'.  The region
;;   comes from the printed suffix length, so a `tired-shorthand-rules'
;;   sigil never reaches a path answer, and the arrow belongs to neither
;;   region.
;; - `tired--forward-subtree' reads the BACKWARD argument of
;;   `forward-thing' and never N, because that function takes the smallest
;;   non-zero move of the providers for one symbol.
;; - `tired--entry-path' reads an entry struct, so test `tired-entry-p'
;;   first, or a section row signals `wrong-type-argument'.  A
;;   `tired-entry' row carries the network state that its directory read
;;   in the `remote' slot, and `tired--entry-remote-p' answers it.
;; - `tired-select-extension' keys a group with `file-name-extension' and
;;   an empty fallback, adds to the selection instead of toggling, and
;;   runs its body in `save-excursion'.  A narrow snapshot includes
;;   `tired--flagged-deletion', so a pending row stays on screen.
;; - `tired-copy-name' alternates between the name and the abbreviated
;;   path through `tired--copy-name-absolute', and every copy command
;;   reads one echo-area line from `tired--copy-targets', which receives
;;   a function of one entry.  `tired-next-line' and
;;   `tired-previous-line' clear that value, but `tired--beginning-of-name'
;;   must not, because a redraw calls that helper.
;; - A row must be a vector: Emacs 31 calls `aref' on it.
;; - The docstring of `tired-mode' names no key map: `define-derived-mode'
;;   appends `\\{tired-mode-map}' after the hook sentence.

;;; Code:

(require 'bookmark)
(require 'browse-url)
(require 'cl-lib)
(require 'dired)
(require 'filenotify)
(require 'project)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)
(require 'thingatpt)
;; The idle queue sits below this file, because `tired-elements' queues
;; its own kind there and the listing owns no part of it.
(require 'tired-queue)

;; `rx' builds the default rules of `tired-persistent-files', and the
;; compile expands them, so the library never loads at run time.
(eval-when-compile (require 'rx))

;; `tired-mode-map' binds commands that `tired-file-ops' defines.  The
;; declaration keeps the keymap free of a load-time dependency on the
;; file commands.
(declare-function tired-copy "tired-file-ops" (directory))
(declare-function tired-delete "tired-file-ops" nil)
(declare-function tired-delete-flagged "tired-file-ops" (paths))
(declare-function tired-delete-now "tired-file-ops" nil)
(declare-function tired-do-shell-command "tired-file-ops" (command))
(declare-function tired-mkdir "tired-file-ops" (directory))
(declare-function tired-move "tired-file-ops" (destination))
(declare-function tired-redo "tired-file-ops" nil)
(declare-function tired-rename "tired-file-ops" (name))
(declare-function tired-touch "tired-file-ops" (file))
(declare-function tired-undo "tired-file-ops" nil)

;; The entry points live in `tired', which requires this library.  The
;; declarations keep the commands below free of a load-time dependency
;; on the file above this one.
(declare-function tired "tired" (directory))
(declare-function tired-jump "tired" (&optional other-window))
(declare-function tired-magit-status "tired" nil)
(declare-function tired-other-window "tired" (directory))

;; `tired-sections' reads this option when it parses a Python file, and
;; the section cache names it, so the core reads it without a load-time
;; dependency on that file.
(defvar tired-python-section-depth)

;;; Options

(defgroup tired nil
  "Tabulated list directory editor."
  :group 'files
  :prefix "tired-")

(defcustom tired-hide-dotfiles nil
  "When non-nil, do not list entries whose name starts with a dot."
  :type 'boolean)

(defcustom tired-hidden-regexps nil
  "List of regexps that hide an entry from the listing.
Each regexp matches the entry name, and case does not matter.  A
matching entry leaves the listing, and the sections of a matching
file leave it too.  A matching directory hides its inserted children
as well.  The mode line reports how many entries the rules hide.
`tired-toggle-hidden' shows the entries that the rules hide."
  :type '(repeat regexp))

(defcustom tired-sort-by-extension t
  "When non-nil, sort a name by its file extension before its name.
The name sort compares extensions the way `ls -X' does and then
compares the whole name, so files of one kind group together.  The
comparison folds case, so a `.txt' group holds a `.TXT' file too.  A
name without an extension sorts before every extension, and a
dotfile counts as extensionless.  Directories stay first.  The
other sort keys keep the plain name order, in the tie-break too."
  :type 'boolean)

(defcustom tired-group-directories t
  "When non-nil, sort every directory before every file.
The rule holds for every sort column.  Set it to nil to interleave
directories and files, the way `dired' sorts by time.  A collapsed
chain row keeps the group of its entry, because the row stands for
that entry."
  :type 'boolean)

(defcustom tired-sort-states
  '(name-asc name-desc size-asc size-desc
    elements-asc elements-desc modified-asc modified-desc)
  "Sort states that `tired-sort' cycles.
Each state names a column and a direction.  The text before the
last hyphen is the column that `tired--sort-by-column' reads, and
the suffix `asc' or `desc' gives the direction.  `tired-sort'
selects a state by its position in this list, so one numeric
prefix names it.  The default leaves out the `mode' column.  Add
`mode-asc' and `mode-desc' to cycle that column too.  A mode sort
compares the octal permission bits of `tired--mode-octal', so a
`755' row lists before a `1000' row."
  :type '(repeat (choice (const :tag "Name, ascending" name-asc)
                         (const :tag "Name, descending" name-desc)
                         (const :tag "Size, ascending" size-asc)
                         (const :tag "Size, descending" size-desc)
                         (const :tag "Elements, ascending" elements-asc)
                         (const :tag "Elements, descending" elements-desc)
                         (const :tag "Modified, ascending" modified-asc)
                         (const :tag "Modified, descending" modified-desc)
                         (const :tag "Mode, ascending" mode-asc)
                         (const :tag "Mode, descending" mode-desc))))

(defcustom tired-date-format "%Y-%m-%d %H:%M"
  "Format string for the modification time column.
See `format-time-string' for the available conversions."
  :type 'string)

(defcustom tired-short-date nil
  "When non-nil, print the Modified column as ten digits.
A row then reads `2611281309' for 2026-11-28 13:09, the form of
`%y%m%d%H%M', and the option wins over `tired-date-format'.  The
six date digits add `tired-date-day' over `tired-date', and the time
keeps `tired-date' alone.  The column takes ten places instead of
the sixteen of the default long form, so the name column gains room
for six more.  The CSV and text exports keep `tired-date-format'
either way."
  :type 'boolean)

(defcustom tired-ignored-date-directory "/nix/store/"
  "Directory whose entries carry the epoch as their modification time.
A build stamps one second past the epoch on every path that it puts
in the Nix store, so the Modified cell of such a row holds a date
that no build chose, and it dims in `tired-ignored-face' the way a
mode that its type expects does.  A nil value turns the dim off, so
a file whose archive left the epoch keeps the plain face.  A
listing takes the value at its next redraw."
  :type '(choice (const :tag "Off" nil) directory)
  :group 'tired)

(defcustom tired-short-mode t
  "When non-nil, print the Mode column in octal.
A row then prints `755' instead of `drwxr-xr-x', and the column
aligns right and takes four places.  A set-user-ID, set-group-ID
or sticky bit adds a fourth digit, so `4755' and `1777' sit under
the three-digit form and the last digit lines up.  Every entry
type prints the same way, so a symbolic link shows `777' as well.
Set the option to nil for the long form,
where the group and the world write bits take
`tired-perm-write-face', the way Dired paints them.  Either form
dims a cell that holds the bits its entry type expects, so `644'
for a file, `755' for a directory and `777' for a link take
`tired-ignored-face' and an unusual mode stands out."
  :type 'boolean)

(defcustom tired-refresh-keeps-an-unchanged-listing t
  "When non-nil, a refresh keeps the rows that the disk did not change.
`tired-refresh' compares the modification time and the size of every
directory that the listing reads and of every expanded file.  A stamp
of a directory moves alone with a child that arrives or leaves, so a
listing whose stamps all match still reads the entry tables and
compares them, because a write to an existing file changes its own
size and time and keeps the stamp of its directory.  A listing whose
entries match then sorts no row and prints nothing again.  The size
walks still run, so a total that the disk changed below an unchanged
directory lands through the idle reprint.  Set the option to nil to
sort and reprint on every refresh."
  :type 'boolean
  :group 'tired)

(defcustom tired-auto-revert t
  "When non-nil, refresh the listing when a watched directory changes."
  :type 'boolean)

(defcustom tired-auto-revert-remote nil
  "When non-nil, watch a remote directory too.
A remote directory costs a network round trip for every
notification, and `file-notify-add-watch' fails on some TRAMP
methods.  This option defaults to nil, so a remote listing starts
without watches even when `tired-auto-revert' holds.  The
toggle command still works in the buffer, and it reports the
effective state."
  :type 'boolean)

(defcustom tired-auto-revert-delay 0.5
  "Seconds to wait after a file notification before refreshing.
A delay coalesces bursts of events, such as a build writing many
files, into one refresh."
  :type 'number)

(defcustom tired-display-buffer-action
  '(display-buffer-same-window (inhibit-same-window . nil))
  "Display action that `tired' uses for the listing.
The value takes the form that `display-buffer' accepts: a list of
action functions and an action alist.  The default replaces the
current buffer, like `dired'.  Set it to a pop-up action to give
the listing its own window, and add a `display-buffer-alist' entry
for a rule that depends on the buffer name.

Keep the list.  `display-buffer' reads a value that is any other
than a cons cell as the old request for another window, drops the
action function and adds `inhibit-same-window', so a bare function
symbol puts the listing in the wrong window."
  :type 'display-buffer--action-custom-type)

(defcustom tired-filter-delay 0.15
  "Seconds to wait before a typed filter redraws the listing.
A redraw walks the tree and prints every row, so a fast typist would
pay one redraw per keystroke.  The delay coalesces a burst of
keystrokes into one redraw, and the exit and quit keys apply the
pending text at once.  Set the value to 0 to redraw on every
keystroke."
  :type 'number
  :group 'tired)

(defcustom tired-filter-quit-commands '(keyboard-quit keyboard-escape-quit)
  "Commands that clear the name filter before they run.
The listing reads `this-command' in `pre-command-hook', so one list
covers every key that runs such a command, `M-x' included, and a user
binding reaches the same clear.  `tired-evil.el' adds
`evil-force-normal-state' to the list, so the evil quit key clears
the filter too."
  :type '(repeat symbol)
  :group 'tired)

(defcustom tired-after-redraw-hook nil
  "Hook that runs at the end of every redraw of a listing.
The hook runs with the listing buffer current, after the redraw
restores point, paints the selection and updates the mode line, so
a body reads the printed rows and the final point.  A redraw that a
name edit suspends runs no hook, and a refresh of an unchanged
listing runs no hook either, because neither pass prints a row.
A library that paints overlays on the printed rows belongs here,
because `tabulated-list-print' erases the buffer and the erase
collapses every overlay that another library put on the text.
A body never runs a view command and never changes the buffer: the
redraw calls this hook, so a redraw here loops forever."
  :type 'hook
  :group 'tired)

(defcustom tired-collapse-single-child t
  "When non-nil, collapse a single-entry directory chain into one row.
The chain runs while a directory holds exactly one entry.  It stops
at the first branch, so the collapsed row names the last entry of
the chain, file or directory.  The row shows the path relative to
the listed directory, uses the attributes of the leaf, and keeps the
directory's position in the listing.  The row acts as the leaf for
open, selection and copy, and a directory leaf still expands."
  :type 'boolean)

(defcustom tired-expand-all-if-fits t
  "When non-nil, fill the window with subdirectories when it opens.
The listing tries the whole tree when a window first shows it.  The
fill goes level by level and stops when the next row would pass the
window body, so a deep subtree never takes the rows that its
siblings earn.  A cut listing carries `[tree cut]' in the mode line,
because a row of a cut tree reads like a row of a small tree.  A
remote directory and a directory that `tired-hidden-regexps' or
`tired-hide-dotfiles' hides stay collapsed, because each level costs
a directory read.  The attempt runs once per buffer, so a collapse
that the user makes later stays in place.  See
`docs/adr/0027-expand-a-whole-tree-that-fits.md' and
`docs/adr/0031-fill-the-window-by-level-and-mark-the-cut.md'."
  :type 'boolean)

(defcustom tired-name-column-min-width 20
  "Minimum width of the name column.
The column grows to the longest visible name, up to the window width
minus the other columns."
  :type 'integer)

(defcustom tired-check-symlinks t
  "When non-nil, check whether a symbolic link resolves.
A link that does not resolve gets `tired-broken-symlink-face'.
Set the value to nil for remote directories, where the check costs
one network round trip per link."
  :type 'boolean)

(defcustom tired-directory-size nil
  "When non-nil, show the recursive size of each directory.
The size column then sums the bytes of every regular file under the
directory.  Symbolic links stay unfollowed.  A deep tree costs one
directory read per directory, and the idle queue spreads those
reads over several passes.  `tired-size-cache-ttl' then serves every
later redraw from a global memo table, and a refresh re-walks the
directories that it shows.  A remote directory never
shows a total, because the walk would cost one network round trip
per file.  A directory that `tired-directory-size-exclude' names
costs no walk either.  A nil `tired-directory-size-walk' queues no
walk at all, so the column shows the totals that earlier walks
stored, and the setter of that option drops them.
`M-x tired-compute-sizes' fills the table once without turning the
option back on."
  :type 'boolean)

(defcustom tired-directory-size-walk t
  "When nil, Tired queues no recursive directory size walk.
`tired-directory-size' still governs the column, but a directory
without a total shows no size, keeps its plain directory face and
adds no byte to the mode line.  Set this option through Customize or
`setopt', so the setter drops the walks that wait in the idle queue,
empties the totals and the child counts that earlier walks stored,
and redraws every Tired buffer.  The setter also queues every Tired
buffer again when the value turns back on, so a shown listing walks
at once and a hidden one walks at its next display.  A plain `setq'
runs no setter, so a walk that already waits still runs and the total
that it stores stays on screen.  `M-x tired-compute-sizes' fills the
cache once, even while this option is nil, and a prefix argument
recomputes every shown directory.  The Elements column, the
single-child collapse and the whole-tree expansion keep their own
options."
  :type 'boolean
  ;; The standard value must not run the setter while this file loads,
  ;; because the setter redraws the listings and calls functions that
  ;; the rest of the file defines.
  :initialize #'custom-initialize-default
  :set #'tired--size-walk-set)

(defcustom tired-directory-size-exclude nil
  "List of regexps that name directories without a recursive size.
A directory that matches one regexp costs no walk, the way a remote
directory costs none: its size cell stays empty, its subtree adds
nothing to the total of a parent directory, and it counts as no byte
in the mode line.  Each regexp matches the absolute directory name,
both with and without a trailing slash, so a rule that ends in a
slash covers the whole subtree below a mount point and a rule that
ends in a string-end anchor covers one directory alone.  Set this
option for a mounted network directory that `file-remote-p' does not
reach."
  :type '(repeat regexp))

(defcustom tired-persistent-directories nil
  "List of regexps that name directories with a permanent cache.
A directory that matches keeps its cached size and its cached element
counts for the whole Emacs session.  No redraw, no refresh and no
`tired-size-cache-ttl' window drops them, and no idle pass walks the
subtree again.  Each regexp matches the absolute directory name, both
with and without a trailing slash, the way
`tired-directory-size-exclude' does, so a rule that ends in a slash
covers every directory below a mount point and a rule that ends in a
string-end anchor covers one directory alone.  Set this option for a
directory whose content never changes, such as a Nix store or an IPFS
mount.  A directory without a cached total takes one walk, so the
first listing of such a root pays one walk of every directory that it
shows.  A rule takes the auto-revert watch of its subtree as well,
because no change arrives there: a new child reaches the listing
through `tired-refresh' alone.  The permanent tables hold one entry
per directory and per file that a read reached, for the session.
Leave the value nil to keep the memory bound of the cache windows."
  :type '(repeat regexp))

(defcustom tired-persistent-files
  (list
   ;; A loose object: objects/ab/cdef..., 38 hex digits for SHA-1 and
   ;; 62 for SHA-256.
   (rx ".git/objects/" (= 2 (any "0-9a-f")) "/"
       (or (= 38 (any "0-9a-f")) (= 62 (any "0-9a-f"))) string-end)
   ;; A pack file and its side files.
   (rx ".git/objects/pack/pack-"
       (or (= 40 (any "0-9a-f")) (= 64 (any "0-9a-f"))) "."
       (or "idx" "pack" "rev" "bitmap" "mtimes" "keep" "promisor")
       string-end))
  "List of regexps that name files whose attributes never change.
A file that matches keeps its size in a session table, and no size
walk reads that attribute again.  The name of a content-addressed
file carries its hash, so a repository that gains new objects never
changes a file that it already holds.  Each regexp matches the
absolute file name, so a rule can name the hash of such a file, as
the two default rules do for a Git object and a Git pack file.  A
directory and a symbolic link never enter the table, so a hit names
a regular file alone.  The rule states that the file never changes:
a path that a build rewrote keeps the old size until the user runs
`tired-clear-caches'.  The table holds one row per file that a walk
reached, for the whole session."
  :type '(repeat regexp))

(defcustom tired-size-cache-ttl 60
  "Seconds a computed directory size stays valid.
A total sums a whole subtree, so an edit deep in the tree can change
a size that a listing already shows.  A cached total serves every
redraw inside this window, and a stale total stays on screen until
the window ends.  A refresh queues a walk of every directory that it
shows, so a change that a refresh reads from the disk reaches the
column and the empty-directory mark one idle pass later.  Set the
value to 0 to drop the total at every refresh, so the cell empties
until the walk fills it again.  A garbage collection hook cannot
replace this window: Emacs collects garbage several times during one
walk of a large tree, so such a hook would empty the table faster
than it fills."
  :type 'natnum)

(defcustom tired-directory-size-budget 0.2
  "Seconds that one idle pass spends on one directory size walk.
The redraw itself reads the memo table alone, so it never walks a
tree.  A walk stops when its own budget ends and leaves the rest of
its totals for the next idle pass, whatever the budget of another job
in the queue holds.  Set the value to nil to run a walk until it ends,
and `input-pending-p' still stops the pass when a key waits."
  :type '(choice (natnum :tag "Seconds") (const :tag "No budget" nil)))

(defcustom tired-dwim-target t
  "When non-nil, `tired-copy' and `tired-move' read a destination.
The commands scan the windows of the frame, the way
`dired-dwim-target-next' does.  When another window shows a Tired
buffer for another directory, a command copies or moves the
targets into that directory at once and asks no question.  When no
such window exists, the command prompts in the minibuffer."
  :type 'boolean)

(defcustom tired-delete-delay 3
  "Seconds that `tired-delete' waits before it removes its targets.
A positive value marks the target rows with `tired-flagged-deletion'
and starts a countdown of that many seconds.  Any change of the
selection starts the countdown again, and `tired-select-none' drops
every mark, so a misplaced command costs no bytes.  When the
countdown ends, Tired removes exactly the marked paths.  A nil or
zero value deletes at once, as the command always did."
  :type '(choice (number :tag "Seconds")
                 (const :tag "Delete at once" nil)))

(defcustom tired-name-faces nil
  "Alist of rules that colorize entry names.
Each rule starts with a REGEXP that matches the entry name.  A rule
whose third element is an integer paints only that submatch, so the
rest of the name keeps its own face.  Any other rule paints the whole
name, and the first such rule wins.  The integer form costs one group
in the regexp and paints the text of that group.

A rule reaches files, symbolic links and special files.  A directory
keeps its own face.  FACE holds a face name, or a list of face names
and anonymous faces, so a rule can add an attribute to a color.  An
earlier list element has higher priority.  Partial rules apply in
list order, so a later rule paints over an earlier one on text both
rules cover.  The default is nil, so only the Dired faces colorize a
name."
  :type '(alist :key-type regexp :value-type sexp))

(defcustom tired-shorthand-rules nil
  "Alist of rules that shorten the target text of a symbolic link.
Each rule pairs a REGEXP with a SIGIL string.  The regexp matches the
target text of one link.  The first rule that matches wins, the sigil
replaces the matched text, and the rest of the target stays, so a
rule that names a noisy path prefix keeps the readable tail.  A nil
list prints the whole target.

The option changes the display alone.  Every command reads the real
path, so open, rename, copy, move and export keep the true target."
  :type '(alist :key-type regexp :value-type string))

(defcustom tired-file-handlers
  '(("\\.org\\'" . tired-file-sections-org)
    ("\\.el\\'" . tired-file-sections-elisp)
    ("\\.rs\\'" . tired-file-sections-rust)
    ("\\.go\\'" . tired-file-sections-go)
    ("\\.pyi?\\'" . tired-file-sections-python)
    ("\\.\\(?:md\\|markdown\\)\\'" . tired-file-sections-markdown)
    ("/Cargo\\.toml\\'" . tired-file-sections-cargo)
    ("\\.kicad_sch\\'" . tired-file-sections-kicad-sch)
    ("\\.tar\\'" . tired-file-sections-tar)
    ("\\.tar\\.\\(?:gz\\|zst\\)\\'" . tired-file-sections-tar)
    ("\\.parquet\\'" . tired-file-sections-parquet)
    ("\\.pmtiles\\'" . tired-file-sections-pmtiles)
    ("\\.\\(?:db\\|sqlite\\|sqlite3\\)\\'" . tired-file-sections-sqlite))
  "Alist of regexp to a function that extracts sections from a file.
The regexp matches the absolute file name, and the first match wins.
The function receives the file name and runs in a temporary buffer
that holds the file contents.  It selects its own major mode, then
returns a list of plists with the keys `:label', `:line', `:level'
and `:kind', plus the optional keys `:column', `:action' and
`:count'.  An `:count' number fills the Elements cell of the
section row, and any other value leaves it empty.  An empty list
means the file has no sections.  A handler named in
`tired-section-path-handlers' gets the empty buffer instead."
  :type '(alist :key-type regexp :value-type function))

(defcustom tired-section-path-handlers
  '(tired-file-sections-parquet tired-file-sections-pmtiles)
  "Handlers that read the file from its name alone.
`tired-file-sections' fills the buffer of a handler with the file
contents before it calls the handler, because a parser that the
`treesit' modes, Org and Emacs Lisp run needs them.  A handler here
reads the bytes that it wants itself, so the buffer stays empty and
a large file costs neither the read nor the memory of a copy of
itself.  The Parquet handler reads the footer at the end of a file,
so a whole-file copy would cost a megabyte per megabyte for
nothing.  The PMTiles handler reads the 127-byte header and the
metadata range that the header names, so a large archive costs no
copy of its tile data."
  :type '(repeat function))

(defcustom tired-section-file-size-limit nil
  "Largest file size in bytes that a section handler reads.
A file above the limit keeps its plain row and runs no handler.  Nil
means no limit.  A handler reads the whole file into a temporary
buffer, so a very large file costs memory and a visible pause.  The
limit reads the size that the file system reports, before that read,
and a skipped file enters no section cache, so a larger limit takes
effect on the next redraw.  A handler in `tired-section-path-handlers'
reads only the bytes that it needs, so the limit still applies but
guards no whole-file copy there."
  :type '(choice (const :tag "No limit" nil) integer))

(defcustom tired-org-narrow-on-open t
  "When non-nil, narrow an org buffer to the subtree that RET visits.
RET on an org heading visits the file and then narrows to that
heading, so the visited buffer shows one subtree.  The narrow runs
only in Org mode and only when point sits on a heading.  A section
action keeps this option out of the parsed section, so a change
takes effect on the next open without a re-parse."
  :type 'boolean)

(defface tired-directory-face
  '((t :inherit dired-directory))
  "Face for directory names.")

(defface tired-directory-suffix-face
  '((t :inherit parenthesis))
  "Face for the slash that marks a directory row.
The slash stays a separate run of text, so a theme colors it alone.")

(defface tired-symlink-face
  '((t :inherit dired-symlink))
  "Face for the name of a symbolic link.")

(defface tired-symlink-target-face
  '((t :inherit dired-symlink-filename))
  "Face for the target of a symbolic link.")

(defface tired-broken-symlink-face
  '((t :inherit dired-broken-symlink))
  "Face for a symbolic link whose target does not exist.")

(defface tired-special-face
  '((t :inherit dired-special))
  "Face for sockets, pipes and device files.")

(defface tired-ignored-face
  '((t :inherit dired-ignored))
  "Face for names that match `completion-ignored-extensions'.
An empty directory takes the face too, so a row that holds no byte
dims as one run.  The Mode column takes the face for a permission
set that the entry type expects, and so does the Modified column for
the epoch that a build stamps on a path of
`tired-ignored-date-directory'.")

(defface tired-perm-write-face
  '((t :inherit dired-perm-write))
  "Face for the write permission of a group- or world-writable file.
The face paints the `w' character alone, as
`dired-font-lock-keywords' paints it.")

(defface tired-selected-face
  '((t :inherit dired-marked :extend t))
  "Face for entries in the transient selection.
The face inherits `dired-marked', so a theme colors a selected row the
way it colors a marked row in Dired.")

(defface tired-flagged-deletion
  '((t :inherit dired-flagged :extend t))
  "Face for entries that wait for a delayed `tired-delete'.
The face inherits `dired-flagged', so a theme colors a flagged row the
way it colors a row that Dired flagged for deletion.  An overlay
paints the whole line, as the selection does.")

(defface tired-section-face
  '((t :inherit default))
  "Face for a section row without a more specific face.")

(defface tired-section-heading-face
  '((t :inherit bold))
  "Face for a section row whose kind is `heading'.")

(defface tired-date
  '((t :inherit org-date))
  "Face for the modification time column.
The column takes the Org date face, so a theme colors the stamp the
way it colors a date in an Org file.  With `tired-short-date' set,
the date digits of the stamp add `tired-date-day' over this face.")

(defface tired-date-day
  '((t :inherit bold))
  "Face for the date part of a short modification time.
`tired-short-date' paints the year, the month and the day of the
`%y%m%d%H%M' stamp with this face beside `tired-date', so the date
stands out and the time keeps `tired-date' alone.")

(defface tired-file-size
  '((t :inherit default))
  "Face for the size column.
The face inherits `default', so a theme colors a size through this
face alone and Tired names no outside package.")

;;; Entry and section structs

(cl-defstruct (tired-entry (:constructor tired--entry-create))
  "One entry of a directory listing.
NAME is the file name without its directory.  PATH is the absolute
file name.  TYPE is one of `directory', `file', `symlink' or
`special'.  DIRP is non-nil for real directories only.  SIZE is the
size in bytes.  MTIME is a float time value.  MODE is the permission
string as returned by `file-attribute-modes'.  LINK is the link
target for symbolic links.  BROKEN is non-nil when a symbolic link
does not resolve.  COLLAPSED is non-nil on a display clone of a
single-entry chain, whose NAME holds the relative path.  REMOTE is
non-nil for a row on a network file system, nil for a local row, and
the symbol `unknown' for a row that no directory read built, so the
code that needs the answer asks `file-remote-p' once."
  name
  path
  type
  dirp
  size
  mtime
  mode
  link
  broken
  collapsed
  (remote 'unknown))

(cl-defstruct (tired-section (:constructor tired--section-create))
  "One row that a file handler extracted from a file.
LABEL is the display string without indentation.  PATH is the
absolute file name that holds the section.  LINE is 1-based.  COLUMN
is 0-based, or nil.  LEVEL is the nesting level that the handler
declared.  PARENT is the line of the section row that holds this one,
or nil.  KIND is a symbol such as `heading' or `function'.  ACTION
is nil for a plain visit, or a function, or a cons of a function and
its arguments.  COUNT is an optional number that the Elements column
prints, or nil for an empty cell."
  label
  path
  line
  column
  level
  parent
  kind
  action
  count)

(defvar-local tired--directory nil
  "Absolute name of the directory shown in the current buffer.")

;;; Buffer state

(defvar-local tired--tables nil
  "Hash table mapping absolute directory names to entry tables.")

(defvar-local tired--inserted nil
  "Hash table of the directory children that the listing prints.
`tired--open-key' names a key: the branch beside the path.  One
path can print below two extra rows, and each of them expands on its
own, so the branch names the printed place and the path names the
directory that fills it.")

(defvar-local tired--branch-table nil
  "Hash table mapping a walked row cons to the branch that prints it.
`tired--display-rows' fills it, so the whole-tree fill reads the
branch of a row that it took from the walk.  An `eq' table, because
one row cons names one printed place.")

(defvar-local tired--row-branches []
  "Vector holding the branch of every printed line.
Element `i' holds the branch that prints line `i+1', and nil names
the tree that the listing roots.  `tired--redraw-buffer' fills the
vector from the walk, so a command reads the branch of the row at
point for one read.")

(defvar-local tired--sort-key 'name
  "Column used to sort the listing.
One of `name', `size', `modified', `elements' or `mode'.")

(defvar-local tired--sort-flip nil
  "When non-nil, sort the listing in descending order.")

(defvar-local tired--filter nil
  "Name substring used to filter the listing, or nil.")

(defvar-local tired--hide-dotfiles nil
  "When non-nil, hide entries whose name starts with a dot.")

(defvar-local tired--hidden-total 0
  "Number of entries that `tired-hidden-regexps' matches.
The redraw counts them, so the mode line reads one number.")

(defvar-local tired--show-hidden nil
  "When non-nil, show the entries that `tired-hidden-regexps' hides.")

(defvar-local tired--copy-name-absolute nil
  "When non-nil, `tired-copy-name' copies a full path.
The command flips the value after each call, so one key alternates
between the name and the path.  A line motion clears the value, so
the first copy on a new row uses the name.")

(defvar-local tired--selection nil
  "List of absolute file names in the transient selection.")

(defvar-local tired--selection-set nil
  "Hash set of the paths in `tired--selection'.")

(defvar-local tired--narrowed nil
  "List of paths shown exclusively, or nil when the listing is wide.")

(defvar-local tired--narrowed-set nil
  "Hash set of the paths in `tired--narrowed'.")

(defvar-local tired--header-base nil
  "Header line string built by `tabulated-list-init-header'.")

(defvar-local tired--mode-line-base nil
  "Mode line format without the Tired part.
`tired--update-mode-line' appends the Tired string to this list.")

(defvar-local tired--mode-line-cache ""
  "Tired part of the mode line, as `tired--update-mode-line' left it.
Redisplay reads this string, so it costs no tree walk.  Do not
compute it from a `:eval' element.")

(defvar-local tired--mode-line-region nil
  "Region state that `tired--mode-line-cache' was built from.
`tired--mode-line-maybe-update' compares it against the current
region and rebuilds the cache when the two differ.")

(defvar-local tired--rows nil
  "Visible rows of the current redraw, as (ROW . DEPTH) conses.
`tired--redraw' walks the tree once and leaves the result here, so
the name column width and the printed rows read one list instead of
two.  The value is nil outside a redraw, so any other caller walks
the tree itself and never sees a stale row set.")

(defvar-local tired--rows-ready nil
  "Non-nil while `tired--rows' holds the rows of the current redraw.
An empty listing sets `tired--rows' to nil, so this flag keeps
`tired--visible-rows' from walking the tree again.  The flag is nil
outside a redraw, so any other caller walks the tree itself.")

(defvar-local tired--subtree-starts []
  "Vector of buffer positions that start a subtree.
Element `i' holds the start of the line that prints the `i'th
subtree of the listing, in print order.  `tired--redraw-buffer'
fills the vector after each print from `tired--rows', so
`tired-subtree-bounds' costs one search of it.  A name edit empties
the vector, because a longer name moves every later line start.")

(defvar-local tired--watches nil
  "Hash table of watched directory names to file descriptors.
A listing that collapses chains watches thousands of directories, so
the table keeps one entry per path and a sync costs one lookup.")

(defvar-local tired--revert-timer nil
  "Pending `tired-auto-revert-delay' timer, or nil.")

(defvar-local tired--filter-timer nil
  "Pending `tired-filter-delay' timer, or nil.")

(defvar-local tired--flagged-deletion nil
  "List of paths that a delayed `tired-delete' waits to remove.
The list keeps the order in which the flags joined.  A flagged path
never joins `tired--selection', because the countdown owns it.")

(defvar-local tired--flagged-deletion-set nil
  "Hash set of the paths in `tired--flagged-deletion'.")

(defvar-local tired--delete-timer nil
  "Pending `tired-delete-delay' countdown, or nil.")

(defconst tired--delete-retry-delay 0.2
  "Seconds that a countdown waits for an active minibuffer prompt.")

(defconst tired--revert-retry-delay 0.5
  "Seconds that a file change waits for an active minibuffer prompt.")

(defvar-local tired--collapse-cache nil
  "Hash table mapping a directory to its `tired--chain' result.
A refresh keeps the table and bumps `tired--collapse-generation', so
a chain result survives one refresh until a directory that it walked
reports another stamp.")

(defvar-local tired--collapse-generation 0
  "Counter that a refresh bumps when it re-reads the disk.
A chain result records the generation that computed it, so a redraw
inside one generation trusts the table and reads nothing, and the
first redraw after a refresh checks the stamps of the walked
directories.")

(defvar-local tired--listing-stamps nil
  "Alist of the paths that the last read covered to their stamp.
A path holds its `(MTIME . SIZE)' pair.  `tired-refresh' compares it,
so a listing that the disk did not change reprints nothing.")

(defvar-local tired--expanded nil
  "Hash set of the files whose sections the listing shows.
Keyed by `tired--open-key', so the sections follow the printed row
that opened them.  `tired--sections' keeps the parse of the path
alone, because two copies of one file read the same bytes.")

(defvar-local tired--sections nil
  "Hash table mapping an absolute file name to its parsed sections.
The value is a cons of the file modification time and the section
list.  A changed time re-parses the file.")

(defvar-local tired--folded nil
  "Hash set of folded sections.
A key holds the branch of the printed row beside `tired--section-key',
so a fold follows the copy that the user folded.")

(defvar-local tired--expand-fits-done nil
  "Non-nil when the whole-tree expansion of this buffer finished a try.
The listing tries once per buffer lifetime, so a collapse that the
user makes later stays in place.")

(defvar-local tired--expand-fits-pending nil
  "Non-nil while the whole-tree expansion waits for a window.
`tired-noselect' redraws before `display-buffer' picks a window, so
`window-buffer-change-functions' finishes the attempt.")

(defvar-local tired--expand-fits-timer nil
  "Pending timer that finishes a whole-tree expansion, or nil.")

(defvar-local tired--expand-fits-cut nil
  "Non-nil when the whole-tree fill left a directory collapsed.
The budget or the printed pixels of the window stopped the fill, so
the listing holds a prefix of the tree.  The mode line reports the
cut tree, because a collapsed row of a cut tree reads like a
collapsed row of a small tree.")

(defvar-local tired--name-edit nil
  "Non-nil while the listing shows editable name cells.
`tired-name-edit-mode' sets it, and `tired-edit-names' turns that
mode on.  A reprint then erases what the user typed, so
`tired--redraw' draws nothing while the value holds.")

;;; Elements hooks

(defvar tired--elements-value-function nil
  "Function that returns the element count of a row, or nil.
`tired-elements' installs it, so the core keeps the Elements column,
its sort key and its cell while the library holds the counts.  A nil
value prints an empty cell and sorts every row as unknown.")

(defvar tired--elements-queue-function nil
  "Function that queues the rows of the current redraw for a count.
`tired--redraw-buffer' calls it after the print, and
`tired-elements' installs it.")

(defvar tired--elements-prune-function nil
  "Function that drops stale element counts.
`tired--reload-tables' calls it on refresh, and `tired-elements'
installs it.")

;;; Entries, tables and sorting

(defun tired--read-entries (directory &optional noerror)
  "Return a hash table of entries for DIRECTORY.
The table maps file names to `tired-entry' structs.  One
`file-remote-p' call answers the network state of every row of the
directory, so a redraw asks no second time per row.  With NOERROR,
return nil for an unreadable directory instead of signaling."
  (declare (side-effect-free t))
  (let ((pairs nil)
        (readable t))
    (condition-case err
        (setq pairs (directory-files-and-attributes directory nil nil t))
      (error
       (if noerror
           (setq readable nil)
         (signal (car err) (cdr err)))))
    (when readable
      (let ((table (make-hash-table :test #'equal))
            (remote (if (file-remote-p (file-name-as-directory directory))
                        t
                      'local)))
        (dolist (pair pairs)
          (let ((name (car pair)))
            (unless (member name '("." ".."))
              (puthash name (tired--make-entry directory name (cdr pair)
                                                remote)
                       table))))
        table))))

(defsubst tired--path-in-directory (directory name)
  "Return the path that DIRECTORY joins to NAME, keeping a tilde a name.
NAME is one path component, so it never reaches `expand-file-name'
alone: that reads a leading tilde as the home directory."
  (declare (side-effect-free t))
  (expand-file-name (concat (file-name-as-directory directory) name)))

(defun tired--make-entry (directory name &optional attributes remote)
  "Return the `tired-entry' that DIRECTORY lists as NAME.
ATTRIBUTES defaults to the result of `file-attributes' for the file.
`tired--read-entries' passes attributes that it already fetched.
REMOTE carries the network state that the caller read for DIRECTORY:
the symbol `local' for a local directory, any other non-nil value for
a remote one, and nil to ask `file-remote-p' for this row."
  (declare (side-effect-free t))
  (let* ((path (tired--path-in-directory directory name))
         (attributes (or attributes (file-attributes path)))
         (type (file-attribute-type attributes))
         (remote (cond ((eq remote 'local) nil)
                       (remote t)
                       (t (and (file-remote-p path) t)))))
    (tired--entry-create
     :name name
     :path path
     :type (pcase type
             ('t 'directory)
             ((pred stringp) 'symlink)
             ('nil 'file)
             (_ 'special))
     :dirp (eq t type)
     :size (file-attribute-size attributes)
     :mtime (float-time (file-attribute-modification-time attributes))
     :mode (file-attribute-modes attributes)
     :link (and (stringp type) type)
     :broken (and (stringp type) (tired--broken-link-p path))
     :remote remote)))

(defun tired--broken-link-p (path)
  "Return non-nil when the symbolic link at PATH does not resolve.
A circular link counts as broken.  The user option
`tired-check-symlinks' turns the check off."
  (declare (side-effect-free t))
  (and tired-check-symlinks
       (not (ignore-errors (file-exists-p (file-truename path))))))

(defun tired--path-key (path)
  "Return the identity of PATH in the tables that key a path.
Join the absolute name as plain text and drop the trailing slash of a
directory, so one file reaches one key however its caller spelled the
name.  Never call `file-truename': it costs one file round trip per
path component, and a symbolic link keeps its own key.  The result is
a table key alone, so no caller reads it back as a path that it may
rename to: a name of `~' stays a name here, while
`tired--name-target' deliberately leaves `expand-file-name' out."
  (declare (side-effect-free t))
  (directory-file-name (expand-file-name path)))

(defun tired--path-under-p (path parent)
  "Return non-nil when PATH is PARENT or lies below it."
  (declare (side-effect-free t))
  (let ((path (tired--path-key path))
        (parent (tired--path-key parent)))
    (or (equal path parent)
        (string-prefix-p (file-name-as-directory parent) path))))

(defun tired--path-rebase (path from to)
  "Return PATH with the prefix FROM replaced by TO.
Return PATH unchanged when it does not lie below FROM.  The result
is an absolute path without a trailing slash."
  (declare (side-effect-free t))
  (let ((key (tired--path-key path))
        (from (tired--path-key from))
        (to (tired--path-key to)))
    (cond
     ((equal key from) to)
     ((string-prefix-p (file-name-as-directory from) key)
      (concat (file-name-as-directory to)
              (substring key (length (file-name-as-directory from)))))
     (t path))))

(defun tired--buffer-name (directory)
  "Return the Tired buffer name for DIRECTORY."
  (declare (side-effect-free t))
  (format "Tired: %s" (abbreviate-file-name directory)))

(defun tired--rebase-open-key (kind key from to)
  "Return KIND's KEY rebased from FROM to TO."
  (declare (side-effect-free t))
  (let* ((branch (car key))
         (identity (cdr key))
         (new-branch
          (if (consp branch)
              (let ((path (tired--path-rebase (cdr branch) from to)))
                (if (equal path (cdr branch))
                    branch
                  (cons (car branch) path)))
            branch))
         (new-identity
          (pcase kind
            ((or 'inserted 'expanded)
             (tired--path-rebase identity from to))
            ('folded
             (cons (tired--path-rebase (car identity) from to)
                   (cdr identity)))
            (_ identity))))
    (cons new-branch new-identity)))

(defun tired--rename-open-paths (from to)
  "Rewrite the open paths below FROM to TO in the current buffer."
  (dolist (kind '(inserted expanded folded))
    (let ((table (tired--open-table kind)))
      (when (hash-table-p table)
        (let (changes)
          (maphash (lambda (key value)
                     (let ((new-key (tired--rebase-open-key kind key from to)))
                       (unless (equal new-key key)
                         (push (list key new-key value) changes))))
                   table)
          (dolist (change changes)
            (remhash (nth 0 change) table)
            (puthash (nth 1 change) (nth 2 change) table)))))))

(defun tired--rename-tired-buffers (from to)
  "Point every Tired buffer listing FROM or below at TO.
Update each buffer's directory, `default-directory',
`list-buffers-directory', open paths and buffer name, as
`dired-rename-subdir' does for Dired buffers.  Skip a buffer with
an open name edit, because its printed rows and edit regions still
belong to the old directory.  Leave the listing refresh to the
caller."
  (let ((from (tired--path-key from))
        (to (tired--path-key to)))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (and (derived-mode-p 'tired-mode)
                   tired--directory
                   (not tired--name-edit)
                   (tired--path-under-p tired--directory from))
          (let ((directory
                 (file-name-as-directory
                  (tired--path-rebase tired--directory from to))))
            (tired--rename-open-paths from to)
            (setq tired--directory directory
                  default-directory directory
                  list-buffers-directory directory)
            (let ((name (tired--buffer-name directory)))
              (unless (or (equal name (buffer-name))
                          (get-buffer name))
                (rename-buffer name)))))))))

(defun tired--in-narrow-p (entry)
  "Return non-nil when ENTRY is inside the narrow snapshot."
  (declare (side-effect-free t))
  (or (not tired--narrowed)
      (and (hash-table-p tired--narrowed-set)
           (gethash (tired-entry-path entry) tired--narrowed-set))))

(defun tired--hidden-name-p (name)
  "Return non-nil when a regexp in `tired-hidden-regexps' matches NAME."
  (declare (side-effect-free t))
  (let ((case-fold-search t))
    (seq-some (lambda (regexp) (string-match-p regexp name))
              tired-hidden-regexps)))

(defun tired--hidden-p (entry)
  "Return non-nil when the listing holds ENTRY back as hidden.
A collapsed row tests each slash-separated component, so a rule that
names an entry reaches the first component and a rule with a slash
never matches a whole chain."
  (declare (side-effect-free t))
  (and (not tired--show-hidden)
       (save-match-data
         (seq-some #'tired--hidden-name-p
                   (split-string (tired-entry-name entry) "/" t)))))

(defun tired--chain-name-hidden-p (name)
  "Return non-nil when NAME, one link of a collapsed chain, stays hidden.
The link carries its own name and no path, so a dotfile rule that
reads the last component matches here as it does on a real row."
  (declare (side-effect-free t))
  (or (and (not tired--show-hidden)
           (tired--hidden-name-p name))
      (and tired--hide-dotfiles
           (string-prefix-p "." name))))

(defun tired--name-dotfile-p (name)
  "Return non-nil when NAME holds a dotfile component.
A collapsed row holds a relative path, so every slash-separated
component takes the dotfile rule."
  (declare (side-effect-free t))
  (save-match-data
    (seq-some (lambda (component) (string-prefix-p "." component))
              (split-string name "/" t))))

(defun tired--name-visible-p (entry)
  "Return non-nil when ENTRY passes the hidden, dotfile and name filters."
  (declare (side-effect-free t))
  (let ((case-fold-search t))
    (and (not (tired--hidden-p entry))
         (or (not tired--hide-dotfiles)
             (not (tired--name-dotfile-p (tired-entry-name entry))))
         (or (null tired--filter)
             (string-match-p (regexp-quote tired--filter)
                             (tired-entry-name entry))))))

(defun tired--entry-visible-p (entry)
  "Return non-nil when ENTRY passes the narrow, dotfile and name filters."
  (declare (side-effect-free t))
  (and (tired--in-narrow-p entry)
       (tired--name-visible-p entry)))

(defun tired--sort-extension (entry)
  "Return the extension of ENTRY, folded to lower case.
A name without an extension returns an empty string, so it sorts
before every real extension."
  (declare (pure t) (side-effect-free t))
  (downcase (or (file-name-extension (tired-entry-name entry)) "")))

(defun tired--shown-size (entry)
  "Return the byte count that the size column shows for ENTRY, or nil.
A file shows its own size.  A symbolic link shows nothing, because
`file-attribute-size' reads the length of its target text and never
the size of the file that the target names.  A directory shows the
total of its subtree when `tired-directory-size' holds and the memo
table holds a total.  A total that the memo table holds shows even
while `tired-directory-size-walk' is nil, because reading it costs no
walk, although the setter of that option empties the table.
A remote directory, a directory that
`tired-directory-size-exclude' names and a walk that the idle queue
has not finished show nothing, so the value stays nil."
  (declare (side-effect-free t))
  (cond
   ((eq (tired-entry-type entry) 'symlink) nil)
   ((not (tired-entry-dirp entry)) (or (tired-entry-size entry) 0))
   ((not tired-directory-size) nil)
   ((tired--size-skip-p (tired-entry-path entry) entry) nil)
   (t (tired--directory-total (tired-entry-path entry)))))

(defun tired--directory-matches-p (directory regexps)
  "Return non-nil when DIRECTORY matches one regexp of REGEXPS.
Match the absolute name both with and without a trailing slash, so a
rule that ends in a slash covers every directory below a mount point
and a rule that ends in a string-end anchor covers one directory
alone."
  (declare (pure t) (side-effect-free t))
  (when (and (stringp directory) regexps)
    (let* ((name (tired--path-key directory))
           (slashed (file-name-as-directory name)))
      (seq-some (lambda (regexp)
                  (or (string-match-p regexp name)
                      (string-match-p regexp slashed)))
                regexps))))

(defun tired--persistent-p (directory)
  "Return non-nil when DIRECTORY keeps its cache for the session.
`tired-persistent-directories' holds the rules."
  (declare (side-effect-free t))
  (tired--directory-matches-p directory tired-persistent-directories))

(defvar tired--persistent-file-cache (make-hash-table :test #'equal)
  "Session table of the sizes of `tired-persistent-files'.
The key holds the absolute name of a regular file and the value its
size in bytes.  A size walk that reaches such a name adds the value
and reads no attribute, so a Git object directory costs one name
read per directory after its first walk.  A directory and a
symbolic link never enter the table, so a hit names a regular file
alone.  `tired-clear-caches' empties the table.")

(defvar tired--persistent-file-rules :none
  "Value of `tired-persistent-files' that the matcher holds.
The symbol `:none' differs from every list, so the first call builds
the matcher.")

(defvar tired--persistent-file-regexp nil
  "Combined alternation of `tired-persistent-files', or nil.")

(defun tired--persistent-file-matcher ()
  "Return the combined matcher of `tired-persistent-files', or nil.
Rebuild it when the option changed, so a `setq' reaches the next
walk.  One alternative serves a whole walk, so a name costs one
match."
  (unless (equal tired--persistent-file-rules tired-persistent-files)
    (setq tired--persistent-file-rules
          (copy-sequence tired-persistent-files))
    (setq tired--persistent-file-regexp
          (and tired-persistent-files
               (mapconcat (lambda (rule) (concat "\\(?:" rule "\\)"))
                          tired-persistent-files "\\|"))))
  tired--persistent-file-regexp)

(defun tired--persistent-file-size (path rules)
  "Return the session size of PATH in bytes, or nil.
RULES holds the matcher of `tired-persistent-files', or nil when the
option names no file.  A nil answer means that the walk reads the
attributes of PATH itself."
  (declare (side-effect-free t))
  (and rules
       (string-match-p rules path)
       (gethash path tired--persistent-file-cache)))

(defun tired--size-excluded-p (directory)
  "Return non-nil when DIRECTORY matches `tired-directory-size-exclude'.
The rules match the way `tired--directory-matches-p' matches them."
  (declare (side-effect-free t))
  (tired--directory-matches-p directory tired-directory-size-exclude))

(defun tired--entry-remote-p (entry)
  "Return non-nil when ENTRY sits on a network file system.
A row that `tired--read-entries' built carries the answer that its
directory read, so a redraw asks nothing.  A row that a caller built
by hand holds `unknown' and asks `file-remote-p' here."
  (declare (side-effect-free t))
  (let ((remote (tired-entry-remote entry)))
    (if (eq remote 'unknown)
        (and (file-remote-p (tired-entry-path entry)) t)
      remote)))

(defun tired--size-skip-p (directory &optional entry)
  "Return non-nil when DIRECTORY takes no recursive size walk.
A remote directory always skips, because a walk there costs one
network round trip per file.  `tired-directory-size-exclude' skips a
local directory that the user names, such as a mount point.
ENTRY, when given, holds the row of DIRECTORY and its network state,
so no second `file-remote-p' runs for a row that a read already
answered."
  (declare (side-effect-free t))
  (and (stringp directory)
       (or (if entry
               (tired--entry-remote-p entry)
             (and (file-remote-p directory) t))
           (tired--size-excluded-p directory))))

(defun tired--mode-octal (modes)
  "Return the permission bits of MODES as an integer, or nil.
MODES is the mode string that `file-attributes' returns.  The
result holds three octal digits, and four when a set-user-ID,
set-group-ID or sticky bit is set, so `rwsr-xr-x' answers 4755 and
`drwxrwxrwt' answers 1777.  A string too short for the nine
permission places answers nil."
  (declare (pure t) (side-effect-free t))
  (when (and (stringp modes) (<= 10 (length modes)))
    (let ((digits 0)
          (special 0))
      (dotimes (position 3)
        (let* ((base (1+ (* 3 position)))
               (exec (aref modes (+ base 2))))
          (setq digits (+ (* digits 8)
                          (if (eq (aref modes base) ?r) 4 0)
                          (if (eq (aref modes (1+ base)) ?w) 2 0)
                          (if (memq exec '(?x ?s ?t)) 1 0)))
          (when (memq exec (if (= position 2) '(?t ?T) '(?s ?S)))
            (setq special (+ special (ash 4 (- position)))))))
      (+ (* special 512) digits))))

(defun tired--sort-value (entry)
  "Return the value that `tired--sort-key' compares for ENTRY.
The name value holds the folded extension, so a group of one
extension stays together.  Without `tired-sort-by-extension' every
name shares one empty extension, so the name alone decides.  The
elements value comes from `tired--elements-show', so the order
follows the number that the column prints, and a row without a count
stays nil.  The mode value holds the permission bits as an integer,
so a `755' row lists before a `1000' row.  A size that the column
leaves empty falls back to the byte count of the row itself, so a
symbolic link and a directory without a total keep a defined place."
  (pcase tired--sort-key
    ('name (if tired-sort-by-extension
               (tired--sort-extension entry)
             ""))
    ('size (or (tired--shown-size entry) (tired-entry-size entry) 0))
    ('modified (tired-entry-mtime entry))
    ('elements (tired--elements-show entry))
    ('mode (tired--mode-octal (tired-entry-mode entry)))
    (_ (error "Unknown sort key: %S" tired--sort-key))))

(cl-defstruct (tired-sort-row (:constructor tired--sort-row-create))
  "One row while a listing level sorts.
ENTRY holds the table entry, DISPLAY the collapse clone that the
listing shows instead of it, VALUE the value of `tired--sort-key'
and NAME the name that breaks a tie."
  entry
  display
  value
  name)

(defun tired--sort-row (directory entry)
  "Return the `tired-sort-row' that DIRECTORY gives ENTRY.
The name key reads ENTRY, so a collapsed chain keeps the group and
the order of its directory.  Every other key reads the row that the
listing shows, so the order follows the size, the time and the mode
that the row prints."
  (let* ((clone (tired--collapsed-display-entry directory entry))
         (subject (if (eq tired--sort-key 'name) entry (or clone entry))))
    (tired--sort-row-create
     :entry entry
     :display clone
     :value (tired--sort-value subject)
     :name (tired-entry-name subject))))

(defun tired--sort-value-lessp (a b)
  "Return non-nil when sort value A lists before sort value B.
Numbers compare with `<' and strings with `string<', so the rank of a
level follows the value that its rows print.  A number lists before
a string, so a level that yields both kinds still keeps a total
order and no sort signals."
  (declare (pure t) (side-effect-free t))
  (cond
   ((and (numberp a) (numberp b)) (< a b))
   ((and (stringp a) (stringp b)) (string< a b))
   ((numberp a) t)
   (t nil)))

(defun tired--sort-sorted-values (values)
  "Return the distinct sort VALUES of one level in ascending order.
`sort' compares with `value<', which orders numbers and strings
inside C, so a level of several thousand distinct sizes or times
costs one C comparison per comparison.  A level that mixes a number
with a string is the one case that `value<' refuses, and
`tired--sort-value-lessp' keeps a total order there."
  (let ((numbers t)
        (strings t))
    (dolist (value values)
      (unless (numberp value) (setq numbers nil))
      (unless (stringp value) (setq strings nil)))
    (if (or numbers strings)
        (sort values)
      (sort values #'tired--sort-value-lessp))))

(defun tired--sort-ranks (rows)
  "Return (WIDTH . RANKS) for the sort values of ROWS.
RANKS maps each value that a row of ROWS carries to its position in
the ascending order of those values, and WIDTH holds the number of
digits that the greatest position needs.  A nil value takes no rank,
because such a row lists last.  `tired--sort-flip' counts the ranks
down from the greatest value, so one ascending string sort lists
the greatest value first and keeps the name tie-break ascending.
The rank pass sorts the distinct values once, and it costs the same
n log n comparisons that the row sort costs, so
`tired--sort-sorted-values' keeps it inside C: a level whose
modification times are all distinct would otherwise pay a Lisp
predicate per comparison twice over."
  (declare (side-effect-free t))
  (let* ((values (delete-dups (delq nil (mapcar #'tired-sort-row-value rows))))
         (sorted (tired--sort-sorted-values values))
         (top (1- (length sorted)))
         (ranks (make-hash-table :test #'equal))
         (index 0))
    (dolist (value sorted)
      (puthash value (if tired--sort-flip (- top index) index) ranks)
      (setq index (1+ index)))
    (cons (length (number-to-string top)) ranks)))

(defun tired--sort-key (row format absent ranks)
  "Return the key string that orders ROW among its own level.
FORMAT prints a rank into the field that FORMAT widens, ABSENT fills
that field for a row without a value, and RANKS holds the rank of
every sort value.  With `tired-group-directories' set, a directory
leads with 0 and a file follows with 1.  A row without a value takes
a 1 in the field that follows, so it lists after every row that has
one, in both directions.  The name closes the key, so a tie keeps
the name order."
  (declare (side-effect-free t))
  (let ((value (tired-sort-row-value row)))
    (concat (if tired-group-directories
                (if (tired-entry-dirp (tired-sort-row-entry row)) "0" "1")
              "")
            (if value
                (concat "0" (format format (gethash value ranks 0)))
              (concat "1" absent))
            (tired-sort-row-name row))))

(defun tired--sort-rows (rows)
  "Return ROWS in the order that `tired--sort-key' and the options set.
Every row carries one key string, so the sort compares with
`string<'.  A listing of 90 000 names makes 1.3 million comparisons,
and a Lisp predicate per comparison costs more than a whole print of
the listing.
With `tired-group-directories' set, a directory comes first.
Within a group, rows follow `tired--sort-key' and `tired--sort-flip',
with the name as the tie-breaker.  A row whose value is nil has no
value yet, such as an element count that waits in the idle queue, so
it lists after every row that has one, in both directions."
  (declare (side-effect-free t))
  (if (cdr rows)
      (let* ((ranks (tired--sort-ranks rows))
             (format (format "%%0%dd" (car ranks)))
             (absent (make-string (car ranks) ?0))
             (table (cdr ranks)))
        (mapcar #'cdr
                (sort (mapcar (lambda (row)
                                (cons (tired--sort-key row format absent table)
                                      row))
                              rows)
                      (lambda (a b) (string< (car a) (car b))))))
    rows))

(defun tired--table (directory)
  "Return the entry table for DIRECTORY, or nil."
  (declare (side-effect-free t))
  (let ((directory (tired--path-key directory)))
    (and (hash-table-p tired--tables)
         (gethash directory tired--tables))))

;;; Branch-keyed open state

(defun tired--open-table (kind)
  "Return the open-state table for KIND."
  (declare (side-effect-free t))
  (pcase kind
    ('inserted tired--inserted)
    ('expanded tired--expanded)
    ('folded tired--folded)
    (_ (error "Unknown open-state kind: %s" kind))))

(defun tired--open-identity (kind object)
  "Return the identity that KIND gives OBJECT."
  (declare (side-effect-free t))
  (pcase kind
    ('folded (tired--section-key object))
    ((or 'inserted 'expanded) (tired--path-key object))
    (_ (error "Unknown open-state kind: %s" kind))))

(defun tired--open-key (kind branch object)
  "Return the key of KIND for BRANCH and OBJECT.
BRANCH is nil for the tree that the listing roots, or the value of
`tired--extra-branch' for the children of one extra row.  The key
holds the branch beside the identity, because one object can print
below two extra rows: the expansion of a directory, the sections of
a file and the fold of a section belong to the printed row, while
the entry table and the parsed sections belong to the path."
  (declare (side-effect-free t))
  (cons branch (tired--open-identity kind object)))

(defun tired--open-p (kind branch object)
  "Return non-nil when KIND and BRANCH hold OBJECT open.
KIND names the open-state table, and BRANCH names the printed copy."
  (declare (side-effect-free t))
  (let ((table (tired--open-table kind)))
    (and (hash-table-p table)
         (gethash (tired--open-key kind branch object) table))))

(defun tired--set-open (kind object value &optional branch)
  "Record the open state of KIND for OBJECT as VALUE.
VALUE nil closes the state, and optional BRANCH names the printed
copy that holds it."
  (let ((table (tired--open-table kind)))
    (when (hash-table-p table)
      (let ((key (tired--open-key kind branch object)))
        (if value
            (puthash key t table)
          (remhash key table))))))

(defun tired--open-anywhere-p (kind object)
  "Return non-nil when KIND holds OBJECT open below any branch.
KIND names the open-state table."
  (declare (side-effect-free t))
  (let ((table (tired--open-table kind))
        (want (tired--open-identity kind object)))
    (and (hash-table-p table)
         (or (gethash (cons nil want) table)
             (catch 'tired--open
               (maphash (lambda (key _ignore)
                          (when (equal (cdr key) want)
                            (throw 'tired--open t)))
                        table)
               nil)))))

(defun tired--open-key-path (kind key)
  "Return the path that KIND's KEY names.
KIND names the open-state table."
  (declare (side-effect-free t))
  (pcase kind
    ('folded (tired--path-key (car (cdr key))))
    ((or 'inserted 'expanded) (tired--path-key (cdr key)))
    (_ (error "Unknown open-state kind: %s" kind))))

(defun tired--open-paths (kind)
  "Return the paths open in KIND, once per path."
  (declare (side-effect-free t))
  (let ((table (tired--open-table kind))
        (seen (make-hash-table :test #'equal))
        (paths nil))
    (when (hash-table-p table)
      (maphash (lambda (key _ignore)
                 (let ((path (tired--open-key-path kind key)))
                   (unless (gethash path seen)
                     (puthash path t seen)
                     (push path paths))))
               table))
    (nreverse paths)))

(defun tired--forget-open-key (kind key)
  "Drop the open-state KIND entry KEY and return the path it named.
KIND names the open-state table."
  (let ((path (tired--open-key-path kind key))
        (table (tired--open-table kind)))
    (when (hash-table-p table)
      (remhash key table))
    path))

(defun tired--forget-open (kind path branch)
  "Drop open state of KIND at or below PATH.
BRANCH selects one printed copy, or `:all' every copy.  Return the
paths whose keys left the table, once per path."
  (let* ((table (tired--open-table kind))
         (base (tired--path-key path))
         (prefix (file-name-as-directory base))
         (all (eq branch :all))
         doomed)
    (when (hash-table-p table)
      (maphash (lambda (key _ignore)
                 (let ((other (tired--open-key-path kind key)))
                   (when (and (or all (equal (car key) branch))
                              (or (equal other base)
                                  (string-prefix-p prefix other)))
                     (push key doomed))))
               table)
      (dolist (key doomed)
        (remhash key table)))
    (delete-dups
     (mapcar (lambda (key) (tired--open-key-path kind key))
             doomed))))

(defun tired--reset-open-state ()
  "Create empty branch-keyed open-state tables in the current buffer."
  (setq-local tired--inserted (make-hash-table :test #'equal))
  (setq-local tired--expanded (make-hash-table :test #'equal))
  (setq-local tired--folded (make-hash-table :test #'equal)))

(defun tired--extra-branch (entry)
  "Return the branch key of the children that extra row ENTRY holds.
An extra row stands outside the tree, and two of them can name one
directory, as two flake package attributes share a store path, so
each of them starts a branch of its own.  A row whose name and path
repeat names one branch."
  (declare (side-effect-free t))
  (cons (tired-entry-name entry)
        (tired--path-key (tired-entry-path entry))))

(defun tired--inserted-directories ()
  "Return the directories whose children the listing shows.
One directory answers once, however many printed copies expand it,
because the size walks and the watches count a path."
  (declare (side-effect-free t))
  (tired--open-paths 'inserted))

(defun tired--row-branch (&optional position)
  "Return the branch that prints the row at POSITION.
POSITION defaults to point.  nil names the tree that the listing
roots, so a row that stands outside every extra branch answers nil.
`tired--redraw-buffer' fills `tired--row-branches' from the walk, and
no printed text stands above the first row."
  (declare (side-effect-free t))
  (let ((line (1- (line-number-at-pos (or position (point))))))
    (and (vectorp tired--row-branches)
         (>= line 0)
         (< line (length tired--row-branches))
         (aref tired--row-branches line))))

(defun tired--row-branches-by-path ()
  "Return a hash table mapping a row key to the branches that print it.
The branches of one key stay in print order, so the first of them is
the copy that prints highest.  A listing that prints no file twice
still answers one branch per row, and the table costs one line per
row."
  (let ((table (make-hash-table :test #'equal))
        (branches tired--row-branches)
        (line 0))
    (when (vectorp branches)
      (save-excursion
        (goto-char (point-min))
        (while (and (not (eobp)) (< line (length branches)))
          (when-let* ((row (tired--row-at-point))
                      (key (tired--row-key row)))
            (let ((branch (aref branches line)))
              (unless (member branch (gethash key table))
                (puthash key (nconc (gethash key table) (list branch))
                         table))))
          (setq line (1+ line))
          (forward-line 1))))
    table))

(defun tired--branch-for-entry (entry table point-branch)
  "Return the branch that a command acts on for ENTRY.
TABLE comes from `tired--row-branches-by-path'.  Prefer the copy that
POINT-BRANCH names, because a command on a selection acts on the rows
of the copy that point stands in, then the tree that the listing
roots, then the copy that prints highest.  An entry that no row
prints answers the tree, so the state never lands in a branch that
no row shows."
  (declare (side-effect-free t))
  (let ((branches (gethash (tired--row-key entry) table)))
    (cond ((member point-branch branches) point-branch)
          ((member nil branches) nil)
          (t (car branches)))))

(defun tired--inserted-p (directory &optional branch)
  "Return non-nil when the listing shows the children of DIRECTORY.
BRANCH picks one printed copy: nil asks for the tree that the
listing roots, and `tired--extra-branch' names the children of one
extra row."
  (declare (side-effect-free t))
  (tired--open-p 'inserted branch directory))

(defun tired--set-inserted (directory value &optional branch)
  "Record the inserted state of DIRECTORY as VALUE below BRANCH."
  (tired--set-open 'inserted directory value branch))

(defun tired--inserted-anywhere-p (directory)
  "Return non-nil when any printed copy shows the children of DIRECTORY."
  (declare (side-effect-free t))
  (tired--open-anywhere-p 'inserted directory))

(defun tired--directory-entry-p (entry)
  "Return non-nil when ENTRY can hold children.
A symbolic link counts when it resolves to a directory.  The row
keeps its symlink name and face either way."
  (declare (side-effect-free t))
  (and (tired-entry-p entry)
       (or (tired-entry-dirp entry)
           (and (eq (tired-entry-type entry) 'symlink)
                (file-directory-p (tired-entry-path entry))))))

(defun tired--sorted-directory-rows (directory visible-only)
  "Return the `tired-sort-row' list of DIRECTORY in display order.
When VISIBLE-ONLY is non-nil, drop entries hidden by the filter and
the dotfile setting."
  (let ((table (tired--table directory))
        rows)
    (when table
      (maphash (lambda (_name entry)
                 (when (or (not visible-only)
                           (tired--entry-visible-p entry))
                   (push (tired--sort-row directory entry) rows)))
               table))
    (tired--sort-rows (nreverse rows))))

(defun tired--directory-read (directory)
  "Return (NAMES . READABLE) for DIRECTORY.
NAMES holds the entry names without `.` and `..`, or nil.  READABLE
is non-nil when the read succeeded, so an empty directory is
distinct from an unreadable one."
  (declare (side-effect-free t))
  (condition-case nil
      (cons (seq-remove (lambda (name) (member name '("." "..")))
                        (directory-files directory nil nil t))
            t)
    (error nil)))

(defun tired--directory-names (directory)
  "Return the entry names of DIRECTORY, or nil when unreadable."
  (declare (side-effect-free t))
  (car (tired--directory-read directory)))

(cl-defstruct (tired--chain (:constructor tired--chain-create))
  "One cached single-child chain walk.
LEAF holds the entry that the chain ends at, or nil when the chain
does not collapse.  VISITED holds the directories that the walk
read, start first.  STAMPS holds one `(MTIME . SIZE)' stamp per
visited directory, in the same order.  LEAF-STAMP holds the
`(MTIME SIZE MODE)' stamp of the leaf entry.  GENERATION holds the
`tired--collapse-generation' that produced the result."
  leaf
  visited
  stamps
  leaf-stamp
  generation)

(defun tired--directory-stamp (directory)
  "Return the `(MTIME . SIZE)' stamp of DIRECTORY, or nil.
A new child changes the modification time of a directory and the
size of its name list, so the pair detects a chain that broke."
  (declare (side-effect-free t))
  (let ((attributes (file-attributes directory)))
    (when attributes
      (cons (float-time (file-attribute-modification-time attributes))
            (file-attribute-size attributes)))))

(defun tired--path-stamp (path)
  "Return the `(MTIME SIZE MODE)' stamp of PATH, or nil when PATH is gone."
  (declare (side-effect-free t))
  (let ((attributes (file-attributes path)))
    (when attributes
      (list (float-time (file-attribute-modification-time attributes))
            (file-attribute-size attributes)
            (file-attribute-modes attributes)))))

(cl-defstruct (tired--read-set (:constructor tired--read-set-create))
  "One derivation of the paths that the current listing reads.
ROOT holds the shown directory key, or nil.  INSERTED, EXPANDED and
CHAINS hold the directory keys of inserted directories, the file
keys of expanded files and the directory keys that collapsed chains
read.  Every key is a `tired--path-key' value, so one file has one
identity across all four consumers."
  root
  inserted
  expanded
  chains)

(defun tired--listing-read-set ()
  "Return the read set of the current listing.
The set names the shown directory, every inserted directory, every
expanded file and every level of every collapsed chain.  Stamps,
watches and affected-buffer checks read this one answer, so a new
read path reaches every consumer together."
  (declare (side-effect-free t))
  (tired--read-set-create
   :root (and tired--directory (tired--path-key tired--directory))
   :inserted (tired--inserted-directories)
   :expanded (tired--expanded-files)
   :chains (tired--chain-paths)))

(defun tired--read-set-paths (read-set)
  "Return every path key in READ-SET, once, sorted by name."
  (declare (pure t) (side-effect-free t))
  (let ((seen (make-hash-table :test #'equal))
        (paths nil))
    (cl-flet ((add (path)
                (when (and path (not (gethash path seen)))
                  (puthash path t seen)
                  (push path paths))))
      (add (tired--read-set-root read-set))
      (dolist (path (tired--read-set-inserted read-set))
        (add path))
      (dolist (path (tired--read-set-expanded read-set))
        (add path))
      (dolist (path (tired--read-set-chains read-set))
        (add path)))
    (sort paths #'string<)))

(defun tired--read-set-directories (read-set)
  "Return the directories whose entry tables READ-SET reads.
The shown directory comes first, then the inserted directories."
  (declare (pure t) (side-effect-free t))
  (let ((seen (make-hash-table :test #'equal))
        (directories nil))
    (cl-flet ((add (directory)
                (when (and directory (not (gethash directory seen)))
                  (puthash directory t seen)
                  (push directory directories))))
      (add (tired--read-set-root read-set))
      (dolist (directory (tired--read-set-inserted read-set))
        (add directory)))
    (nreverse directories)))

(defun tired--listing-stamp (path)
  "Return the stamp of PATH that a refresh compares.
A symbolic link carries both its own stamp and the stamp of its
target, so an expanded file behind a link refreshes when the target
changes."
  (declare (side-effect-free t))
  (let ((attributes (file-attributes path)))
    (cond
     ((null attributes) nil)
     ((not (stringp (file-attribute-type attributes)))
      (cons (float-time (file-attribute-modification-time attributes))
            (file-attribute-size attributes)))
     (t
      (let ((target (ignore-errors
                      (file-attributes (file-truename path)))))
        (list (cons (float-time
                     (file-attribute-modification-time attributes))
                    (file-attribute-size attributes))
              (and target
                   (cons (float-time
                          (file-attribute-modification-time target))
                         (file-attribute-size target)))))))))

(defun tired--shown-stamps ()
  "Return the stamp of every path that the listing reads.
The value is an alist of `(PATH . STAMP)', sorted by path, and it
covers the shown directory, every inserted directory, every level of
every collapsed chain and every expanded file."
  (declare (side-effect-free t))
  (mapcar (lambda (path)
            (cons path (tired--listing-stamp path)))
          (tired--read-set-paths (tired--listing-read-set))))

(defun tired--listing-changed-p ()
  "Return non-nil when a path that the listing reads did change.
A buffer that never read the disk counts as changed."
  (declare (side-effect-free t))
  (not (equal (tired--shown-stamps) tired--listing-stamps)))

(defconst tired--chain-limit 64
  "Levels that one single-entry chain walk follows.
A chain follows a real directory alone, so a symbolic link ends it
and no cycle closes through one.  A tree that a bind mount
duplicates can still loop, and no `file-truename' call sees that
loop, so this count bounds the work and a chain that deep collapses
no further.  See `docs/adr/0042'.")

(defun tired--single-entry-leaf (directory)
  "Return the `tired--chain' of the single-entry walk from DIRECTORY.
The leaf stays nil when DIRECTORY holds zero or several entries,
because such a chain does not collapse.  Every later level shortens
the chain: the walk stops at the first branch, at a hidden link, at
an unreadable directory, at a level of `tired--chain-limit' and at
a symbolic link, because a chain follows a real directory alone.
One attributes read per level records the stamp that a later
refresh checks."
  (declare (side-effect-free t))
  (let ((current (tired--path-key directory))
        (remote (if (file-remote-p directory) t 'local))
        (levels 0)
        (visited nil)
        (stamps nil)
        (leaf nil)
        (searching t))
    (while searching
      (push current visited)
      (push (tired--directory-stamp current) stamps)
      (let ((names (tired--directory-names current)))
        (if (or (/= 1 (length names))
                (tired--chain-name-hidden-p (car names))
                (>= (setq levels (1+ levels)) tired--chain-limit))
            (setq searching nil)
          (let ((entry (tired--make-entry current (car names) nil remote)))
            (setq leaf entry)
            (if (tired-entry-dirp entry)
                (setq current (tired-entry-path entry))
              (setq searching nil))))))
    (tired--chain-create :leaf leaf
                         :visited (nreverse visited)
                         :stamps (nreverse stamps)
                         :leaf-stamp (and leaf
                                          (list (tired-entry-mtime leaf)
                                                (tired-entry-size leaf)
                                                (tired-entry-mode leaf)))
                         :generation tired--collapse-generation)))

(defun tired--chain-current-p (chain)
  "Return non-nil when CHAIN still describes the disk.
A result of the current generation counts, because a redraw inside
one refresh reads no directory.  An older result needs every walked
directory to keep its stamp."
  (declare (side-effect-free t))
  (or (= (tired--chain-generation chain) tired--collapse-generation)
      (let ((leaf (tired--chain-leaf chain)))
        (and (or (null leaf)
                 (equal (tired--chain-leaf-stamp chain)
                        (tired--path-stamp (tired-entry-path leaf))))
             (let ((directories (tired--chain-visited chain))
                   (stamps (tired--chain-stamps chain))
                   (live t))
               (while (and live directories)
                 (unless (equal (tired--directory-stamp (car directories))
                                (car stamps))
                   (setq live nil))
                 (setq directories (cdr directories)
                       stamps (cdr stamps)))
               live)))))

(defun tired--collapse-result (directory)
  "Return the cached `tired--chain' result for DIRECTORY.
Recompute a result that a changed directory invalidated, and keep the
one that still matches, so a refresh costs one attributes read per
walked level instead of a directory read."
  (let* ((key (tired--path-key directory))
         (cached (and (hash-table-p tired--collapse-cache)
                      (gethash key tired--collapse-cache))))
    (if (and cached (tired--chain-current-p cached))
        cached
      (let ((result (tired--single-entry-leaf key)))
        (when (hash-table-p tired--collapse-cache)
          (puthash key result tired--collapse-cache))
        result))))

(defun tired--collapsed-file (directory)
  "Return the cached chain leaf for DIRECTORY, or nil."
  (tired--chain-leaf (tired--collapse-result directory)))

(defun tired--collapsed-display-entry (directory entry)
  "Return the display clone that DIRECTORY lists for ENTRY, or nil.
ENTRY collapses into one row and DIRECTORY provides the relative
name.  The result is nil when ENTRY is not a directory or does not
collapse.  The leaf of the chain can be a file or a directory.  A remote
directory never collapses, because the chain walk reads one
directory per level, and every read costs a network round trip."
  (when (and tired-collapse-single-child
             (tired-entry-dirp entry)
             (not (tired--entry-remote-p entry)))
    (let ((file (tired--collapsed-file (tired-entry-path entry))))
      (when file
        (let ((clone (copy-tired-entry file)))
          (setf (tired-entry-name clone)
                (file-relative-name (tired-entry-path file) directory)
                (tired-entry-collapsed clone) t)
          clone)))))

;;; File sections

(defun tired-file-handler (path)
  "Return the section handler that `tired-file-handlers' selects for PATH.
Return nil when no rule matches PATH."
  (declare (side-effect-free t))
  (let ((name (expand-file-name path)))
    (cdr (seq-find (lambda (rule) (string-match-p (car rule) name))
                   tired-file-handlers))))

(defun tired--call-handler (handler path)
  "Return the raw section plists that HANDLER extracts from PATH.
Run HANDLER in a temporary buffer that holds the file contents, so a
handler parses what the disk holds and never a visiting buffer.
HANDLER selects its own major mode.  A handler of
`tired-section-path-handlers' gets the empty buffer, because it reads
the bytes that it wants from PATH itself.  Return nil when the file
is unreadable or when HANDLER signals an error.  Read the file with
VISIT set, so the buffer keeps the file name and no modified flag,
and the discarded buffer never prompts on kill."
  (condition-case err
      (with-temp-buffer
        (unless (memq handler tired-section-path-handlers)
          (insert-file-contents path t))
        (funcall handler path))
    (error
     (display-warning 'tired
                      (format "Section handler %s failed on %s: %s"
                              handler (abbreviate-file-name path)
                              (error-message-string err))
                      :warning)
     nil)))

(defun tired--section-plist (item path)
  "Return ITEM as a `tired-section' struct for PATH.
ITEM is a plist with `:label' and `:line', plus the optional keys
`:column', `:level', `:parent', `:kind', `:action' and `:count'."
  (declare (pure t) (side-effect-free t))
  (tired--section-create
   :label (or (plist-get item :label) "")
   :path path
   :line (or (plist-get item :line) 1)
   :column (plist-get item :column)
   :level (or (plist-get item :level) 0)
   :parent (plist-get item :parent)
   :kind (or (plist-get item :kind) 'section)
   :action (plist-get item :action)
   :count (plist-get item :count)))

(defun tired--section-cache-key (handler time size)
  "Return the key that `tired--sections' stores with the sections.
HANDLER is the function that parses the file, TIME its modification
time and SIZE its length.  The key holds the options that
the built-in handler reads, because a new value must reach a file
that did not change.  A handler of another package names no option
here, so it reaches the same effect through `tired-clear-caches'.
The size joins the time because a tool that rewrites a file and
restores its time would otherwise serve the parse of the bytes
before."
  (declare (side-effect-free t))
  (list time size handler
        (and (eq handler 'tired-file-sections-python)
             tired-python-section-depth)))

(defun tired--section-cache-p (cached key)
  "Return non-nil when CACHED holds the sections that KEY describes.
The handler compares by identity alone, because `equal' compares two
closures by their code and environment, and a closure that a new rule
installs can read exactly like the closure before it."
  (declare (pure t) (side-effect-free t))
  (and (equal (car cached) (car key))
       (equal (nth 1 cached) (nth 1 key))
       (eq (nth 2 cached) (nth 2 key))
       (equal (nth 3 cached) (nth 3 key))))

(defun tired--section-attributes (path)
  "Return the attributes of PATH, following a symbolic link to its target.
Return nil when PATH is gone or its link target cannot be read."
  (declare (side-effect-free t))
  (let ((attributes (file-attributes path)))
    (when (and attributes (stringp (file-attribute-type attributes)))
      (setq attributes (ignore-errors
                         (file-attributes (file-truename path)))))
    attributes))

(defun tired-file-sections (path &optional force)
  "Return the sections of PATH as a list of `tired-section' structs.
Parse the file when FORCE is non-nil or when its modification time,
its size, its handler or an option that handler reads changed.
A symbolic link takes the attributes of its target, because the
handler reads the target.  Return nil when no handler matches, when
the file is gone, when the file exceeds
`tired-section-file-size-limit' or when the handler found nothing."
  (let* ((handler (tired-file-handler path))
         (attributes (and handler (tired--section-attributes path)))
         (time (and attributes
                    (file-attribute-modification-time attributes)))
         (size (and attributes (file-attribute-size attributes)))
         (too-big (and size tired-section-file-size-limit
                       (> size tired-section-file-size-limit)))
         (key (and time (tired--section-cache-key handler time size)))
         (cached (and key
                      (hash-table-p tired--sections)
                      (gethash path tired--sections)))
         (sections
          (cond
           ((or (null attributes) too-big) nil)
           ((and (not force) cached
                 (tired--section-cache-p (car cached) key))
            (cdr cached))
           (t (mapcar (lambda (item) (tired--section-plist item path))
                      (tired--call-handler handler path))))))
    (when (and attributes
               (not too-big)
               (hash-table-p tired--sections))
      (puthash path (cons key sections) tired--sections))
    sections))

(defun tired--expanded-p (path &optional branch)
  "Return non-nil when the sections of PATH appear below BRANCH.
BRANCH nil names the tree that the listing roots, and
`tired--extra-branch' names the children of one extra row."
  (declare (side-effect-free t))
  (tired--open-p 'expanded branch path))

(defun tired--set-expanded (path value &optional branch)
  "Record the expansion state of PATH as VALUE below BRANCH."
  (tired--set-open 'expanded path value branch))

(defun tired--expanded-anywhere-p (path)
  "Return non-nil when any printed copy shows the sections of PATH."
  (declare (side-effect-free t))
  (tired--open-anywhere-p 'expanded path))

(defun tired--expanded-files ()
  "Return the files whose sections the listing shows, once per path.
The watches and the shown stamps read a path, so two copies of one
file cost one answer."
  (declare (side-effect-free t))
  (tired--open-paths 'expanded))

(defun tired--section-key (section)
  "Return the identity of SECTION inside the listing.
The key holds the file name and the line, so two sections on the
same line fold together and no other row collides with them."
  (declare (pure t) (side-effect-free t))
  (cons (tired-section-path section) (tired-section-line section)))

(defun tired--section-folded-p (section &optional branch)
  "Return non-nil when SECTION hides its child sections below BRANCH.
BRANCH nil names the tree that the listing roots, so two copies of
one file fold apart."
  (declare (side-effect-free t))
  (tired--open-p 'folded branch section))

(defun tired--set-folded (section value &optional branch)
  "Record the fold state of SECTION as VALUE below BRANCH."
  (tired--set-open 'folded section value branch))

(defun tired--section-visible-p (section)
  "Return non-nil when SECTION passes the name filter."
  (declare (side-effect-free t))
  (or (null tired--filter)
      (string-match-p (regexp-quote tired--filter)
                      (tired-section-label section))))

(defun tired--section-face (section)
  "Return the face for SECTION from its kind."
  (declare (pure t) (side-effect-free t))
  (pcase (tired-section-kind section)
    ((or 'heading 'title 'table) 'tired-section-heading-face)
    (_ 'tired-section-face)))

(defun tired--section-cell (section)
  "Return the name column string for SECTION, without indentation.
A handler may return a label that already carries the faces of its
major mode.  Such a part keeps its face, and every part without one
takes the face of the section kind."
  (declare (pure t) (side-effect-free t))
  (tired--paint-missing-face (tired-section-label section)
                            (tired--section-face section)))

(defun tired--section-rows (entry depth &optional branch)
  "Return one cons of a section and its depth for every section of ENTRY.
DEPTH is the depth of the file row, so every section indents below
it.  BRANCH names the printed copy, so two copies of one file fold
apart.  A section that names its parent line indents one level under
that parent row, and a folded section hides every later row that
names it as a parent, whatever row sits between them.  A section
without a parent line falls back to the level of the first section as
the base, and a deeper section adds one indent per extra level."
  (let* ((sections (tired-file-sections (tired-entry-path entry)))
         (base (and sections (tired-section-level (car sections))))
         (by-line (make-hash-table :test #'eql))
         (depths (make-hash-table :test #'eq))
         (folded-chain (make-hash-table :test #'eq))
         (levels nil)
         rows)
    (dolist (section sections)
      (unless (hash-table-contains-p (tired-section-line section) by-line)
        (puthash (tired-section-line section) section by-line)))
    (dolist (section sections)
      (let* ((level (tired-section-level section))
             (candidate (and (tired-section-parent section)
                             (gethash (tired-section-parent section)
                                      by-line)))
             ;; A parent that the walk meets later names no row above this
             ;; one, so treat it as no parent and let the level fallback
             ;; handle the depth, the fold and the level stack together.
             (parent-depth (and candidate (gethash candidate depths)))
             (parent (and parent-depth candidate))
             (folded (tired--section-folded-p section branch)))
        (while (and levels (>= (caar levels) level))
          (pop levels))
        (let* ((row-depth (if parent-depth
                              (1+ parent-depth)
                            (+ depth 1 (max 0 (- level (or base 0))))))
               ;; A row that names a parent takes the fold of that parent
               ;; alone.  The level stack speaks for the rows that name
               ;; no parent, and its nearest shallower row can sit
               ;; between a parent and its child.
               (hidden (if parent
                           (gethash parent folded-chain)
                         (seq-some #'cdr levels))))
          (puthash section row-depth depths)
          (puthash section (or hidden folded) folded-chain)
          (unless hidden
            (push (cons section row-depth) rows))
          (unless parent
            (push (cons level folded) levels)))))
    (nreverse rows)))

(defun tired--row-path (row)
  "Return the absolute file name that ROW describes.
A section returns the file that holds it, so the path commands reach
the file from a section row.  A nil row is the blank line that an
extra row function prints, and it names no path."
  (declare (pure t) (side-effect-free t))
  (cond
   ((null row) nil)
   ((tired-section-p row) (tired-section-path row))
   (t (tired-entry-path row))))

(defun tired--row-key (row)
  "Return the identity of ROW inside the listing.
An entry keys on its path.  A section keys on its path and its line,
so two sections of one file stay distinct."
  (declare (side-effect-free t))
  (when row
    (cond
     ((tired-section-p row) (tired--section-key row))
     ((tired-entry-p row)
      (tired--path-key (tired-entry-path row))))))

(defun tired--row-name-cell (row)
  "Return the name cell for ROW, without indentation.
A nil row prints one blank line, so its cell stays empty."
  (cond
   ((null row) "")
   ((tired-section-p row) (tired--section-cell row))
   (t (tired--name-cell row))))

;;; Rows and name faces

(defvar tired-extra-row-functions nil
  "Functions that append rows below the listing of a directory.
`tired--display-rows' calls each function with the absolute name of
the listed root directory, after it walks the entry tree, and prints
the (ROW . DEPTH) conses that it returns in the order of this list.
ROW is a `tired-entry', a `tired-section' or nil, where nil prints
one blank line that holds no row.  A function that reads a cache
costs no file system call.  The rows stand outside the tree, so the
sort, the filter, the narrow snapshot and the whole-tree fill leave
them alone, and a function that hides its rows reads those options
itself.")

(defun tired--display-rows (&optional visible-only limit)
  "Return (ROW . DEPTH) conses for the whole listing.
ROW is a `tired-entry' or a `tired-section'.  Children of inserted
directories follow the row of their parent and indent by DEPTH.  The
sections of an expanded file follow the row of that file.  With
VISIBLE-ONLY, skip hidden, filtered and narrowed-out entries.  A
directory seen twice through symlinks appears once.  A directory
that leads to a single entry chain collapses into one row for the
last entry of the chain, and the row takes the sort place that its
printed size, time and mode earn.
Such a row still shows the sections of its file, and still shows the
children of its directory, when the user expands it.
LIMIT is a row count that a caller can hold, or nil.  A walk that
passes LIMIT throws `tired--row-overflow' with nil, so a caller
measures a listing that fills the window without building the rest
of it.  The caller discards the rows that unwound.
The last rows come from `tired-extra-row-functions', and the
children of an extra row that a command inserted follow that row,
so it expands like any other directory row.  An extra row walks a
branch of its own, and the branch is part of every insert key, so
the rows below one extra row expand apart from the rows below its
twin."
  (let* ((rows nil)
         (count 0)
         (root tired--directory)
         ;; A listing that the user opened through a symbolic link has a
         ;; root whose true name differs, and the resolved key of a
         ;; directory below a link holds that true name.  Swap the root
         ;; prefix, so both spellings of one directory meet.
         (root-key (file-truename root)))
    (setq tired--branch-table (make-hash-table :test #'eq))
    (cl-labels
        ((emit (row &optional branch)
           (when branch (puthash row branch tired--branch-table))
           (push row rows)
           (when (and limit (> (setq count (1+ count)) limit))
             (throw 'tired--row-overflow nil)))
         (walk (directory depth seen &optional linked branch)
           ;; A directory that no symbolic link reached has one name in
           ;; the tree, so it needs no resolution: a `file-truename'
           ;; call costs one file round trip per level of the path.
           ;; SEEN holds the directories that this branch printed, and
           ;; an extra row starts a branch of its own, so one directory
           ;; can show below two extra rows.
           (let ((key (cond (linked (file-truename directory))
                            ((equal root-key root) directory)
                            (t (concat root-key
                                       (substring directory (length root)))))))
             (unless (hash-table-contains-p key seen)
               (puthash key t seen)
               (dolist (sort-row (tired--sorted-directory-rows directory nil))
                 (let* ((entry (tired-sort-row-entry sort-row))
                        (collapsed (tired-sort-row-display sort-row))
                        (display (or collapsed entry))
                        (hidden (tired--hidden-p display))
                        (sections (and (not hidden)
                                       (not (tired--directory-entry-p display))
                                       (tired--expanded-p
                                        (tired-entry-path display)
                                        branch)
                                       (tired--section-rows display depth
                                                            branch)))
                        (name-visible (and (not hidden)
                                           (tired--name-visible-p display)))
                        (shown (and (not hidden)
                                    (cond
                                     ((not visible-only) sections)
                                     ((not (tired--in-narrow-p display)) nil)
                                     (name-visible sections)
                                     (t (seq-filter
                                         (lambda (row)
                                           (tired--section-visible-p (car row)))
                                         sections))))))
                   (unless hidden
                     (when (or (not visible-only)
                               (and (tired--in-narrow-p display)
                                    (or name-visible shown)))
                       (emit (cons display depth) branch))
                     (dolist (row shown)
                       (emit row branch)))
                   (when (and (not hidden)
                              (tired--directory-entry-p display)
                              (tired--inserted-p
                               (tired-entry-path display)
                               branch))
                     (walk (tired-entry-path display) (1+ depth) seen
                           (or linked
                               (eq (tired-entry-type display) 'symlink))
                           branch))))))))
      (walk root 0 (make-hash-table :test #'equal))
      (dolist (function tired-extra-row-functions)
        (dolist (row (funcall function root))
          (let* ((entry (car row))
                 (branch (and (tired-entry-p entry)
                              (tired--extra-branch entry))))
            (emit row branch)
            ;; An extra row stands outside the tree, but a command still
            ;; inserts its children into `tired--inserted', so the walk
            ;; must print them below that row.  Its path may lie outside
            ;; the root, so the root-relative key rule cannot name it:
            ;; the walk resolves the path, as it does behind a symbolic
            ;; link.  The branch that the row starts holds its own
            ;; insert keys, so the children of one extra row expand
            ;; apart from the children of a twin that names one path.
            (when (and branch
                       (tired--directory-entry-p entry)
                       (tired--inserted-p (tired-entry-path entry) branch))
              (walk (tired-entry-path entry) (1+ (cdr row))
                    (make-hash-table :test #'equal) t branch))))))
    (nreverse rows)))

(defun tired--rows-between (start end)
  "Return the rows of the printed lines from START to END.
A line without a row, such as the empty line that the printer leaves
below the last row, adds nothing."
  (save-excursion
    (goto-char start)
    (let (rows)
      (while (and (< (point) end) (not (eobp)))
        (let ((row (tabulated-list-get-id)))
          (when row (push row rows)))
        (forward-line 1))
      (nreverse rows))))

(defun tired--visible-rows ()
  "Return the visible (ROW . DEPTH) conses of the current listing.
Inside a redraw the value comes from `tired--rows', so the tree
walks once, even when the listing holds no visible row.  Outside a
redraw the function walks the tree itself."
  (if tired--rows-ready
      tired--rows
    (tired--display-rows t)))

(defun tired--visible-entries ()
  "Return the entries that are currently shown, in display order.
Section rows are not entries, so they stay out of the result."
  (seq-filter #'tired-entry-p (mapcar #'car (tired--visible-rows))))

(defun tired--subtree-start-positions (rows)
  "Return the positions that start a subtree of the printed listing.
ROWS holds the (ROW . DEPTH) conses that the current print walked,
and the printed lines follow that order, so one pass pairs every
depth-zero row with the start of its line."
  (save-excursion
    (goto-char (point-min))
    (let (starts)
      (dolist (row rows)
        (when (zerop (cdr row))
          (push (point) starts))
        (forward-line 1))
      (vconcat (nreverse starts)))))

(defun tired--subtree-index (position)
  "Return the index of the subtree that holds POSITION, or nil.
`tired--subtree-starts' holds one start per subtree in print order,
so the answer is the last start at or below POSITION."
  (declare (side-effect-free t))
  (let ((starts tired--subtree-starts))
    (when (> (length starts) 0)
      (let ((low 0)
            (high (1- (length starts)))
            (found nil))
        (while (<= low high)
          (let ((middle (/ (+ low high) 2)))
            (if (<= (aref starts middle) position)
                (setq found middle
                      low (1+ middle))
              (setq high (1- middle)))))
        found))))

(defun tired-subtree-bounds ()
  "Return the bounds of the subtree that holds point, or nil.
A subtree covers one depth-zero row of the listing and every row
that it prints below itself, so a row deep in an inserted directory
answers the same bounds as its depth-zero entry.  Point below the
last row answers the subtree of that row.  A listing without a row
answers nil, and so does a listing in a name edit, because an edit
moves the line starts that this function reads."
  (declare (side-effect-free t))
  (when-let* ((index (tired--subtree-index (point))))
    (cons (aref tired--subtree-starts index)
          (if (< (1+ index) (length tired--subtree-starts))
              (aref tired--subtree-starts (1+ index))
            (point-max)))))

(defun tired--forward-subtree (backward)
  "Move point to the edge of a subtree, the way `forward-thing' asks.
A forward move reaches the start of the next depth-zero row, and a
BACKWARD move reaches the start of the subtree above, so
`forward-thing' steps one subtree at a time the way it steps one
line at a time for the `line' thing.  A subtree at the edge of the
listing leaves point alone."
  (when-let* ((index (tired--subtree-index (point))))
    (let ((next (if backward (1- index) (1+ index))))
      (cond
       ((and (>= next 0) (< next (length tired--subtree-starts)))
        (goto-char (aref tired--subtree-starts next)))
       (backward
        (goto-char (point-min)))))))

(defvar tired--ignored-source nil
  "Value of `completion-ignored-extensions' behind the cached regexp.")

(defvar tired--ignored-regexp-cache nil
  "Cached regexp that matches an ignored file name.")

(defun tired--ignored-regexp ()
  "Return the regexp that matches a name Dired shows as ignored.
The regexp covers `completion-ignored-extensions', an autosave name
and a lock file name.  The cache follows the variable."
  (unless (equal completion-ignored-extensions tired--ignored-source)
    (setq tired--ignored-source completion-ignored-extensions
          tired--ignored-regexp-cache
          (concat "\\(?:"
                  (if completion-ignored-extensions
                      (concat (regexp-opt completion-ignored-extensions) "\\|")
                    "")
                  "#\\|\\.#.+\\)\\'")))
  tired--ignored-regexp-cache)

(defun tired--ignored-name-p (name)
  "Return non-nil when NAME matches `completion-ignored-extensions'."
  (string-match-p (tired--ignored-regexp) name))

(defun tired--rule-subexp (rule)
  "Return the submatch index that RULE names, or nil.
Only an integer third element names a submatch.  Any other value
belongs to a face list."
  (declare (pure t) (side-effect-free t))
  (let ((third (and (proper-list-p rule) (nth 2 rule))))
    (and (integerp third) third)))

(defun tired--user-name-face (name)
  "Return the whole-name face for NAME from `tired-name-faces'.
The first rule that matches NAME wins.  A rule with an integer third
element paints a submatch only, so it stays out of this search."
  (declare (side-effect-free t))
  (seq-some (lambda (rule)
              (and (not (tired--rule-subexp rule))
                   (string-match-p (car rule) name)
                   (cdr rule)))
            tired-name-faces))

(defun tired--user-name-spans (name)
  "Return the (START END FACE) spans that `tired-name-faces' paints on NAME.
A rule with an integer third element contributes the text of that
submatch.  Rules run in list order, so a later span follows an
earlier one that covers the same text."
  (let (spans)
    (dolist (rule tired-name-faces)
      (let ((subexp (tired--rule-subexp rule)))
        (when (and subexp
                   (string-match (car rule) name))
          (let ((start (match-beginning subexp))
                (end (match-end subexp)))
            (when (and start end (< start end))
              (push (list start end (nth 1 rule)) spans))))))
    (nreverse spans)))

(defun tired--entry-name-spans (entry name)
  "Return the `tired-name-faces' spans that ENTRY gives to NAME.
A directory returns no span, because the directory face marks the
tree structure."
  (unless (tired-entry-dirp entry)
    (tired--user-name-spans name)))

(defun tired--paint-name-spans (name spans)
  "Paint NAME with SPANS and return the result.
Each span is (START END FACE).  A span combines its face with a face
the text already holds, so a span inherits an attribute of the base
face.  NAME itself stays unchanged."
  (declare (pure t) (side-effect-free t))
  (let ((string (copy-sequence name)))
    (dolist (span spans)
      (let* ((start (nth 0 span))
             (end (nth 1 span))
             (face (nth 2 span))
             (base (get-text-property start 'face string))
             (value (if base (list face base) face)))
        (put-text-property start end 'face value string)
        (put-text-property start end 'font-lock-face value string)))
    string))

(defun tired--directory-empty-p (directory &optional entry)
  "Return non-nil when the subtree of DIRECTORY holds no byte.
ENTRY, when given, holds the row of DIRECTORY and its network state.
Read the memo table alone, so a redraw never walks a subtree.  A
directory with no cached total counts as non-empty, so it keeps the
plain directory face until a walk lands.  A remote directory counts
as non-empty, because its walk costs one round trip per file.  A
directory that `tired-directory-size-exclude' names counts as
non-empty too, because no walk reads it."
  (declare (side-effect-free t))
  (and (stringp directory)
       (not (tired--size-skip-p directory entry))
       (let ((total (tired--directory-total directory)))
         (and total (zerop total)))))

(defsubst tired--directory-slash-face (face)
  "Return the face for the slash of a directory whose name takes FACE.
An empty directory dims as one run, so its slash keeps the ignored
face.  Every other name takes `tired-directory-suffix-face'."
  (declare (pure t) (side-effect-free t))
  (if (eq face 'tired-ignored-face)
      face
    'tired-directory-suffix-face))

(defun tired--name-face (entry &optional name)
  "Return the face for the name of ENTRY, or nil for a plain name.
NAME defaults to the name of ENTRY.  The value covers the whole name,
and a partial rule contributes no value here.  The fixed order runs
empty directory, directory, broken link, user rule, ignored suffix,
symbolic link, special file.  The order otherwise follows
`dired-font-lock-keywords'."
  (let ((name (or name (tired-entry-name entry))))
    (cond
     ((and (tired-entry-dirp entry)
           (tired--directory-empty-p (tired-entry-path entry) entry))
      'tired-ignored-face)
     ((tired-entry-dirp entry) 'tired-directory-face)
     ((and (eq (tired-entry-type entry) 'symlink)
           (tired-entry-broken entry))
      'tired-broken-symlink-face)
     ((tired--user-name-face name))
     ((tired--ignored-name-p name) 'tired-ignored-face)
     ((eq (tired-entry-type entry) 'symlink) 'tired-symlink-face)
     ((eq (tired-entry-type entry) 'special) 'tired-special-face)
     (t nil))))

(defsubst tired--face-properties (face)
  "Return the text properties that show FACE.
`face' works when `font-lock-mode' is off.  `font-lock-face' survives
`font-lock-unfontify-region', which removes `face'.  A name cell
carries both, as `package-menu--print-info-simple' does."
  (declare (pure t) (side-effect-free t))
  (list 'face face 'font-lock-face face))

(defun tired--paint-missing-face (string face)
  "Return STRING with FACE on every part that carries no face.
Drop every source text property, so a row never inherits a `keymap',
an `invisible' or a `mouse-face' from its source text.  The
copy starts with no property at all, and one walk of the source spans
paints both properties that a name cell carries: a part that already
holds a `face' takes that face and a part without one takes FACE.  A
`font-lock-face' beside every `face' survives
`font-lock-unfontify-region'.  A FACE of nil leaves the uncovered
parts alone."
  (declare (pure t) (side-effect-free t))
  (let ((copy (substring-no-properties string))
        (position 0)
        (end (length string)))
    (while (< position end)
      (let* ((source (get-text-property position 'face string))
             (next (or (next-single-property-change position 'face
                                                    string end)
                       end))
             (paint (or source face)))
        (when paint
          (add-text-properties position next
                               (tired--face-properties paint)
                               copy))
        (setq position next)))
    copy))

(defun tired--propertize-name (name face &optional spans)
  "Return NAME with FACE applied, or NAME alone when FACE is nil.
Paint SPANS over the result when SPANS holds entries."
  (declare (pure t) (side-effect-free t))
  (let ((string (if face
                    (apply #'propertize name (tired--face-properties face))
                  name)))
    (if spans
        (tired--paint-name-spans string spans)
      string)))

(defun tired-shorten-path (path)
  "Return PATH with the first rule of `tired-shorthand-rules' applied.
The sigil of a matching rule replaces the matched text, and the rest
of PATH stays.  A rule that matches nothing leaves PATH alone.  The
result is for display only, so read the real path from the entry.
Another package calls this function to shorten the paths that it
prints."
  (catch 'done
    (dolist (rule tired-shorthand-rules path)
      (when (string-match (car rule) path)
        (throw 'done (replace-match (cdr rule) t t path))))))

(defun tired--shorthand-target (target)
  "Return TARGET shortened as `tired-shorten-path' shortens it.
The symlink suffix keeps this name, because it shows a link target."
  (tired-shorten-path target))

(defconst tired--link-arrow " -> "
  "Text that separates the name of a symbolic link from its target.")

(defun tired--symlink-suffix (entry)
  "Return the arrow and the target text for the symbolic link ENTRY.
`tired-shorthand-rules' shortens the target text for display."
  (concat tired--link-arrow
          (apply #'propertize
                 (tired--shorthand-target
                  (or (tired-entry-link entry) "?"))
                 (tired--face-properties
                  (if (tired-entry-broken entry)
                      'tired-broken-symlink-face
                    'tired-symlink-target-face)))))

(defun tired--collapsed-name-cell (entry)
  "Return the name cell for the collapsed ENTRY.
Paint every directory component with the directory face, because the
row stands for a chain of directories.  Paint the last component
with the face its own row takes, and close a directory leaf with a
slash.  A symbolic link keeps its target arrow."
  (let* ((name (tired-entry-name entry))
         (file (file-name-nondirectory name))
         (head (string-remove-suffix file name))
         (face (tired--name-face entry file)))
    (concat (tired--propertize-name head 'tired-directory-face)
            (tired--propertize-name file face
                                    (tired--entry-name-spans entry file))
            (when (tired-entry-dirp entry)
              (tired--propertize-name "/" (tired--directory-slash-face face)))
            (when (eq (tired-entry-type entry) 'symlink)
              (tired--symlink-suffix entry)))))

(defvar tired--name-cells nil
  "Hash table of name cells for one redraw, or nil.
`tired--redraw-buffer' binds it, so one row builds its cell once for
the width pass, for the print and for the mouse region, instead of
three times.")

(defconst tired--name-cells-missing (make-symbol "tired--name-cells-missing")
  "Value that marks a row with no cached name cell.")

(defun tired--name-cell (entry)
  "Return the name column string for ENTRY."
  (if (hash-table-p tired--name-cells)
      (let ((cached (gethash entry tired--name-cells
                             tired--name-cells-missing)))
        (if (eq cached tired--name-cells-missing)
            (puthash entry (tired--name-cell-1 entry) tired--name-cells)
          cached))
    (tired--name-cell-1 entry)))

(defun tired--name-cell-1 (entry)
  "Return the name column string for ENTRY, without the redraw cache."
  (let* ((name (tired-entry-name entry))
         (face (tired--name-face entry))
         (spans (tired--entry-name-spans entry name)))
    (cond
     ((tired-entry-collapsed entry) (tired--collapsed-name-cell entry))
     (t (pcase (tired-entry-type entry)
          ('directory
           (concat (tired--propertize-name name face)
                   (tired--propertize-name
                    "/" (tired--directory-slash-face face))))
          ('symlink
           (concat (tired--propertize-name name face spans)
                   (tired--symlink-suffix entry)))
          (_ (tired--propertize-name name face spans)))))))

(defun tired--mouse-help (row)
  "Return the mouse help text for ROW.
The text names the middle-button command and the double-click
command, because the key bindings alone do not describe the mouse.
The middle button visits the row in another window, and the second
click of a double click toggles it."
  (declare (side-effect-free t))
  (cond
   ((tired-section-p row)
    "mouse-2: visit in another window, double-click: fold")
   ((tired--directory-entry-p row)
    (concat "mouse-2: visit in another window, "
            "double-click: show or hide the children"))
   ((tired-file-handler (tired-entry-path row))
    "mouse-2: visit in another window, double-click: expand or collapse")
   (t "mouse-2: visit in another window")))

(defun tired--print-row (id columns)
  "Print one row and paint its help text and its mouse face.
ID and COLUMNS are the arguments that `tabulated-list-printer'
receives.  The paint lands on the line that this call inserts, so no
second pass walks the printed buffer, and a listing of 90 000 rows
saves a walk of 90 000 lines.
The whole line carries the help text, so the indent of a nested row
and the space beside the columns explain the mouse commands too.
The name alone carries `mouse-face', as Dired paints the name of a
file, so the pointer highlights the name and leaves the rest of the
row alone."
  (let ((start (point)))
    (tabulated-list-print-entry id columns)
    (when id
      (let ((end (1- (point)))
            (inhibit-read-only t))
        (add-text-properties start end (list 'help-echo (tired--mouse-help id)))
        (when-let* ((name (tired--name-region-at id columns start end)))
          (add-text-properties (car name) (cdr name)
                               (list 'mouse-face 'highlight)))))))

;;; Sizes and the size walk

(defvar tired--size-cache (make-hash-table :test #'equal)
  "Global memo table for the directory size walks.
Every Tired buffer shares the table.  A key holds the absolute name
of a directory, so a walk needs no `file-truename' call to build
one.  A value holds `(TOTAL . STAMP)', where STAMP is the
`float-time' at which the walk that produced TOTAL started.
`tired-size-cache-ttl' bounds the age of a total and
`tired--size-cache-prune' drops the totals that expire.")

(defvar tired--size-cache-permanent (make-hash-table :test #'equal)
  "Memo table for the totals of `tired-persistent-directories'.
A walk of a directory that matches one of those rules stores its
total here instead of in `tired--size-cache', under the same
`(TOTAL . STAMP)' value.  No age drops a value: it lasts until
`tired-clear-caches', a change of the rules or Emacs exits.")

(defvar tired--child-cache (make-hash-table :test #'equal)
  "Global table of directory child counts.
The directory size walk reads every name of a subtree, so it stores
the number of names that it saw in each directory here, under the
key of `tired--size-cache'.  A count therefore lasts as long as the
total beside it, and no second directory read answers the Elements
column.  A count of a key that
`tired--size-cache-permanent' holds outlives a prune, because the
prune walks the size tables alone.")

(defvar tired--size-cache-rules nil
  "Value of `tired-persistent-directories' that the table holds.
`tired--size-cache-prune' compares it, so a change of the rules
empties `tired--size-cache-permanent' once.")

(defvar tired--size-always nil
  "When non-nil, queue a directory size walk even without a window.
The test suite binds this to t.")

(defvar-local tired--elements-deferred nil
  "Non-nil when a redraw left the element counts of its rows unqueued.
The core sets it while no window shows the listing, and the next
display queues the rows that the window holds.")

(defvar-local tired--size-deferred nil
  "Non-nil when a redraw left a directory size unqueued.
`tired--size-queue' sets it while no window shows the listing, and
a display, a queue pass or the next redraw reads it.")

(defvar-local tired--size-forced nil
  "Time of the refresh that wants every shown total recomputed.
`tired--reload-tables' sets it, and `tired--size-queue' reads it
once and then clears it, so one refresh forces one walk per shown
directory.  A nil value means that the cached totals serve the
redraw.")

(defvar tired--size-walk-once nil
  "Non-nil while one manual walk overrides `tired-directory-size-walk'.
`tired-compute-sizes' binds it, so `tired--size-queue' and
`tired--size-enqueue' fill the cache once although the option stops
every automatic walk.  The binding is dynamic, so it ends with the
command and the idle pass that runs later reads the option alone.")

(defvar-local tired--size-timer nil
  "Timer that redraws the listing to queue its directory size walks.")

(defconst tired--size-redraw-delay 0.3
  "Idle seconds before a redraw queues a deferred directory size.")

(defconst tired--size-walk-batch 64
  "Names that one directory size step reads the attributes of.
The idle queue tests its budget and pending input between steps, so
this count bounds the delay that one step adds to a keystroke while
the page cache answers each call.")

(defconst tired--size-walk-batch-seconds 0.005
  "Seconds that one directory size step spends on a batch of names.
`tired--size-walk-batch' counts names, and a warm page cache answers
one `file-attributes' call in a few microseconds.  A cold disk or a
network file system costs a hundred times as much, so a batch also
stops at this clock: a step then costs one name read over the budget
and never the whole count.  See `docs/adr/0043'.")

(defconst tired--size-walk-single-read-limit 2000
  "Largest directory that one directory size step reads whole.
Up to this count a step reads with one
`directory-files-and-attributes' call, which costs the least per
entry.  A larger directory takes its names alone and then one
`file-attributes' call per batch of `tired--size-walk-batch', which
costs more per entry and never holds the interpreter for a whole
directory.  See `docs/adr/0029'.")

(cl-defstruct (tired--size-walk (:constructor tired--size-walk-create))
  "State of one resumable directory size walk.
STAMP holds the `float-time' at which the walk started, so every
directory that the walk reaches carries one cache age.  STACK holds
the frames of the walk, the deepest first.  A frame is a plist with
`:directory', `:phase', `:pending', `:count', `:total',
`:names', `:rules' and `:readable'."
  stamp
  stack)

(defun tired--size-walk-frame (directory)
  "Return a fresh size walk frame for DIRECTORY.
`:phase' names the step that the frame needs next, `:pending' holds
the names that the frame has not counted yet, `:count' counts the
names that the frame saw, `:total' sums the bytes of its regular
files, `:names' holds the child directories that it visits,
`:rules' holds the matcher of `tired-persistent-files' and
`:readable' says whether the directory read succeeded."
  (declare (side-effect-free t))
  (list :directory (expand-file-name directory)
        :phase 'read
        :pending nil
        :count 0
        :total 0
        :names nil
        :rules nil
        :readable t))

(defun tired--size-cache-valid-p (value)
  "Return non-nil when VALUE holds a total young enough to reuse."
  (declare (side-effect-free t))
  (and (consp value)
       (<= (- (float-time) (cdr value)) tired-size-cache-ttl)))

(defun tired--size-total-clear ()
  "Drop every cached directory total and every child count.
A walk stores a total in `tired--size-cache' or, under a rule of
`tired-persistent-directories', in `tired--size-cache-permanent',
and the names that it counted in `tired--child-cache'.  Keep
`tired--persistent-file-cache', which holds a file size that the
next walk reuses."
  (clrhash tired--size-cache)
  (clrhash tired--size-cache-permanent)
  (clrhash tired--child-cache))

(defun tired--size-cache-clear ()
  "Drop every cached directory size and persistent file size.
Empty `tired--size-cache-permanent' as well, so a directory under a
rule walks its subtree again."
  (tired--size-total-clear)
  (clrhash tired--persistent-file-cache))

(defun tired--size-cache-prune ()
  "Drop every cached total that `tired-size-cache-ttl' expired.
Call it on refresh, so the table holds no more than the directories
that one cache window can reach.  A change of
`tired-persistent-directories' empties `tired--size-cache-permanent'
as well, so a rule that left the list stops after one refresh."
  (unless (equal tired--size-cache-rules tired-persistent-directories)
    (setq tired--size-cache-rules (copy-sequence tired-persistent-directories))
    (let (cleared)
      (maphash (lambda (key _value) (push key cleared))
               tired--size-cache-permanent)
      (clrhash tired--size-cache-permanent)
      (dolist (key cleared)
        (remhash key tired--child-cache))))
  (let (stale)
    (maphash (lambda (key value)
               (unless (tired--size-cache-valid-p value)
                 (push key stale)))
             tired--size-cache)
    (dolist (key stale)
      (remhash key tired--size-cache)
      (unless (hash-table-contains-p key tired--size-cache-permanent)
        (remhash key tired--child-cache)))))

(defun tired--size-window-p ()
  "Return non-nil when a window shows the listing.
A test binds `tired--size-always' to let a fixture walk without a
window."
  (declare (side-effect-free t))
  (or tired--size-always
      (and (get-buffer-window-list (current-buffer) nil t) t)))

(defun tired--child-count (directory)
  "Return the number of names that the size walk saw in DIRECTORY.
Return nil when no walk of DIRECTORY has landed yet, so the caller
reads the directory itself."
  (declare (side-effect-free t))
  (gethash (tired--path-key directory) tired--child-cache))

(defun tired--size-store (key total walk)
  "KEY's total becomes TOTAL as of the start stamp of WALK.
A KEY that matches `tired-persistent-directories' lands in
`tired--size-cache-permanent', so no window drops it."
  (puthash key (cons total (or (tired--size-walk-stamp walk) (float-time)))
           (if (tired--persistent-p key)
               tired--size-cache-permanent
             tired--size-cache)))

(defun tired--size-walk-fold (frame pairs)
  "Return FRAME with the attributes of PAIRS folded into it.
PAIRS holds (NAME . ATTRIBUTES) conses.  Add the size of a regular
file, queue a child directory unless `tired-directory-size-exclude'
names it, and count every name, so the Elements column reads no
directory of its own.  Skip symbolic links, so a link cycle cannot
loop.  A regular file that the matcher of `tired-persistent-files'
names lands in `tired--persistent-file-cache', so a rule that states
that the file never changes stores the size that the walk just read."
  (let ((directory (plist-get frame :directory))
        (prefix (file-name-as-directory (plist-get frame :directory)))
        (rules (plist-get frame :rules))
        (total (plist-get frame :total))
        (count (plist-get frame :count))
        (children (plist-get frame :names)))
    (dolist (pair pairs)
      (unless (member (car pair) '("." ".."))
        (setq count (1+ count))
        (let* ((attributes (cdr pair))
               (type (file-attribute-type attributes))
               (size (or (file-attribute-size attributes) 0)))
          (cond
           ((eq t type)
            ;; A child that `tired-directory-size-exclude' names adds
            ;; no byte to this total and takes no frame of its own.
            (let ((child (tired--path-in-directory directory (car pair))))
              (unless (tired--size-excluded-p child)
                (push child children))))
           ((stringp type) nil)
           (t (setq total (+ total size))
              (when (and rules (null type) attributes)
                (let ((path (concat prefix (car pair))))
                  (when (string-match-p rules path)
                    (puthash path size tired--persistent-file-cache)))))))))
    (plist-put (plist-put (plist-put frame :total total) :count count)
               :names children)))

(defun tired--size-walk-scanned (frame)
  "Return FRAME ready to visit its children, with its count recorded.
The count lands in `tired--child-cache', so the Elements column reads
no directory of its own.  An unreadable directory records no count,
because zero children and a failed read are different answers."
  (let ((key (tired--path-key (plist-get frame :directory))))
    (if (plist-get frame :readable)
        (puthash key (plist-get frame :count) tired--child-cache)
      (remhash key tired--child-cache)))
  (plist-put frame :phase 'visit))

(defun tired--size-walk-whole-pairs (directory pending rules)
  "Return the attribute pairs that DIRECTORY holds for PENDING.
RULES holds the matcher of `tired-persistent-files'.  A name that the
session table answered stays out of the result, so the fold never
counts it twice.  RULES nil means that no name answered, and one
whole-directory read then serves every name."
  (declare (side-effect-free t))
  (if (null rules)
      (ignore-errors (directory-files-and-attributes directory nil nil t))
    (let ((wanted (make-hash-table :test #'equal))
          pairs)
      (dolist (name pending)
        (puthash name t wanted))
      (dolist (pair (ignore-errors
                      (directory-files-and-attributes directory nil nil t)))
        (when (hash-table-contains-p (car pair) wanted)
          (push pair pairs)))
      (nreverse pairs))))

(defun tired--size-walk-whole-read-p (names pending)
  "Return non-nil when one whole-directory read beats one call per miss.
NAMES holds every name of the directory and PENDING the names that
still wait for their attributes.  One
`directory-files-and-attributes' call costs about a third as much as
a `file-attributes' call for each name, so the whole-directory read
wins while the pending names make up a third of the directory.  The
batched path serves the rest, and it also caps the read: a
directory above `tired--size-walk-single-read-limit' never takes one
call for the whole directory."
  (declare (side-effect-free t))
  (and (<= (length names) tired--size-walk-single-read-limit)
       (< (length names) (* 3 (length pending)))))

(defun tired--size-walk-kept (frame names)
  "Return (FRAME . WAITING) with the kept sizes of NAMES added to FRAME.
A name that `tired-persistent-files' covers and that
`tired--persistent-file-cache' holds adds its size and one to the
count with no file system call at all.  WAITING holds every other
name, in order, for the attribute read."
  (let ((prefix (file-name-as-directory (plist-get frame :directory)))
        (rules (plist-get frame :rules))
        (total (plist-get frame :total))
        (count (plist-get frame :count))
        waiting)
    (dolist (name names)
      (if-let* ((size (tired--persistent-file-size (concat prefix name) rules)))
          (setq total (+ total size)
                count (1+ count))
        (push name waiting)))
    (cons (plist-put (plist-put frame :total total) :count count)
          (nreverse waiting))))

(defun tired--size-walk-read (walk)
  "Read the names of the head frame of WALK and fold them in.
An unreadable directory counts as empty.  Up to
`tired--size-walk-single-read-limit' names, this step folds the sizes
that `tired-persistent-files' keeps and reads the rest with one
`directory-files-and-attributes' call, which costs the least per
entry.  A larger directory keeps its names in `:pending' and counts
them one batch per step in `tired--size-walk-stat', so neither a C
call nor a Lisp loop holds the interpreter for a whole directory.
See `docs/adr/0029' and `docs/adr/0043'."
  (let* ((stack (tired--size-walk-stack walk))
         (frame (car stack))
         (directory (plist-get frame :directory))
         (read (tired--directory-read directory))
         (names (car read))
         (ready (plist-put (plist-put frame :rules
                                      (tired--persistent-file-matcher))
                           :readable (cdr read))))
    (setcar stack
            (if (> (length names) tired--size-walk-single-read-limit)
                (plist-put (plist-put ready :pending names) :phase 'stat)
              (let* ((kept (tired--size-walk-kept ready names))
                     (waiting (cdr kept)))
                (if (or (null waiting)
                        (tired--size-walk-whole-read-p names waiting))
                    (tired--size-walk-scanned
                     (tired--size-walk-fold
                      (car kept)
                      (when waiting
                        (tired--size-walk-whole-pairs
                         directory waiting (plist-get ready :rules)))))
                  (plist-put (plist-put (car kept) :pending waiting)
                             :phase 'stat)))))
    :more))

(defun tired--size-walk-stat (walk)
  "Read the attributes of one batch of the head frame of WALK.
The batch stops at `tired--size-walk-batch' names or at
`tired--size-walk-batch-seconds' after its first name, whichever comes
first, and the clock covers the attribute read itself, because that
read is the part that a cold disk or a network file system stretches.
A name that `tired-persistent-files' covers adds its size with no
file system call.  The frame moves to its visit phase once its names
run out, so the walk then queues the child directories that its
batches found."
  (let* ((stack (tired--size-walk-stack walk))
         (frame (car stack))
         (directory (plist-get frame :directory))
         (prefix (file-name-as-directory directory))
         (rules (plist-get frame :rules))
         (pending (plist-get frame :pending))
         (deadline (+ (float-time) tired--size-walk-batch-seconds))
         (taken 0)
         (total (plist-get frame :total))
         (count (plist-get frame :count))
         pairs)
    (while (and pending
                (< taken tired--size-walk-batch)
                (or (zerop taken) (< (float-time) deadline)))
      (let ((name (car pending)))
        (setq pending (cdr pending)
              taken (1+ taken))
        (if-let* ((size (and rules
                             (tired--persistent-file-size
                              (concat prefix name) rules))))
            (setq total (+ total size)
                  count (1+ count))
          (push (cons name
                      (ignore-errors
                        (file-attributes
                         (tired--path-in-directory directory name))))
                pairs))))
    (setcar stack
            (tired--size-walk-fold
             (plist-put (plist-put (plist-put frame :total total)
                                   :count count)
                        :pending pending)
             (nreverse pairs)))
    (when (null pending)
      (setcar stack (tired--size-walk-scanned (car stack))))
    :more))

(defun tired--size-walk-visit (walk)
  "Push the next child directory of the head frame of WALK."
  (let* ((stack (tired--size-walk-stack walk))
         (frame (car stack))
         (names (plist-get frame :names)))
    (setcar stack (plist-put frame :names (cdr names)))
    (setf (tired--size-walk-stack walk)
          (cons (tired--size-walk-frame (car names)) stack))))

(defun tired--size-walk-close (walk)
  "Close the head frame of WALK and add its total to the parent.
Store the total of the frame first, so a nested directory keeps its
own number.  Return `:more' while a frame stays in WALK and `:done'
at its root."
  (let* ((stack (tired--size-walk-stack walk))
         (frame (car stack))
         (total (plist-get frame :total))
         (rest (cdr stack)))
    (tired--size-store (tired--path-key (plist-get frame :directory))
                       total walk)
    (setf (tired--size-walk-stack walk) rest)
    (if (null rest)
        :done
      (let ((parent (car rest)))
        (setcar rest (plist-put parent :total
                                (+ (plist-get parent :total) total)))
        :more))))

(defun tired--size-walk-step (job)
  "Advance the walk of JOB by one directory, batch or frame.
Return `:more' while a frame waits and `:done' after the root total
lands in the cache.  The caller tests its budget between steps, so
one step stays small: a name read, one batch of attributes, one
child frame, or one close."
  (let* ((walk (tired--job-data job))
         (stack (tired--size-walk-stack walk)))
    (cond
     ((null stack) :done)
     ((eq (plist-get (car stack) :phase) 'read)
      (tired--size-walk-read walk))
     ((eq (plist-get (car stack) :phase) 'stat)
      (tired--size-walk-stat walk))
     ((plist-get (car stack) :names)
      (tired--size-walk-visit walk)
      :more)
     (t (tired--size-walk-close walk)))))

(defun tired--size-walk-advance (job)
  "Advance JOB by one step and stop a walk that signals.
Store a zero total for the root, so a tree that raises an error
costs one pass and no second walk inside the cache window."
  (condition-case err
      (tired--size-walk-step job)
    (error
     (display-warning
      'tired
      (format "Directory size walk failed on %s: %s"
              (abbreviate-file-name (tired--job-key job))
              (error-message-string err))
      :warning)
     (tired--size-store (tired--job-key job) 0 (tired--job-data job))
     :done)))

(defun tired--size-walk-finish (job)
  "Mark the buffers that wait for the walk of JOB for a repaint."
  (tired--queue-mark-dirty (tired--job-owners job)))

(defun tired--size-walk-job-p (job)
  "Return non-nil when JOB walks a directory size."
  (declare (pure t) (side-effect-free t))
  (eq (tired--job-kind job) 'size))

(defun tired--size-walk-under-p (key directory)
  "Return non-nil when KEY names DIRECTORY or a directory below it."
  (declare (side-effect-free t))
  (let ((directory (tired--path-key directory)))
    (or (equal key directory)
        (string-prefix-p (file-name-as-directory directory) key))))

(defun tired--size-drop-stale (directory)
  "Drop the queued size walks that a reload of DIRECTORY makes stale.
A walk of DIRECTORY or a directory below it loses this buffer as an
owner.  A walk with no other owner leaves the queue, and the redraw
queues a fresh one.  A shared walk keeps its place for the other
listing.  A walk of another tree stays, because this reload did not
read that tree."
  (when directory
    (dolist (job (copy-sequence tired--queue-jobs))
      (when (and (tired--size-walk-job-p job)
                 (tired--size-walk-under-p (tired--job-key job) directory))
        (let ((owners (delq (current-buffer) (tired--job-owners job))))
          (if owners
              (setf (tired--job-owners job) owners)
            (tired--queue-drop job)))))))

(defun tired--size-enqueue (key directory &optional force entry)
  "Queue, under the cache key KEY, an idle walk of DIRECTORY.
A kept total, a young total, a remote directory, an excluded
directory and a queued walk cost no walk.  A kept total is one that
`tired--size-cache-permanent' holds, so a refresh walks no directory
under `tired-persistent-directories'.  A listing that shows a
directory whose walk already waits joins that walk, so one read and
one repaint serve every listing.
A nil `tired-directory-size-walk' queues nothing, unless
`tired--size-walk-once' holds, which is what `tired-compute-sizes'
binds for one manual reading.
FORCE recomputes a young total, because a refresh asked for the
size that the disk holds now.  FORCE also drops a queued walk that
started before FORCE, because that walk can still store a scan that
predates the change.  The new walk takes the owners of the walk it
replaces, so no listing that waited loses its repaint.  A walk that
started after FORCE stays, so one
refresh never restarts itself.  ENTRY, when non-nil, is the row that
asked for the walk, so its listing takes ownership of the new one."
  (when (and (or tired-directory-size-walk tired--size-walk-once)
             (not (hash-table-contains-p key tired--size-cache-permanent))
             (not (tired--size-skip-p directory entry))
             (or force
                 (not (tired--size-cache-valid-p
                       (gethash key tired--size-cache)))))
    (let ((owners (list (current-buffer))))
      (when force
        (when-let* ((job (tired--queue-job 'size key)))
          (when (< (or (tired--size-walk-stamp (tired--job-data job)) 0)
                   force)
            (dolist (owner (tired--job-owners job))
              (unless (memq owner owners)
                (push owner owners)))
            (tired--queue-drop job))))
      (if-let* ((job (tired--queue-job 'size key)))
          (tired--queue-adopt job (current-buffer))
        (tired--queue-enqueue
         (tired--job-create
          :kind 'size
          :key key
          :step #'tired--size-walk-advance
          :finish #'tired--size-walk-finish
          :budget tired-directory-size-budget
          :owners owners
          :data (tired--size-walk-create
                 :stamp (float-time)
                 :stack (list (tired--size-walk-frame directory)))))))))

(defun tired--size-ancestor-p (key directories)
  "Return non-nil when a directory above KEY waits for a walk.
DIRECTORIES holds the keys that the redraw collected.  Stop at the
shown directory, so no row above the listing counts as an ancestor.
The parent of the filesystem root is the root, so the walk also stops
at the ceiling itself, or a listing of `/` would never end."
  (declare (side-effect-free t))
  (let ((ceiling (tired--path-key tired--directory))
        (parent (directory-file-name (file-name-directory key)))
        found)
    (while (and parent
                (not found)
                (not (equal parent ceiling))
                (string-prefix-p (file-name-as-directory ceiling)
                                 (file-name-as-directory parent)))
      (setq found (gethash parent directories)
            parent (directory-file-name (file-name-directory parent))))
    found))

(defun tired--size-queue ()
  "Queue the visible directory rows for an idle size walk.
`tired--redraw-buffer' calls this after the print.  A listing that
no window shows queues nothing and sets `tired--size-deferred', so
the next display starts the walk.  A nil
`tired-directory-size-walk' queues nothing and clears the deferred
flag with the forced stamp, so no listing waits for a walk and no
stale refresh restarts one later.  A non-nil
`tired--size-walk-once' outranks both clauses, so the manual call of
`tired-compute-sizes' queues the visible rows even while the option
holds nil, and leaves `tired--size-deferred' set when no window shows
the listing, so the display that follows prints the totals that the
walk stores.  Only the topmost row of a chain queues, because a walk
covers the subtree of its row."
  (cond
   ((not (or tired-directory-size-walk tired--size-walk-once))
    (setq tired--size-forced nil)
    (setq tired--size-deferred nil))
   ((and (not tired--size-walk-once)
         (not (tired--size-window-p)))
    (setq tired--size-deferred t))
   (t
    (unless (tired--size-window-p)
      (setq tired--size-deferred t))
    (let ((directories (make-hash-table :test #'equal))
          (force tired--size-forced))
      (setq tired--size-forced nil)
      (dolist (cell (tired--visible-rows))
        (let ((row (car cell)))
          (when (and (tired-entry-p row)
                     (tired-entry-dirp row)
                     (not (tired--size-skip-p (tired-entry-path row) row)))
            (puthash (tired--path-key (tired-entry-path row)) row
                     directories))))
      (maphash (lambda (key row)
                 (unless (tired--size-ancestor-p key directories)
                   (tired--size-enqueue key key force row)))
               directories)))))

(defun tired--size-walk-resync ()
  "Start or stop the idle size walks after the walk option changed.
A nil `tired-directory-size-walk' drops every queued walk, because
no pass then reads another directory, empties the totals and the
child counts that earlier walks stored, and redraws every Tired
buffer, so no row shows a size that the option stops Tired from
computing.  A non-nil value queues every Tired buffer again: a shown
listing queues its visible rows at once, and a hidden one sets
`tired--size-deferred', so its next display starts the walk it would
have queued there."
  (if tired-directory-size-walk
      (dolist (buffer (buffer-list))
        (when (buffer-live-p buffer)
          (with-current-buffer buffer
            (when (derived-mode-p 'tired-mode)
              (tired--size-queue)))))
    (tired--queue-drop-where #'tired--size-walk-job-p)
    (tired--size-total-clear)
    (dolist (buffer (buffer-list))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (when (derived-mode-p 'tired-mode)
            (setq tired--size-deferred nil)
            (tired--redraw)))))))

(defun tired--size-walk-set (symbol value)
  "Set SYMBOL to VALUE and resync the idle size walks.
The setter of `tired-directory-size-walk', so Customize and
`setopt' stop the walks that wait, drop the totals that they stored
and start the walks that a shown listing needs."
  (set-default symbol value)
  (tired--size-walk-resync))

(defun tired--directory-total (directory)
  "Return the byte total that the memo table holds for DIRECTORY, or nil.
The redraw reads the two memo tables alone, so no redraw walks a
tree, and a total that `tired--size-cache-permanent' keeps needs no
rule match.  A refresh drops the totals that
`tired-size-cache-ttl' expired, and `tired--size-queue' queues a new
walk for a directory without a young total.  A refresh also queues a
walk of every directory that it shows, so a live total never hides a
change that the refresh just read from the disk."
  (declare (side-effect-free t))
  (let ((key (tired--path-key directory)))
    (let ((hit (or (gethash key tired--size-cache-permanent)
                   (gethash key tired--size-cache))))
      (when (consp hit)
        (car hit)))))

(defvar-local tired--name-column-window-width nil
  "Width of the window that the last print sized the name column for.
A redraw records it, and `tired--width-changed-p' compares it, so a
resize costs one `window-width' call instead of a walk over every
row.")

(defvar-local tired--width-window nil
  "Window that decides the name column width, or nil before a redraw.
`tabulated-list-format' belongs to the buffer, so one width serves
every window and every frame that shows the listing.  A redraw pins
the window that renders the listing here, and a later redraw reads
the pin, so a timer or a frame event never restyles the columns from
a window of another size.")

(defun tired--width-window (&optional hint)
  "Return the window that decides the name column width.
Prefer the pin in `tired--width-window' while it still shows the
listing, then HINT while it shows the listing, then the selected
window while it shows it, then the first window that shows it.
The selected window alone is no answer: it can show another buffer
in another frame, with another width, and the buffer holds one
`tabulated-list-format' for every window."
  (declare (side-effect-free t))
  (let ((shown (get-buffer-window-list (current-buffer) nil t)))
    (cond
     ((memq tired--width-window shown) tired--width-window)
     ((memq hint shown) hint)
     ((memq (selected-window) shown) (selected-window))
     ((car shown))
     (t (selected-window)))))

(defun tired--pin-width-window (&optional hint)
  "Pin the window that decides the name column width, and return it.
HINT is the window that a caller offers, or nil.  A window that
does not show the listing stays unpinned, so a listing that no
window shows keeps a stale pin out of its way."
  (let ((window (tired--width-window hint)))
    (when (memq window (get-buffer-window-list (current-buffer) nil t))
      (setq tired--width-window window))
    window))

(defun tired--schedule-size-redraw (&optional delay)
  "Redraw the listing after DELAY seconds to queue a deferred size or count.
DELAY defaults to `tired--size-redraw-delay'.  A zero delay moves the
redraw out of a display hook, where a reprint must wait.  A listing
that no window shows queues nothing, and the next display starts the
walk and the counts."
  (when (and (or tired--size-deferred tired--elements-deferred)
             (tired--size-window-p)
             (not (timerp tired--size-timer)))
    (let ((buffer (current-buffer)))
      (setq tired--size-timer
            (run-at-time (or delay tired--size-redraw-delay)
                         nil #'tired--size-redraw buffer)))))

(defun tired--size-redraw (buffer)
  "Redraw BUFFER so a shown listing queues its directory size walks."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq tired--size-timer nil)
      (when (and (derived-mode-p 'tired-mode)
                 (or tired--size-deferred tired--elements-deferred)
                 (tired--size-window-p))
        (tired--redraw (tired--width-window))))))

(defun tired--elements-queue-shown ()
  "Queue the element counts that the windows of the listing show.
`post-command-hook' calls this, so a scroll queues the rows that it
revealed.  The core keeps no count itself, so it calls
`tired--elements-queue-function'."
  (when (and tired--elements-queue-function
             (tired--size-window-p))
    (funcall tired--elements-queue-function)))

(defun tired--window-buffer-changed (window)
  "Redraw the listing after WINDOW starts to show it.
A redraw that no window shows queues no directory size walk and no
element count, so the first redisplay of the buffer queues both.
Redisplay runs this hook, so the reprint goes through a timer.  A
listing that waits for its whole-tree expansion starts that attempt
here, because `find-file' displays the buffer after
`tired-noselect' returns.  Redisplay calls the hook of the buffer
that a window leaves as well, so a window that shows another buffer
afterwards does nothing here."
  (when (eq (window-buffer window) (current-buffer))
    (when tired--expand-fits-pending
      (tired--schedule-expand-all window))
    (when (or tired--size-deferred tired--elements-deferred)
      (tired--schedule-size-redraw 0))))

(defun tired--size-cell (entry)
  "Return the size column string for ENTRY.
A remote directory keeps the column empty, because a walk over the
network costs one round trip per file, and a directory that
`tired-directory-size-exclude' names keeps it empty too.
`tired--shown-size' decides the number, so the size sort and the cell
agree."
  (declare (side-effect-free t))
  (let ((size (tired--shown-size entry)))
    (if size (file-size-human-readable size) "")))

(defun tired--size-column (entry)
  "Return the size cell for ENTRY, painted with `tired-file-size'.
An empty cell keeps no face, because a face on no text shows
nothing."
  (declare (side-effect-free t))
  (let ((text (tired--size-cell entry)))
    (if (string-empty-p text)
        text
      (propertize text 'face 'tired-file-size
                  'font-lock-face 'tired-file-size))))

(defun tired--elements-show (row)
  "Return the element count that ROW shows, or nil.
A section row carries the count that its handler read, so its cell
needs no cache read.  Every other row reads the count of
`tired-elements' through `tired--elements-value-function'.  A row
without a value sorts and prints as unknown."
  (if (tired-section-p row)
      (tired-section-count row)
    (if tired--elements-value-function
        (funcall tired--elements-value-function row)
      nil)))

(defun tired--elements-cell (row)
  "Return the Elements cell for ROW.
A row without a count keeps the cell empty, so a pending count shows
nothing until the idle queue fills it."
  (let ((count (tired--elements-show row)))
    (if (integerp count) (number-to-string count) "")))

;;; Columns, header and mode line

(defun tired--mode-expected (entry)
  "Return the permission bits that the type of ENTRY expects.
A regular file expects 644, a directory 755 and a symbolic link
777.  Any other type expects nothing, so its cell keeps the plain
face."
  (declare (pure t) (side-effect-free t))
  (pcase (tired-entry-type entry)
    ('file #o644)
    ('directory #o755)
    ('symlink #o777)))

(defun tired--mode-expected-p (entry modes)
  "Return non-nil when ENTRY expects exactly the bits in MODES.
MODES is the mode string that `file-attributes' returns.  An entry
type without an expectation matches nothing."
  (declare (pure t) (side-effect-free t))
  (and (stringp modes)
       (let ((expected (tired--mode-expected entry)))
         (and expected (= expected (tired--mode-octal modes))))))

(defun tired--mode-cell (entry)
  "Return the Mode column string for ENTRY.
With `tired-short-mode' set, the cell holds the permission bits in
octal, such as `755', and every entry type prints that form.  The
option nil keeps the long string, where a `w' in the group or the
world part takes `tired-perm-write-face', the way Dired paints it.
Like the Dired rule, the long form needs a `-' or a `d' in its
first place.

A cell whose bits match the expectation of its entry type dims as
one run in `tired-ignored-face', so an unusual permission set stands
out in the plain face.  That run paints no write bit, because a
matching symlink holds `777' and the whole cell already dims."
  (declare (side-effect-free t))
  (let ((modes (tired-entry-mode entry)))
    (cond
     ((not (and (stringp modes) (<= 10 (length modes))))
      (or modes ""))
     ((tired--mode-expected-p entry modes)
      (apply #'propertize
             (if tired-short-mode
                 (format "%o" (tired--mode-octal modes))
               modes)
             (tired--face-properties 'tired-ignored-face)))
     (tired-short-mode
      (format "%o" (tired--mode-octal modes)))
     ((not (memq (aref modes 0) '(?- ?d))) modes)
     (t
      (let ((cell (copy-sequence modes))
            (index 5))
        (while (<= index 8)
          (when (eq (aref cell index) ?w)
            (add-text-properties index (1+ index)
                                 (tired--face-properties
                                  'tired-perm-write-face)
                                 cell))
          (setq index (+ index 3)))
        cell)))))

(defconst tired--short-date-format "%y%m%d%H%M"
  "Format string of the ten digits that `tired-short-date' prints.")

(defun tired--date-expected-p (entry)
  "Return non-nil when the Modified cell of ENTRY holds no date.
A path below `tired-ignored-date-directory' carries the epoch, so the
cell tells the user nothing about the file and dims.  A nil
directory turns the dim off."
  (declare (side-effect-free t))
  (let ((directory tired-ignored-date-directory)
        (mtime (tired-entry-mtime entry))
        (path (tired-entry-path entry)))
    (and (stringp directory)
         (stringp path)
         (numberp mtime)
         (<= 0 mtime 1)
         (string-prefix-p (file-name-as-directory directory) path))))

(defun tired--modified-format ()
  "Return the format string that the Modified column prints.
`tired-short-date' wins over `tired-date-format'."
  (declare (side-effect-free t))
  (if tired-short-date tired--short-date-format tired-date-format))

(defun tired--date-text (mtime)
  "Return the Modified cell text that MTIME prints, without a face."
  (declare (side-effect-free t))
  (format-time-string (tired--modified-format) mtime))

(defun tired--date-cell (entry)
  "Return the Modified column string for ENTRY.
With `tired-short-date' set, the cell holds the ten digits of
`tired--short-date-format', such as `2611281309', and its six date
digits carry `tired-date-day' beside `tired-date'.  The other form
prints `tired-date-format' in `tired-date' alone.

A cell whose time is the epoch inside `tired-ignored-date-directory'
dims as one run in `tired-ignored-face', so a date that a build
stamped stands out as no date at all."
  (declare (side-effect-free t))
  (let ((mtime (tired-entry-mtime entry)))
    (cond
     ((null mtime) "")
     ((tired--date-expected-p entry)
      (apply #'propertize (tired--date-text mtime)
             (tired--face-properties 'tired-ignored-face)))
     (t
      (let ((cell (apply #'propertize (tired--date-text mtime)
                         (tired--face-properties 'tired-date))))
        (when tired-short-date
          (add-text-properties
           0 6 (tired--face-properties '(tired-date tired-date-day))
           cell))
        cell)))))

(defun tired--row (row depth)
  "Return the tabulated list row for ROW at DEPTH.
ROW is a `tired-entry' or a `tired-section'.  A section leaves the
size, the date and the mode empty, and fills the Elements cell with
the count that its handler read, because one table format serves
every row.
Emacs 31 requires a vector of column descriptors here; a list makes
`tabulated-list-print-entry' signal a type error.  A nil row prints
one blank line, because a caller that adds a group of rows below the
tree separates it from the listing with one."
  (cond
   ((null row) (vector "" "" "" "" ""))
   ((tired-section-p row)
    (vector (concat (make-string (* 2 depth) ?\s)
                    (tired--section-cell row))
            ""
            (tired--elements-cell row)
            ""
            ""))
   (t
    (vector (concat (make-string (* 2 depth) ?\s)
                    (tired--name-cell row))
            (tired--size-column row)
            (tired--elements-cell row)
            (tired--date-cell row)
            (tired--mode-cell row)))))

(defun tired--tabulated-entries ()
  "Return `tabulated-list-entries' for the current listing.
Each element is (ID COLUMNS), where ID is the row and COLUMNS is the
vector that `tired--row' builds."
  (mapcar (lambda (row)
            (list (car row) (tired--row (car row) (cdr row))))
          (tired--visible-rows)))

(defun tired--column-sort-keymap (key)
  "Return a key map that sorts the listing by KEY.
A click on the header of the column runs `tired--sort-by-column',
so the column that already sorts the listing flips the direction."
  (declare (side-effect-free t))
  (let ((map (make-sparse-keymap))
        (command (lambda () (interactive) (tired--sort-by-column key))))
    (define-key map [header-line mouse-1] command)
    ;; `follow-link' can turn a click into a drag event.  Bind the
    ;; second button too, so the header sorts either way.
    (define-key map [header-line mouse-2] command)
    map))

(defun tired--sort-indicator ()
  "Return the character that marks the current sort direction.
The character comes from `tabulated-list-gui-sort-indicator-asc'
and `tabulated-list-gui-sort-indicator-desc', so the user sets the
marker through the Emacs options.  `tabulated-list-mode' supplies a
buffer-local `glyphless-char-display' table, so a text terminal frame
shows `tabulated-list-tty-sort-indicator-asc' or
`tabulated-list-tty-sort-indicator-desc' in its place."
  (declare (side-effect-free t))
  (if tired--sort-flip
      tabulated-list-gui-sort-indicator-desc
    tabulated-list-gui-sort-indicator-asc))

(defun tired--column-label (label key)
  "Return LABEL with a direction indicator when KEY is the sort key.
The label carries a key map, so a click on the header sorts by that
column.  The indicator stays in the string, and a click on the
current sort column flips the direction."
  (declare (side-effect-free t))
  (propertize (if (eq key tired--sort-key)
                  (concat label (format " %c" (tired--sort-indicator)))
                label)
              'keymap (tired--column-sort-keymap key)
              'mouse-face 'header-line-highlight
              'help-echo "mouse-1: sort by this column"))

(defun tired--modified-places ()
  "Return the places the Modified column takes.
The width follows the stamp, so a longer `tired-date-format'
widens the column, and `tired-short-date' takes the ten digits of
`tired--short-date-format'."
  (declare (side-effect-free t))
  (string-width (format-time-string (tired--modified-format) 0)))

(defun tired--fixed-column-width ()
  "Return the width of the columns that keep their size.
The sum covers the size, modification time, elements and mode
columns and the pad space that closes the name, the size, the
elements and the modified column, because
`tabulated-list-print-col' writes one space after every column but
the last.  The mode column takes ten places in the long form and
four in the short form of `tired-short-mode', so its four digits
align right.  The modified column takes the places of
`tired--modified-places'."
  (declare (side-effect-free t))
  (+ 23 (tired--modified-places) (if tired-short-mode 4 10)))

(defun tired--name-column-width (&optional window)
  "Return the width of the name column for WINDOW.
Grow the column to the longest visible name.  Clamp it to at least
`tired-name-column-min-width' and to the window width minus the
other columns."
  (let ((longest (string-width (tired--column-label "Name" 'name)))
        (available (- (window-width (or window (selected-window)))
                      (tired--fixed-column-width))))
    (when tired--directory
      (dolist (row (tired--visible-rows))
        (setq longest
              (max longest
                   (+ (* 2 (cdr row))
                      (string-width (tired--row-name-cell (car row))))))))
    (max tired-name-column-min-width
         (min longest available))))

(defun tired--format (&optional name-width)
  "Return `tabulated-list-format' for the current sort state.
NAME-WIDTH is the width of the name column, or nil to size the
column from the current listing."
  (vector
   (list (tired--column-label "Name" 'name)
         (or name-width (tired--name-column-width))
         nil)
   (list (tired--column-label "Size" 'size) 9 nil :right-align t)
   (list (tired--column-label "Elements" 'elements) 10 nil :right-align t)
   (list (tired--column-label "Modified" 'modified)
         (tired--modified-places)
         nil)
   (list (tired--column-label "Mode" 'mode)
         (if tired-short-mode 4 10)
         nil
         :right-align t)))

(defun tired--escape-mode-line (text)
  "Return TEXT with every percent sign doubled.
The mode line and the header line read `%' as the start of a
substitution, so a literal sign needs two.  A filter string and a
directory name can hold any character, and `%b' in a filter would
print the buffer name."
  (declare (pure t) (side-effect-free t))
  (replace-regexp-in-string "%" "%%" text t t))

(defun tired--header-title ()
  "Return the listing state shown in the header line.
The buffer name already names the directory, so the header line
holds the state alone and stays empty without one.  The filter
stays out: `tired--mode-line' reports it in the same bracket group
as the hidden count, so it reads in one place alone."
  (declare (side-effect-free t))
  (let ((parts '()))
    (when tired--narrowed
      (push "[narrowed]" parts))
    (when tired--hide-dotfiles
      (push "[dotfiles hidden]" parts))
    (mapconcat #'identity (nreverse parts) "  ")))

(defun tired--count-hidden ()
  "Return the number of entries that `tired-hidden-regexps' matches.
Count the entries of every shown directory, whether or not the
filter, the narrow snapshot or the dotfile setting also hides one,
and whether or not the buffer shows them at the moment."
  (declare (side-effect-free t))
  (let ((count 0))
    (when (and tired-hidden-regexps (hash-table-p tired--tables))
      (maphash
       (lambda (_directory table)
         (maphash (lambda (_name entry)
                    (when (tired--hidden-name-p (tired-entry-name entry))
                      (setq count (1+ count))))
                  table))
       tired--tables))
    count))

(defun tired--mode-line ()
  "Return the `tired-mode' mode line string.
Return the empty string when the listing holds no optional state, so
an ordinary listing shows no bracket group at all."
  (let ((parts '()))
    (when tired--selection
      (push (format "%d selected, %s"
                    (length tired--selection)
                    (file-size-human-readable (tired--selection-size)))
            parts))
    (when (and (null tired--selection) (use-region-p))
      (let ((entries (tired--region-entries)))
        (push (format "%d in region, %s"
                      (length entries)
                      (file-size-human-readable (tired--entries-size entries)))
              parts)))
    (when tired--flagged-deletion
      (push (format "%d flagged for deletion"
                    (length tired--flagged-deletion))
            parts))
    (when tired--narrowed
      (push "narrowed" parts))
    (let ((files (tired--expanded-files)))
      (when files
        (push (format "%d expanded" (length files)) parts)))
    (when tired--expand-fits-cut
      (push "tree cut" parts))
    (when (> tired--hidden-total 0)
      (push (format (if tired--show-hidden
                        "%d hidden shown"
                      "%d hidden")
                    tired--hidden-total)
            parts))
    (when tired--filter
      (push (format "filter: %s" tired--filter) parts))
    (unless tired-collapse-single-child
      (push "no collapse" parts))
    (unless tired-auto-revert
      (push "auto-revert off" parts))
    (if parts
        (concat " [" (string-join (nreverse parts) ", ") "]")
      "")))

(defun tired--update-mode-line ()
  "Rebuild the Tired part of the mode line and install it.
The redraw calls this, so redisplay reads one string instead of
calling `tired--mode-line' for every visible frame.  That function
walks the tree to sum the selection size, and a redisplay must not
pay for it.  A region change runs the function too, because the
region count changes with no redraw."
  (setq tired--mode-line-region (tired--region-signature))
  (let ((text (tired--mode-line)))
    (unless (equal text tired--mode-line-cache)
      (setq tired--mode-line-cache text)
      (setq mode-line-format
            (if (string-empty-p text)
                tired--mode-line-base
              (append tired--mode-line-base
                      (list (tired--escape-mode-line text)))))))
  (force-mode-line-update))

(defun tired--region-signature ()
  "Return a value that changes when the active region changes.
The mode line reports the number of rows in the region, and point
motion inside an active region changes that number with no redraw
and no mark hook, so the cache keys on this signature."
  (declare (side-effect-free t))
  (when (region-active-p)
    (list (region-beginning) (region-end))))

(defun tired--mode-line-maybe-update ()
  "Rebuild the mode line when the active region changed.
`tired-mode' runs this from `post-command-hook', so a moved point
inside an active region reaches the mode line without a redraw."
  (unless (equal (tired--region-signature) tired--mode-line-region)
    (tired--update-mode-line)))

;;; Point and path answers

(defun tired--row-at-point ()
  "Return the row at point, or nil when there is none.
The row is a `tired-entry' or a `tired-section'."
  (declare (side-effect-free t))
  (let ((id (tabulated-list-get-id)))
    (and (or (tired-entry-p id) (tired-section-p id)) id)))

(defun tired--row-at (position)
  "Return the row on the line at POSITION, or nil."
  (when position
    (save-excursion
      (goto-char position)
      (tired--row-at-point))))

(defun tired--name-text (row)
  "Return the displayed name of ROW without indentation and decoration.
The decoration covers the arrow that shows a symbolic link target
and the slash that closes a directory name."
  (let ((cell (tired--row-name-cell row)))
    (cond
     ((and (tired-entry-p row)
           (eq (tired-entry-type row) 'symlink))
      (string-remove-suffix (tired--symlink-suffix row) cell))
     ((and (tired-entry-p row) (tired-entry-dirp row))
      (string-remove-suffix "/" cell))
     (t cell))))

(defun tired--name-region-at (row columns start end)
  "Return the region that shows the name of ROW among COLUMNS.
START and END bound the printed line of ROW.  The name column starts
at the line start, and its cell holds spaces before the name, one
pair per depth level, so the printed cell minus the name text gives
that indent.  Return nil when ROW or COLUMNS is nil, and when the
line stops before the indented name starts.  A narrow window keeps
the whole cell in the buffer and hides its tail at display time, so
END still holds the name."
  (when (and row columns)
    (let* ((cell (aref columns 0))
           (indent (- (length cell) (length (tired--row-name-cell row))))
           (from (+ start indent))
           (to (min (+ from (length (tired--name-text row))) end)))
      (when (and (<= start from) (<= from to))
        (cons from to)))))

(defun tired--name-region ()
  "Return the buffer region that shows the name of the row on this line.
The region stops before the slash that closes a directory name and
before the arrow that targets a symbolic link.  Return nil when the
line holds no row."
  (let ((row (tired--row-at-point))
        (columns (tabulated-list-get-entry)))
    (when (and row columns)
      (tired--name-region-at row columns
                             (line-beginning-position) (line-end-position)))))

(defun tired--name-component-regions (row region)
  "Return (START . END) conses for the name components of ROW in REGION.
A component ends at a slash, so the list keeps the order that a
collapsed chain prints and the first cons names the topmost
directory."
  (let ((text (tired--name-text row))
        (start (car region))
        (offset 0)
        (regions nil))
    (while (< offset (length text))
      (let* ((slash (string-search "/" text offset))
             (end (or slash (length text))))
        (when (< offset end)
          (push (cons (+ start offset) (+ start end)) regions))
        (setq offset (if slash (1+ slash) (length text)))))
    (nreverse regions)))

(defun tired--component-path (row index)
  "Return the absolute name of the chain component of ROW at INDEX.
Index 0 names the component just below the listed directory, and
the last index names the leaf of the chain."
  (declare (pure t) (side-effect-free t))
  (let* ((name (tired-entry-name row))
         (count (1+ (seq-count (lambda (char) (eq char ?/)) name)))
         (path (tired-entry-path row)))
    (dotimes (_ (- count 1 index))
      (setq path (directory-file-name (file-name-directory path))))
    path))

(defun tired--chain-name-at-point ()
  "Return (BOUNDS . PATH) for the chain component at point, or nil.
The BOUNDS cover the component text alone, and PATH names the
directory or the file that the component stands for.  Point on a
slash answers the component to its left."
  (declare (side-effect-free t))
  (when-let* ((row (tired--row-at-point))
              ((tired-entry-p row))
              ((tired-entry-collapsed row))
              (region (tired--name-region))
              (components (tired--name-component-regions row region)))
    (let ((index 0)
          (found nil))
      (dolist (component components)
        (when (and (null found)
                   (<= (car component) (point))
                   (<= (point) (cdr component)))
          (setq found index))
        (setq index (1+ index)))
      (when found
        (cons (nth found components)
              (tired--component-path row found))))))

(defun tired--name-bounds ()
  "Return the buffer region that shows the name of the row at point.
Return nil when the line holds no row, or when point leaves the
name for the size, date or mode column.  The region stops before
the arrow that shows a symbolic link target.  A collapsed row
answers the chain component under point alone, because each
component of the chain names one directory."
  (if-let* ((chain (tired--chain-name-at-point)))
      (car chain)
    (let ((region (tired--name-region)))
      (when (and region
                 (<= (car region) (point))
                 (<= (point) (cdr region)))
        region))))

(defun tired--link-region ()
  "Return the buffer region that shows the target of the link on this line.
The region covers the printed target text alone, so it starts after
the arrow and stops before the padding of the name column.  Return
nil when the line holds no entry, when the entry is no symbolic
link, or when the line prints no name cell."
  (when-let* ((row (tired--row-at-point))
              ((tired-entry-p row))
              ((eq (tired-entry-type row) 'symlink))
              (name (tired--name-region)))
    (let* ((printed (- (length (tired--symlink-suffix row))
                       (length tired--link-arrow)))
           (start (+ (cdr name) (length tired--link-arrow))))
      (cons start (min (+ start printed) (line-end-position))))))

(defun tired--link-bounds ()
  "Return the buffer region of the link target under point, or nil.
The region answers the printed target text, which a shorthand rule
may shorten, and never the name of the row."
  (when-let* ((region (tired--link-region)))
    (when (and (<= (car region) (point))
               (<= (point) (cdr region)))
      region)))

(defun tired--link-path (entry)
  "Return the absolute target path of the symbolic link ENTRY, or nil.
The recorded target stays as the link names it, so a relative
target expands against the directory that holds the link."
  (declare (pure t) (side-effect-free t))
  (when-let* ((link (tired-entry-link entry)))
    (expand-file-name link (file-name-directory (tired-entry-path entry)))))

(defun tired--filename-bounds ()
  "Return the buffer region that shows the file name at point, or nil.
A row answers the region of its name, or the region of the target
text that the arrow prints after the name of a symbolic link."
  (or (tired--name-bounds) (tired--link-bounds)))

(defun tired--filename-at-point ()
  "Return the absolute name of the row at point, or nil.
The provider reads the name column alone, so point on the size,
date or mode column yields no name here.  `thing-at-point' then
falls back to its own guess.  A section row names its file, and a
collapsed row names the chain component under point.  Point on the
target text of a symbolic link names the link target, whatever a
shorthand rule prints there."
  (if-let* ((chain (tired--chain-name-at-point)))
      (cdr chain)
    (when-let* ((row (tired--row-at-point)))
      (if (tired--link-bounds)
          (tired--link-path row)
        (when (tired--name-bounds)
          (tired--row-path row))))))

(defun tired-path-at-point ()
  "Return the absolute path that the row at point stands for.
A section row names the file that holds it, and a collapsed row names
the chain component under point.  Point on no row names the directory
that the buffer lists.  The answer covers the whole line, so point on
the size, date or mode column still names the row."
  (declare (side-effect-free t))
  (or (cdr-safe (tired--chain-name-at-point))
      (when-let* ((row (tired--row-at-point)))
        (tired--row-path row))
      tired--directory
      default-directory))

(defun tired-directory-at-point ()
  "Return the directory that the row at point stands for.
A directory row names itself, so a repository inside it wins over one
that holds it.  A file row names the directory that holds the file,
and a section row names the directory of its file.  A collapsed row
names the chain component under point.  Point on no row names the
directory that the buffer lists.  The answer ends with a slash, and a
row whose path left the disk answers the directory that holds it.
The function `tired-path-at-point' answers the file itself."
  (declare (side-effect-free t))
  (if-let* ((path (tired-path-at-point)))
      (if (file-directory-p path)
          (file-name-as-directory path)
        (file-name-directory path))
    default-directory))

(defun tired-with-directory-at-point (function)
  "Call FUNCTION with `default-directory' from the row at point.
A command that reads `default-directory' needs no argument, so a
caller wraps it here and the row at point decides the directory.
`tired-directory-at-point' names that directory."
  (declare (indent 0))
  (let ((default-directory (tired-directory-at-point)))
    (funcall function)))

(defun tired-run-at-point (command)
  "Run COMMAND in the directory that the row at point stands for.
The command reads `default-directory' through
`tired-with-directory-at-point', so a directory argument stays
optional.  The command runs interactively, so its own prompt still
reaches the user."
  (interactive "C")
  (tired-with-directory-at-point (lambda () (call-interactively command))))

;;; Selection and deletion flags

(defun tired--selected-p (entry)
  "Return non-nil when ENTRY is part of the transient selection."
  (declare (side-effect-free t))
  (and (tired-entry-p entry)
       (hash-table-p tired--selection-set)
       (gethash (tired-entry-path entry) tired--selection-set)))

(defun tired--selected-entries ()
  "Return the selected entries in display order.
An empty selection walks no row, so a command that acts on the row
at point pays nothing for the selection lookup.  A hidden selected
row joins the end of the result, because the parent tables hold it
and falling through would act on the row at point instead."
  (when tired--selection
    (let ((seen (make-hash-table :test #'equal))
          entries)
      (dolist (row (tired--display-rows nil))
        (let ((entry (car row)))
          (when (tired--selected-p entry)
            (let ((path (tired-entry-path entry)))
              (unless (gethash path seen)
                (puthash path t seen)
                (push entry entries))))))
      (dolist (pair (tired--entries-for-paths tired--selection t))
        (unless (gethash (car pair) seen)
          (puthash (car pair) t seen)
          (push (cdr pair) entries)))
      (nreverse entries))))

(defun tired--entry-size (entry)
  "Return the byte count that ENTRY adds to a total.
A file or another non-directory adds its own size.  A directory adds
the cached total of its subtree, so the sum reads no directory and
starts no walk.  The sum reads no `tired-directory-size', because
that option governs the size column alone.  A remote directory and a
directory that `tired-directory-size-exclude' names add nothing,
because no walk reads them."
  (declare (side-effect-free t))
  (cond
   ((not (tired-entry-dirp entry)) (or (tired-entry-size entry) 0))
   ((tired--size-skip-p (tired-entry-path entry) entry) 0)
   (t (or (tired--directory-total (tired-entry-path entry)) 0))))

(defun tired--entries-size (entries)
  "Return the total size of ENTRIES in bytes.
A directory adds its cached subtree total, and a remote or excluded
directory adds nothing."
  (declare (side-effect-free t))
  (let ((total 0))
    (dolist (entry entries total)
      (setq total (+ total (tired--entry-size entry))))))

(defun tired--selection-size ()
  "Return the total size of the selected entries in bytes.
Read the parent tables instead of the displayed rows, so the mode
line of a selection costs one lookup per selected path and not a
walk of the whole listing."
  (tired--entries-size
   (mapcar #'cdr (tired--entries-for-paths tired--selection t))))

(defun tired--selection-targets ()
  "Return the entries a command acts on.
The transient selection comes first, then the active region, then
the row at point.  A non-empty selection wins even when its rows
are hidden, because falling through would act on the row at point.
A section row stands for the file that holds it.  This function
changes nothing, so a menu `:active' form can call it.
`tired--targets' reads the same rows for a command."
  (if tired--selection
      (tired--selected-entries)
    (or (tired--region-entries)
        (let ((row (tired--row-at-point)))
          (cond
           ((tired-entry-p row) (list row))
           ((tired-section-p row)
            (let ((entry (tired--entry-for-path
                          (tired-section-path row))))
              (when entry (list entry)))))))))

(defun tired--targets ()
  "Return the entries a command acts on, and commit an active region.
The region joins the transient selection first, so every command
reads one source and the region needs no branch of its own.  A
non-empty selection wins over the region, and a region that holds
no entry changes nothing."
  (tired--commit-region)
  (tired--selection-targets))

(defun tired--commit-region ()
  "Turn the active region into the transient selection.
Keep a non-empty selection, because it wins over the region.  Change
nothing when the region holds no entry."
  (when (and (use-region-p) (null tired--selection))
    (let ((entries (tired--region-entries)))
      (when entries
        (tired--set-selection (mapcar #'tired-entry-path entries))
        (tired--selection-changed)))))

(defun tired--display-entry-table (&optional all-rows)
  "Return a hash table that maps each listed entry path to its entry.
A collapsed row shows the leaf of a chain, so the table of its
parent directory holds no such name.  When ALL-ROWS is non-nil,
include entries that `tired-hidden-regexps', `tired-hide-dotfiles',
the filter or the narrow snapshot hides, because a hidden row keeps
its place in the listing model."
  (let ((table (make-hash-table :test #'equal)))
    (dolist (row (tired--display-rows (not all-rows)) table)
      (let ((entry (car row)))
        (when (tired-entry-p entry)
          (puthash (tired-entry-path entry) entry table))))))

(defun tired--region-entries ()
  "Return the entries inside the active region, or nil.
Both ends join, so the row that point shows joins even when the
region ends at its line start, and a line motion grows the region
one row per step.  Read the ends from point and mark, because a
linewise evil range puts point on the row below the range, and
`tired-evil.el' gives every command that reads the region the
`:exclude-newline' property, so point lands on the newline of the
last selected row and that newline names no other row.  A section
row stands for the file that holds it, and one file joins once, so
a region over the headings of a file reaches that file alone."
  (when (use-region-p)
    (let* ((far (max (point) (or (mark t) (point))))
           (last (save-excursion (goto-char far) (line-beginning-position)))
           (table nil)
           (seen (make-hash-table :test #'equal))
           entries)
      (save-excursion
        (goto-char (region-beginning))
        (beginning-of-line)
        (while (and (not (eobp))
                    (<= (line-beginning-position) last))
          (let* ((row (tired--row-at-point))
                 (entry
                  (cond
                   ((tired-entry-p row) row)
                   ((tired-section-p row)
                    (setq table (or table (tired--display-entry-table)))
                    (let ((path (tired-section-path row)))
                      (or (gethash path table)
                          (tired--entry-for-path path)))))))
            (when (and entry
                       (not (tired--flagged-deletion-p
                             (tired-entry-path entry)))
                       (not (hash-table-contains-p (tired-entry-path entry) seen)))
              (puthash (tired-entry-path entry) t seen)
              (push entry entries)))
          (forward-line 1)))
      (nreverse entries))))

(defun tired--parent-entry-for-path (path)
  "Return the entry that the parent table of PATH holds, or nil."
  (declare (side-effect-free t))
  (let* ((directory (file-name-directory path))
         (table (tired--table directory))
         (entry (and table (gethash (file-name-nondirectory path) table))))
    (and entry (equal (tired-entry-path entry) path) entry)))

(defun tired--collapsed-entry-for-path (path)
  "Return the cached collapsed leaf entry for PATH, or nil."
  (declare (side-effect-free t))
  (when (hash-table-p tired--collapse-cache)
    (let ((key (tired--path-key path))
          found)
      (maphash
       (lambda (_directory chain)
         (unless found
           (when-let* ((leaf (tired--chain-leaf chain)))
             (when (equal (tired--path-key (tired-entry-path leaf)) key)
               (setq found leaf)))))
       tired--collapse-cache)
      found)))

(defun tired--entries-for-paths (paths &optional all-rows)
  "Return (PATH . ENTRY) conses for PATHS, in the order of PATHS.
A path that no row shows leaves the answer alone.  Read the table of
the parent directory first, because it holds every entry of that
directory whatever a filter or a narrow snapshot shows, so an
ordinary path costs one lookup.  A collapsed chain leaf has no
parent table, so one read of the displayed rows and, with ALL-ROWS,
the collapse cache answers every such path of the list.  ALL-ROWS
keeps the rows that `tired-hidden-regexps', `tired-hide-dotfiles',
the filter or the narrow snapshot hides, because a hidden row keeps
its place in the listing model."
  (let ((entries (make-hash-table :test #'equal))
        (missing nil))
    (dolist (path paths)
      (let ((entry (tired--parent-entry-for-path path)))
        (if entry
            (puthash path entry entries)
          (push path missing))))
    (when missing
      (let ((table (tired--display-entry-table all-rows)))
        (dolist (path missing)
          (when-let* ((entry (or (gethash path table)
                                 (and all-rows
                                      (tired--collapsed-entry-for-path
                                       path)))))
            (puthash path entry entries)))))
    (delq nil
          (mapcar (lambda (path)
                    (when-let* ((entry (gethash path entries)))
                      (cons path entry)))
                  paths))))

(defun tired--entry-for-path (path)
  "Return the listed entry for PATH, or nil.
Read the table of the parent directory first, because it holds every
entry of that directory whatever a filter or a narrow snapshot
shows.  A collapsed chain row shows a leaf whose levels no table
holds, so a miss reads the displayed rows."
  (or (tired--parent-entry-for-path path)
      (gethash path (tired--display-entry-table))
      (tired--collapsed-entry-for-path path)))

(defun tired--set-selection (paths)
  "Set the transient selection to PATHS and rebuild its lookup table.
A flagged path stays out, because a delayed `tired-delete' owns it."
  (setq tired--selection (seq-remove #'tired--flagged-deletion-p paths))
  (setq tired--selection-set (make-hash-table :test #'equal))
  (dolist (path tired--selection)
    (puthash path t tired--selection-set)))

(defun tired--set-narrowed (paths)
  "Set the narrowed path snapshot to PATHS and rebuild its lookup table."
  (setq tired--narrowed (copy-sequence paths))
  (setq tired--narrowed-set (make-hash-table :test #'equal))
  (dolist (path paths)
    (puthash path t tired--narrowed-set)))

(defun tired--prune-selection (selection)
  "Return SELECTION without paths that no longer exist in the listing.
A path that its parent table holds stays, whatever a filter or a
narrow snapshot shows.  A collapsed chain leaf has no parent table,
so one read of the displayed rows answers every such path of the
list.  A path that left the disk drops, because no row shows it."
  (mapcar #'car (tired--entries-for-paths selection t)))

(defun tired--apply-selection-overlays ()
  "Highlight every entry in the transient selection."
  (remove-overlays (point-min) (point-max) 'tired-selection t)
  (save-excursion
    (goto-char (point-min))
    (while (not (eobp))
      (when (tired--selected-p (tired--row-at-point))
        (let ((overlay (make-overlay (line-beginning-position)
                                     (min (point-max) (1+ (line-end-position))))))
          (overlay-put overlay 'face 'tired-selected-face)
          (overlay-put overlay 'tired-selection t)
          (overlay-put overlay 'evaporate t)))
      (forward-line 1))))

(defun tired--flagged-deletion-p (path)
  "Return non-nil when PATH waits for a delayed `tired-delete'."
  (declare (side-effect-free t))
  (and (hash-table-p tired--flagged-deletion-set)
       (gethash path tired--flagged-deletion-set)))

(defun tired--stop-delete-timer ()
  "Cancel the pending deletion countdown."
  (when (timerp tired--delete-timer)
    (cancel-timer tired--delete-timer))
  (setq tired--delete-timer nil))

(defun tired--restart-delete-timer ()
  "Start the deletion countdown again, or stop it.
The countdown runs `tired-delete-delay' seconds and removes the paths
that `tired-delete' flagged.  A nil or non-positive delay, or an empty
flag set, leaves no timer."
  (tired--stop-delete-timer)
  (when (and (numberp tired-delete-delay)
             (> tired-delete-delay 0)
             tired--flagged-deletion)
    (setq tired--delete-timer
          (run-at-time tired-delete-delay nil
                       #'tired--delete-flagged (current-buffer)))))

(defun tired--apply-flag-overlays ()
  "Highlight every entry that waits for a delayed `tired-delete'."
  (remove-overlays (point-min) (point-max) 'tired-flagged-deletion t)
  (when tired--flagged-deletion
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (let ((row (tired--row-at-point)))
          (when (and (tired-entry-p row)
                     (tired--flagged-deletion-p (tired-entry-path row)))
            (let ((overlay (make-overlay
                            (line-beginning-position)
                            (min (point-max) (1+ (line-end-position))))))
              (overlay-put overlay 'face 'tired-flagged-deletion)
              (overlay-put overlay 'tired-flagged-deletion t)
              (overlay-put overlay 'evaporate t))))
        (forward-line 1)))))

(defun tired--selection-changed ()
  "Repaint the selection and rebuild what reads it.
A command that changes `tired--selection' calls this after the
change.  `tired--set-selection' stays a state change alone, because
`tired-refresh' sets the selection and the redraw that follows paints
it.  Hold the order: the overlays read `tired--selection-set', the
countdown reads the flags and the mode line reads the region."
  (tired--apply-selection-overlays)
  (tired--restart-delete-timer)
  (tired--update-mode-line))

(defun tired--set-flags (paths)
  "Set the deletion flag set to PATHS and repaint the listing.
Drop a repeated path and keep the order of PATHS."
  (setq tired--flagged-deletion (delete-dups (copy-sequence paths)))
  (setq tired--flagged-deletion-set (make-hash-table :test #'equal))
  (dolist (path tired--flagged-deletion)
    (puthash path t tired--flagged-deletion-set))
  (tired--apply-flag-overlays)
  (tired--update-mode-line))

(defun tired--clear-flags ()
  "Drop every deletion flag, stop the countdown and unpaint the rows."
  (tired--stop-delete-timer)
  (tired--set-flags nil))

(defun tired--flag-deletion (paths)
  "Flag PATHS for the delayed deletion of `tired-delete'.
A path that the flag set does not hold yet joins it, and every path
leaves the selection, because the countdown owns a flagged row.  The
countdown always starts again from `tired-delete-delay', so each new
flag pushes the removal back."
  (unless (and (numberp tired-delete-delay)
               (> tired-delete-delay 0))
    (user-error "`tired-delete-delay' turns the delay off"))
  (let ((flags (copy-sequence tired--flagged-deletion))
        (seen (make-hash-table :test #'equal))
        (new nil))
    (dolist (path paths)
      (unless (or (tired--flagged-deletion-p path)
                  (gethash path seen))
        (puthash path t seen)
        (push path new)))
    (tired--set-flags (append flags (nreverse new))))
  (tired--set-selection tired--selection)
  (tired--selection-changed)
  (message "Flagged %d %s for deletion, %s %s"
           (length tired--flagged-deletion)
           (if (= (length tired--flagged-deletion) 1) "entry" "entries")
           tired-delete-delay
           (if (equal tired-delete-delay 1) "second" "seconds")))

(defun tired--unflag-deletion (paths)
  "Drop PATHS from the deletion flag set.
Start the countdown again while any flag remains, and stop it when
the last one leaves."
  (tired--set-flags
   (seq-remove (lambda (path) (member path paths))
               tired--flagged-deletion))
  (tired--restart-delete-timer)
  (if tired--flagged-deletion
      (message "%d %s still flagged for deletion"
               (length tired--flagged-deletion)
               (if (= (length tired--flagged-deletion) 1)
                   "entry" "entries"))
    (message "Deletion cancelled")))

(defun tired--prune-flags ()
  "Drop every flagged path that left the disk.
A path that the listing hides but that the disk still holds keeps its
flag, because the user flagged it and the countdown still owns it.  A
countdown of the remaining paths keeps its schedule, and a countdown
stops when no flag remains."
  (let ((kept (seq-filter (lambda (path)
                            (or (file-exists-p path) (file-symlink-p path)))
                          tired--flagged-deletion)))
    (unless (= (length kept) (length tired--flagged-deletion))
      (tired--set-flags kept)
      (unless kept
        (tired--stop-delete-timer)))))

(defun tired--forward-past-flags ()
  "Move point to the next row that waits for no delayed deletion.
Start below point, so a run of flagged rows takes one `tired-delete'
per row and point never stops on a row that the countdown removes.
Clamp point to the last row when every row below waits, so point
never leaves the listing."
  (forward-line 1)
  (while (and (not (eobp))
              (let ((row (tired--row-at-point)))
                (and (tired-entry-p row)
                     (tired--flagged-deletion-p (tired-entry-path row)))))
    (forward-line 1))
  (when (eobp)
    (goto-char (or (tired--last-row-position) (point-min)))))

(defun tired--clear-selection ()
  "Clear the transient selection and the active region.
Keep the deletion flags, because a file command clears the selection
as bookkeeping and the user never asked to drop a pending deletion.
Start the countdown again while a flag remains."
  (tired--set-selection nil)
  (deactivate-mark)
  (tired--selection-changed))

(defun tired--delete-flagged (buffer)
  "Remove the paths that a delayed `tired-delete' flagged.
BUFFER holds the countdown that fired.  A countdown that ends while a
minibuffer prompt is active waits for the prompt to close, so a
pending deletion never erases files while the user types.  The
function removes exactly the flagged paths and keeps the rest of the
selection."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq tired--delete-timer nil)
      (when tired--flagged-deletion
        (cond
         (tired--name-edit
          (tired--clear-flags)
          (message "Deletion cancelled: the name edit holds the buffer"))
         ((active-minibuffer-window)
          (setq tired--delete-timer
                (run-at-time tired--delete-retry-delay nil
                             #'tired--delete-flagged buffer)))
         (t
          (let ((paths (copy-sequence tired--flagged-deletion)))
            (tired--clear-flags)
            (tired-delete-flagged paths))))))))

;;; Point restore

(defun tired--goto-chain-component (row path)
  "Move point to the chain component of ROW that names PATH.
Return non-nil when ROW is a collapsed row whose chain holds PATH.
Such a row stands for every level of the chain, so a directory that
`tired-collapse-single-child' folded into the row has no line of its
own.  The row alone answers the leaf of the chain, and
`tired--component-path' says which level a component names.  The
component carries the face and the mouse help of a plain row, and
`tired-path-at-point' answers the path that PATH names."
  (when (and (tired-entry-p row)
             (tired-entry-collapsed row)
             (string-prefix-p (concat (tired--path-key path) "/")
                              (tired--path-key (tired-entry-path row))))
    (let* ((name (tired-entry-name row))
           (count (1+ (seq-count (lambda (char) (eq char ?/)) name)))
           (regions (tired--name-component-regions row (tired--name-region)))
           (index 0)
           (found nil))
      ;; The regions come from the printed cell and COUNT from the
      ;; entry name, so the guard keeps a motion safe if the two ever
      ;; disagree.
      (while (and (not found) (< index count))
        (when (equal (tired--path-key (tired--component-path row index)) path)
          (when-let* ((region (nth index regions)))
            (goto-char (car region))
            (setq found t)))
        (setq index (1+ index)))
      found)))

(defun tired--goto-path (path)
  "Move point to the line showing PATH.
Return non-nil when the listing shows PATH.  A collapsed row folds a
chain of levels into one line, so the row that shows PATH is the row
of a deeper entry when the level of PATH collapses, and point then
goes to the chain component that names PATH.  Leave point at the
first line when PATH is non-nil but not listed."
  (when path
    (let ((path (tired--path-key path))
          (found nil))
      (goto-char (point-min))
      (while (and (not found) (not (eobp)))
        (let ((row (tired--row-at-point)))
          (cond
           ((and (tired-entry-p row)
                 (equal (tired-entry-path row) path))
            (setq found t))
           ((tired--goto-chain-component row path)
            (setq found t))
           (t (forward-line 1)))))
      (unless found
        (goto-char (point-min)))
      found)))

(defun tired--reveal-path (path)
  "Move point to the line showing PATH, expanding the directories it needs.
Return non-nil when the listing shows PATH.  When
`tired--goto-path' finds no row, insert the children of every
directory between the listed directory and PATH that the listing
still keeps collapsed, reprint the listing once and try again.  A
directory that left the disk or that the read cannot open stays
collapsed, so it never signals.  A path outside the listed directory
takes no insert, and a path that the hidden rules or the filter
keeps out still holds no row, so point stays at the first line then."
  (or (tired--goto-path path)
      (let ((root (tired--path-key tired--directory))
            (path (tired--path-key path))
            (pending nil)
            (inserted nil))
        (when (string-prefix-p (file-name-as-directory root)
                               (file-name-as-directory path))
          (let ((parent (tired--path-key (file-name-directory path))))
            (while (and (not (equal parent root))
                        (string-prefix-p (file-name-as-directory root)
                                         (file-name-as-directory parent)))
              (push parent pending)
              (setq parent (tired--path-key
                            (file-name-directory parent))))))
        (dolist (directory pending)
          (unless (tired--inserted-p directory)
            (condition-case nil
                (progn (tired--insert-directory directory)
                       (setq inserted t))
              ;; `tired--insert-directory' records the level before
              ;; it reads, so a failed read leaves a flag over no
              ;; table, and the row would print no child at all.
              (error (tired--set-inserted directory nil nil)))))
        (when inserted
          (tired--redraw)
          (tired--goto-path path)))))

(defun tired--row-shown-name (row)
  "Return the name that ROW prints, or nil for a section row."
  (declare (pure t) (side-effect-free t))
  (and (tired-entry-p row) (tired-entry-name row)))

(defun tired--rows-repeat-p ()
  "Return non-nil when two printed rows can show one file.
Only an extra row prints a directory that another row reached, and it
needs a registered row function and one insert to do so."
  (declare (side-effect-free t))
  (and tired-extra-row-functions
       (hash-table-p tired--inserted)
       (> (hash-table-count tired--inserted) 0)))

(defun tired--row-rank (position)
  "Return the number of listed rows above POSITION that show its row.
Two extra rows can name one directory, and each of them prints the
children below itself, so a name and a path alone name no printed
row.  The nth row of a pair keeps its rank across a redraw, where a
line number does not: a subtree that collapses above it moves the
lines.  A listing that prints no file twice costs one table test."
  (let ((row (and (tired--rows-repeat-p) (tired--row-at position))))
    (if (null row)
        0
      (let ((key (tired--row-key row))
            (name (tired--row-shown-name row))
            (rank 0)
            (limit (save-excursion (goto-char position)
                                   (line-beginning-position))))
        (save-excursion
          (goto-char (point-min))
          (while (< (point) limit)
            (let ((here (tired--row-at-point)))
              (when (and here
                         (equal (tired--row-key here) key)
                         (equal (tired--row-shown-name here) name))
                (setq rank (1+ rank))))
            (forward-line 1)))
        rank))))

(defun tired--goto-row (row &optional rank)
  "Move point to the line that shows ROW.
Return non-nil when the listing still shows ROW.  A section matches
on its path and its line, so two sections of one file stay apart.
RANK picks one of several rows that show one file, as two extra rows
that name one directory do: 0 is the first of them.  A row that
keeps the path under another name serves as the fallback.  Leave
point at the first line when ROW is non-nil but not listed."
  (when row
    (let ((key (tired--row-key row))
          (name (tired--row-shown-name row))
          (wanted (or rank 0))
          (index 0)
          (other nil)
          (found nil))
      (goto-char (point-min))
      (while (and (not found) (not (eobp)))
        (let ((here (tired--row-at-point)))
          (cond
           ((not (equal (tired--row-key here) key))
            (forward-line 1))
           ((equal (tired--row-shown-name here) name)
            (if (= index wanted)
                (setq found t)
              (setq index (1+ index)
                    other (point))
              (forward-line 1)))
           (t
            (unless other (setq other (point)))
            (forward-line 1)))))
      (cond (found t)
            (other (goto-char other) t)
            (t (goto-char (point-min)) nil)))))

(defun tired--goto-entry (row &optional rank)
  "Move point to the line showing ROW, when it is still listed.
RANK picks one of several rows that show ROW."
  (when (or (tired-entry-p row) (tired-section-p row))
    (tired--goto-row row rank)))

(defun tired--restore-mark (row below &optional rank)
  "Put the mark back on the line of ROW, when the listing shows it.
Keep the region active, or inactive, as it was before the redraw.
BELOW says that the mark stood on the empty line below the last row,
which holds no row for the print to remember, so the mark returns to
that line instead of staying where the erase left it.  RANK picks one
of several rows that show ROW."
  (when (marker-position (mark-marker))
    (save-excursion
      (cond
       (row
        (when (tired--goto-row row rank)
          (set-marker (mark-marker) (point) (current-buffer))))
       (below
        (set-marker (mark-marker) (point-max) (current-buffer)))))))

;;; Watches and auto-revert

(defun tired--chain-paths ()
  "Return the skipped paths of every cached collapse.
A new sibling in a skipped directory breaks the chain, and a
change to a non-directory leaf changes the row, so both need their
own watch.  A directory that does not collapse skips nothing and
adds nothing.  A directory that the listing shows keeps its own
watch when the user inserts it, so the duplicates cost nothing."
  (declare (side-effect-free t))
  (let (paths)
    (when (hash-table-p tired--collapse-cache)
      (maphash (lambda (_directory result)
                 (when-let* ((leaf (tired--chain-leaf result)))
                   ;; Copy the visited list: `nconc' would splice the
                   ;; paths onto the list that the chain struct holds.
                   (setq paths (append (tired--chain-visited result) paths))
                   (unless (tired-entry-dirp leaf)
                     (push (tired-entry-path leaf) paths))))
               tired--collapse-cache))
    paths))

(defun tired--watch-paths ()
  "Return the paths that need a file notification watch.
The root directory is always watched.  Inserted directories join the
list, and so does every directory that a collapsed chain skips,
because a new sibling there breaks the collapse.  Every expanded
file joins as well, because a directory watch does not report an
edit to a file inside that directory."
  (declare (side-effect-free t))
  (tired--read-set-paths (tired--listing-read-set)))

(defun tired--listing-affected-p (paths)
  "Return non-nil when the current listing reads one of PATHS.
A listing reads its root, its inserted directories, its expanded
files and the levels of its collapsed chains.  A changed path
affects the listing when that set holds the parent directory of the
path, the path itself, or a directory below it."
  (declare (side-effect-free t))
  (let ((reads (tired--read-set-paths (tired--listing-read-set))))
    (cl-some
     (lambda (path)
       (let ((key (tired--path-key path))
             (parent (tired--path-key
                      (file-name-directory (directory-file-name path)))))
         (cl-some (lambda (read)
                    (or (equal read parent)
                        (tired--path-under-p read key)))
                  reads)))
     paths)))

(defun tired--stop-watching ()
  "Cancel the debounce timer and remove every file notification watch."
  (when (timerp tired--revert-timer)
    (cancel-timer tired--revert-timer)
    (setq tired--revert-timer nil))
  (when (timerp tired--size-timer)
    (cancel-timer tired--size-timer)
    (setq tired--size-timer nil))
  (when (hash-table-p tired--watches)
    (maphash (lambda (_directory descriptor)
               (ignore-errors (file-notify-rm-watch descriptor)))
             tired--watches))
  (setq tired--watches nil))

(defun tired--auto-revert-enabled-p ()
  "Return non-nil when the current buffer may watch its paths.
A remote directory needs `tired-auto-revert-remote' as well as
`tired-auto-revert', because every watch there costs a network
round trip and some TRAMP methods refuse one."
  (declare (side-effect-free t))
  (and tired-auto-revert
       (or tired-auto-revert-remote
           (not (file-remote-p (or tired--directory
                                   default-directory))))))

(defun tired--sync-watches ()
  "Add missing watches and remove watches for vanished paths.
A path that matches `tired-persistent-directories' takes no watch,
because no change arrives under it, so a new child reaches the
listing through `tired-refresh' alone.
One hash set of wanted paths and one hash table of live watches turn
a listing that collapses thousands of chains into a linear pass."
  (if (not (tired--auto-revert-enabled-p))
      (tired--stop-watching)
    (let* ((wanted (make-hash-table :test #'equal))
           (buffer (current-buffer))
           (watches tired--watches)
           stale)
      (dolist (directory (tired--watch-paths))
        (unless (tired--persistent-p directory)
          (puthash directory t wanted)))
      (when (hash-table-p watches)
        (maphash (lambda (directory _descriptor)
                   (unless (hash-table-contains-p directory wanted)
                     (push directory stale)))
                 watches)
        (dolist (directory stale)
          (ignore-errors
            (file-notify-rm-watch (gethash directory watches)))
          (remhash directory watches)))
      (maphash (lambda (directory _ignore)
                 (unless (and (hash-table-p watches)
                              (gethash directory watches))
                   (let* ((callback
                           (lambda (event)
                             (when (buffer-live-p buffer)
                               (with-current-buffer buffer
                                 (tired--file-changed event)))))
                          (descriptor
                           (ignore-errors
                             (file-notify-add-watch directory '(change)
                                                    callback))))
                     (when descriptor
                       (unless (hash-table-p watches)
                         (setq watches (make-hash-table :test #'equal)))
                       (puthash directory descriptor watches)))))
               wanted)
      ;; A listing without a watch keeps no table, so `tired--watches'
      ;; stays nil and a test reads ``no watch''.
      (setq tired--watches watches))))

(defun tired--schedule-revert ()
  "Schedule a refresh after `tired-auto-revert-delay' seconds."
  (unless (timerp tired--revert-timer)
    (setq tired--revert-timer
          (run-at-time tired-auto-revert-delay nil
                       #'tired--auto-revert-now (current-buffer)))))

(defun tired--auto-revert-now (buffer)
  "Refresh BUFFER after a file change.
A prompt owns the echo area, so a change that matures under one waits
for `tired--revert-retry-delay' and tries again, and no event drops.
The retry keeps one pending timer, so an event never stacks a second."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq tired--revert-timer nil)
      (when (tired--auto-revert-enabled-p)
        (if (active-minibuffer-window)
            (setq tired--revert-timer
                  (run-at-time tired--revert-retry-delay nil
                               #'tired--auto-revert-now buffer))
          (tired-refresh))))))

(defun tired--file-changed (event)
  "Handle file notification EVENT by scheduling a refresh.
Ignore Emacs lock files, because a buffer that visits a file writes
one beside it and no listing changes then.  An event without a file
name still refreshes, because a watch that stopped reports a change
that no name explains.  One
directory notification can describe several entries, so the whole
listing refreshes once."
  (let ((file (nth 2 event)))
    (unless (and file (string-prefix-p ".#" (file-name-nondirectory file)))
      (tired--schedule-revert))))

(defun tired-toggle-auto-revert ()
  "Toggle automatic refresh of the current buffer."
  (interactive)
  (setq-local tired-auto-revert (not tired-auto-revert))
  (tired--sync-watches)
  (tired--update-mode-line)
  (message "Auto-revert %s" (if (tired--auto-revert-enabled-p) "on" "off")))

;;; Redraw, refresh and motion

(defun tired--point-position (window)
  "Return the position whose row a redraw treats as the point.
The window point wins when WINDOW is not the selected window, because
the buffer point of a window that lost the selection lags behind.
One position feeds the row, the line and the name offset of the
restore, so they never describe two different points."
  (declare (side-effect-free t))
  (if (and (window-live-p window)
           (not (eq window (selected-window)))
           (eq (window-buffer window) (current-buffer)))
      (window-point window)
    (point)))

(defun tired--row-position (row &optional rank)
  "Return the buffer position of the line that shows ROW.
RANK picks one of several rows that show ROW, as two extra rows that
name one directory do.  Return nil when the listing no longer shows
ROW."
  (save-excursion
    (when (tired--goto-row row rank)
      (point))))

(defun tired--row-name-position (row offset &optional rank)
  "Return the position in the name of ROW that lies OFFSET characters in.
RANK picks one of several rows that show ROW.  Return nil when the
listing no longer shows ROW.  A point past the end of the line stops
there, so a name that a reprint shortened still holds point on its
row."
  (save-excursion
    (when (tired--goto-row row rank)
      (tired--goto-name-offset offset)
      (point))))

(defun tired--window-views ()
  "Return one view per window that shows the listing.
A view is a list of the window, the row at its point, the rank of
that row among the rows that show one file, the distance from the
name start of that row to its point, the row at its display start,
the rank of that row and the flag that says that its point stood
below the last row.  Either row is nil when its line holds no row,
and the flag names the one such line that a listing carries."
  (let (views)
    (dolist (window (get-buffer-window-list nil t))
      (let* ((position (window-point window))
             (point-row (tired--row-at position))
             (start (window-start window)))
        (push (list window
                    point-row
                    (tired--row-rank position)
                    (tired--name-offset position)
                    (tired--row-at start)
                    (tired--row-rank start)
                    (and (null point-row)
                         (tired--below-last-row-p position)))
              views)))
    (nreverse views)))

(defun tired--restore-window-views (views)
  "Put every window in VIEWS back to the view it showed before a reprint.
`tabulated-list-print' erases the buffer, and the erase collapses both
the point marker and the display start marker of each window that
shows the listing.  Point would then sit at the bottom of a window
that starts at the first line.  Set the window point first, then the
window start, so point keeps its place inside the window.  A window
whose point vanished keeps its own point.  The name offset of the
view puts point back on the column that it held inside the name,
and not on the line start.  A point that stood below the last row
comes back below it, so a listing that gained rows never puts point
on a row that the user did not choose."
  (dolist (view views)
    (let ((window (car view))
          (point-row (nth 1 view))
          (point-rank (nth 2 view))
          (point-offset (nth 3 view))
          (start-row (nth 4 view))
          (start-rank (nth 5 view))
          (point-below (nth 6 view)))
      (when (and (window-live-p window)
                 (eq (window-buffer window) (current-buffer)))
        (let ((point-position (and point-row
                                   (tired--row-name-position point-row
                                                             point-offset
                                                             point-rank)))
              (start-position (and start-row
                                   (tired--row-position start-row
                                                        start-rank))))
          (when point-below
            (setq point-position (point-max)))
          (when point-position
            (set-window-point window point-position)
            (when (and start-position (< start-position point-position))
              (set-window-start window start-position))))))))

(defun tired--redraw (&optional window)
  "Redraw the listing, unless an edit owns the buffer text.
WINDOW is the window that shows the buffer.  `tired-edit-names'
leaves `tired--name-edit' set while the name cells accept changes,
and a reprint then erases what the user typed, so the redraw draws
nothing."
  (unless tired--name-edit
    (tired--redraw-buffer window)))

(defun tired--redraw-buffer (&optional window)
  "Redraw the listing from the cached entries.
WINDOW is the window that shows the buffer, or nil for the pin in
`tired--width-window'.  Its width limits the name column.  The
redraw keeps the point and the scroll position of every window that
shows the listing, and it keeps the column of point inside the name
cell: a caller that leaves point in the middle of a name finds it
there again, so no redraw moves the cursor into the indent of a row
or back to its first character.
The redraw reads the directory size memo table alone, so it blocks
on no subtree.  `tired--size-queue' then queues the visible
directory rows and the idle queue fills the size cells."
  (setq tired--size-deferred nil)
  (let* ((window (tired--pin-width-window window))
         (_ (setq tired--name-column-window-width
                  (window-width window)))
         (point-at (tired--point-position window))
         (point-entry (tired--row-at point-at))
         (point-rank (tired--row-rank point-at))
         (point-line (line-number-at-pos point-at))
         (point-offset (tired--name-offset point-at))
         (point-below (and (null point-entry)
                           (tired--below-last-row-p point-at)))
         (mark-at (mark t))
         (mark-entry (tired--row-at mark-at))
         (mark-rank (and mark-at (tired--row-rank mark-at)))
         (mark-below (and mark-at (null mark-entry)
                          (tired--below-last-row-p mark-at)))
         (views (tired--window-views)))
    (setq tired--hidden-total (tired--count-hidden))
    (let ((tired--rows (tired--display-rows t))
          (tired--rows-ready t)
          (tired--name-cells (make-hash-table :test #'eq)))
      (setq tabulated-list-format
            (tired--format (tired--name-column-width window)))
      (tabulated-list-init-header)
      (setq tired--header-base header-line-format)
      (setq header-line-format
            (let ((title (tired--header-title)))
              (if (string-empty-p title)
                  tired--header-base
                (list (propertize title 'face 'bold)
                      "  "
                      tired--header-base))))
      (tabulated-list-print t)
      (setq tired--subtree-starts
            (tired--subtree-start-positions tired--rows))
      (setq tired--row-branches
            (vconcat (mapcar (lambda (row)
                               (gethash row tired--branch-table))
                             tired--rows)))
      (when tired--elements-queue-function
        (funcall tired--elements-queue-function))
      (tired--size-queue))
    (cond
     ((tired--goto-entry point-entry point-rank)
      (tired--goto-name-offset point-offset))
     (point-entry
      ;; The printed row is gone, and the print left point on the first
      ;; line.  Hold the line instead, so a removal of the last row
      ;; stops on the row that remains above it.
      (tired--goto-line point-line)
      (tired--goto-name-offset point-offset))
     (point-below
      ;; Point stood on the empty line that the printer closes the
      ;; listing with.  That line holds no row, so the print has no id
      ;; to remember, and it moves point to the first line.  Point goes
      ;; back below the last row: a listing that gained rows leaves it
      ;; there, on no row that the user did not choose.
      (goto-char (point-max)))
     (t
      ;; Point stood on a line that holds no row, such as the blank
      ;; line that an extra row function prints between the tree and
      ;; its group.  The print moved point to the first line, so the
      ;; line itself goes back.
      (tired--goto-line point-line)))
    (tired--restore-window-views views)
    (tired--restore-mark mark-entry mark-below mark-rank)
    (tired--apply-selection-overlays)
    (tired--apply-flag-overlays)
    (tired--sync-watches)
    (tired--update-mode-line)
    (run-hooks 'tired-after-redraw-hook)))

(defun tired--width-changed-p (window)
  "Return non-nil when WINDOW shows a listing that needs another width.
Compare the width of the window that decides the column with the
width that the last print used, so the answer costs one call.  The
size hook fires once per changed window of a frame, and it also
fires when the echo area grows, which leaves the width alone.  A
window that does not show the listing decides nothing, so it never
needs a repaint."
  (declare (side-effect-free t))
  (/= (window-width (tired--width-window window))
      (or tired--name-column-window-width 0)))

(defun tired--window-size-changed (frame)
  "Redraw Tired listings in the windows of FRAME.
A resize changes the space available to the name column.  Only a
window that decides the width repaints: a frame that holds the
listing in a window of another size keeps the column that the
pinned window asked for."
  (dolist (window (window-list frame 'nomini))
    (with-current-buffer (window-buffer window)
      (when (and (derived-mode-p 'tired-mode)
                 tired--directory
                 (tired--width-changed-p window))
        (tired--redraw window)))))

(add-hook 'window-size-change-functions #'tired--window-size-changed)

(defun tired--forget-inserted (directory &optional branch)
  "Remove DIRECTORY and its inserted descendants from the listing.
BRANCH names the printed copy to clear: nil the tree that the
listing roots, the value of `tired--extra-branch' one extra row, and
`:all' every copy.  Keep the entry table of a directory that another
copy still prints, and drop the chain results below the path, so a
stale chain adds no watch."
  (let ((base (tired--path-key directory)))
    (dolist (path (tired--forget-open 'inserted directory branch))
      (unless (tired--inserted-anywhere-p path)
        (remhash path tired--tables)))
    (tired--forget-chains base)))

(defun tired--forget-open-state (path)
  "Drop every branch's open state at or below PATH.
Remove inserted directories with their entry tables, expanded files
and folded sections for PATH and its descendants."
  (tired--forget-inserted path :all)
  (tired--forget-open 'expanded path :all)
  (tired--forget-open 'folded path :all))

(defun tired--forget-chains (directory)
  "Drop the chain results under DIRECTORY from the collapse cache."
  (when (hash-table-p tired--collapse-cache)
    (let ((prefix (file-name-as-directory
                   (tired--path-key directory)))
          stale)
      (maphash (lambda (key _result)
                 (when (string-prefix-p prefix key)
                   (push key stale)))
               tired--collapse-cache)
      (dolist (key stale)
        (remhash key tired--collapse-cache)))))

(defun tired--read-tables ()
  "Return a hash table of the entries of every directory the listing reads.
The table maps a directory to the entry table of `tired--read-entries',
and it names the shown directory and every inserted directory that
still exists.  Nothing changes in the buffer, so a refresh compares
the value with `tired--tables' before it commits a read.
A shown directory that a move or a removal took away keeps no entry
here, so the refresh prints an empty listing instead of raising
`file-missing' from a timer."
  (declare (side-effect-free t))
  (let ((tables (make-hash-table :test #'equal)))
    (dolist (directory (tired--read-set-directories
                        (tired--listing-read-set)))
      (when (file-directory-p directory)
        (when-let* ((table (tired--read-entries directory t)))
          (puthash directory table tables))))
    tables))

(defun tired--tables-equal-p (first second)
  "Return non-nil when FIRST and SECOND hold the same entries.
Both values come from `tired--read-tables'.  An entry compares by
`equal', so a changed size or modification time of one file makes
the two tables differ.  `equal' compares two hash tables by identity,
so each entry table needs a key-by-key pass."
  (declare (pure t) (side-effect-free t))
  (and (hash-table-p first)
       (hash-table-p second)
       (= (hash-table-count first) (hash-table-count second))
       (catch 'different
         (maphash (lambda (directory table)
                    (unless (tired--entry-table-equal-p
                             table (gethash directory second))
                      (throw 'different nil)))
                  first)
         t)))

(defun tired--entry-table-equal-p (first second)
  "Return non-nil when the entry tables FIRST and SECOND agree.
A nil FIRST or SECOND counts as different."
  (declare (pure t) (side-effect-free t))
  (and (hash-table-p first)
       (hash-table-p second)
       (= (hash-table-count first) (hash-table-count second))
       (catch 'different
         (maphash (lambda (name entry)
                    (unless (equal entry (gethash name second))
                      (throw 'different nil)))
                  first)
         t)))

(defun tired--invalidate-listing ()
  "Drop cached state that a fresh read of the listing invalidates.
Bump the collapse generation, drop stale size walks, prune expired
size totals, force the shown sizes and prune element counts.  A
reload or a delete commits its entry changes around this call, so
both paths share the same invalidation side effects."
  (setq tired--collapse-generation (1+ tired--collapse-generation))
  (tired--size-drop-stale tired--directory)
  (tired--size-cache-prune)
  ;; The refresh reads the disk, so a young total can hide a file that
  ;; arrived after its walk.  Keep the total on screen and queue a new
  ;; walk, so no size cell empties and no ignored face outlives the
  ;; refresh that should clear it.
  (setq tired--size-forced (float-time))
  (when tired--elements-prune-function
    (funcall tired--elements-prune-function)))

(defun tired--reload-tables (&optional tables)
  "Read the root directory and every inserted directory.
TABLES carries a value that `tired--read-tables' already returned,
so a refresh that compared the disk commits that read instead of
reading twice.  Drop inserted directories that no longer exist.
Drop expanded files that vanished.  Drop the directory size walks
that a refresh or a directory change made stale, and keep
`tired--size-cache', so the old total stays on screen until the forced
walk replaces it."
  (setq tired--tables (or tables (tired--read-tables)))
  ;; The chain results stay, and the new generation makes the next
  ;; redraw check the stamp of every directory that they walked.  A
  ;; refresh of a static directory then costs one attributes read per
  ;; level instead of a directory read.
  (tired--invalidate-listing)
  (dolist (directory (tired--open-paths 'inserted))
    (unless (gethash directory tired--tables)
      (tired--forget-inserted directory :all)))
  (dolist (path (tired--open-paths 'expanded))
    (unless (file-regular-p path)
      (tired--forget-open 'expanded path :all)
      (unless (tired--expanded-anywhere-p path)
        (when (hash-table-p tired--sections)
          (remhash path tired--sections))))))

(defun tired-refresh ()
  "Reload the listing from disk and redraw the buffer.
With `tired-refresh-keeps-an-unchanged-listing', a listing whose
directories and expanded files keep the stamp of the last read still
reads its entry tables and compares them.  A listing whose entries
match sorts no row and prints nothing again, and the size walks alone
run then."
  (interactive)
  (unless tired--directory
    (user-error "Not in a Tired buffer"))
  (cond
   ((or (not tired-refresh-keeps-an-unchanged-listing)
        (tired--listing-changed-p))
    (tired--reload-tables)
    (tired--refresh-redraw))
   (t
    ;; A stamp of a directory or of an expanded file still matches, so
    ;; the rows that a new child would touch cannot differ.  The size
    ;; and the modification time of a file inside an unchanged
    ;; directory can differ, because a write to an existing file
    ;; leaves the stamp of its directory alone.  Read the entries alone
    ;; and compare, so such a write still reaches its row.
    (let ((tables (tired--read-tables)))
      (if (tired--tables-equal-p tables tired--tables)
          (tired--refresh-keep)
        (tired--reload-tables tables)
        (tired--refresh-redraw))))))

(defun tired--refresh-redraw ()
  "Commit a read of the disk to the buffer and print the rows again."
  (tired--set-selection (tired--prune-selection tired--selection))
  (tired--set-narrowed (tired--prune-selection tired--narrowed))
  (tired--prune-flags)
  (tired--redraw)
  (setq tired--listing-stamps (tired--shown-stamps)))

(defun tired--refresh-keep ()
  "Keep the printed rows of a listing that the disk did not change."
  ;; No row changed, so keep the printed rows and let the idle
  ;; reprint show the totals that the walks store.  A changed
  ;; `tired-elements-functions' invalidates a count without a change
  ;; on the disk, and queueing the shown rows again notices that.
  (tired--size-cache-prune)
  (setq tired--size-forced (float-time))
  (when (and tired--elements-prune-function
             (funcall tired--elements-prune-function))
    ;; A cached count left the table, so queue the rows that show
    ;; one and let the idle reprint fill the cells.
    (when tired--elements-queue-function
      (funcall tired--elements-queue-function)))
  (tired--size-queue)
  (if (tired--width-changed-p (tired--width-window))
      (tired--redraw)
    (tired--update-mode-line)))

(defun tired--revert (_ignore-auto _noconfirm)
  "Revert the buffer by refreshing the listing.
IGNORE-AUTO and NOCONFIRM are accepted for `revert-buffer-function'."
  (tired-refresh))

(defun tired-up-directory ()
  "Open the parent of the current directory."
  (interactive)
  (unless tired--directory
    (user-error "Not in a Tired buffer"))
  (tired (file-name-directory (directory-file-name tired--directory))))

(defun tired--beginning-of-name ()
  "Move point to the first character of the name on the current line.
The name column starts at the line start, and its cell holds two
spaces per depth level, so skipping the spaces reaches the first
character of the name.  A line that holds no row, such as the blank
separator of a group or the empty line below the last row, keeps
point at the line start, because the printer pads its cells with
spaces that lead to no name."
  (beginning-of-line)
  (when (tired--row-at-point)
    (skip-chars-forward " "))
  (point))

(defun tired--name-offset (&optional position)
  "Return the distance from the start of the name to POSITION.
POSITION defaults to point.  The distance counts from the first
character of the name, so it skips the indent of a nested row, and
a point before that character gives a negative distance.  A line
that holds no row has no name to count from, so its distance counts
from the line start."
  (save-excursion
    (when position
      (goto-char position))
    (- (point) (tired--beginning-of-name))))

(defun tired--goto-name-offset (offset)
  "Move point OFFSET characters past the first character of the name.
Stop at the name start for a negative OFFSET, and at the line end
for an OFFSET past the line, so point never leaves its row.  A line
that holds no row has no name, so point stays at the line start."
  (let ((start (tired--beginning-of-name)))
    (goto-char (if (tired--row-at-point)
                   (max start
                        (min (+ start (or offset 0))
                             (line-end-position)))
                 start))))

(defun tired--redraw-at-name ()
  "Redraw the listing and put point at the start of the name it shows.
A view command keeps the row at point, so the cursor stays on the
name that `tired-next-line' put it on, instead of moving to the
line start of a deeply indented row.  `tired--redraw-buffer' already
keeps a name column that point holds, so this call serves a caller
that moves point into the name itself."
  (tired--redraw)
  (tired--beginning-of-name))

(defun tired--line-motion (lines)
  "Move point LINES rows and place it inside the name.
LINES is positive for a move down.  A no-edit listing puts point on
the first character of the name, past the depth indent.  A name edit
keeps the distance from that first character, so the motion never
pulls the cursor out of a name that the user edits.  The distance
stops at the line end, so point never leaves its row.  A line that
holds no row puts point at the line start."
  (if tired--name-edit
      ;; A line that holds no row holds no name to keep an offset in,
      ;; so the motion starts the name of the new row at its start.
      (let ((offset (if (tired--row-at-point)
                        (tired--name-offset)
                      0)))
        (forward-line lines)
        (tired--goto-name-offset offset))
    (forward-line lines)
    (tired--beginning-of-name)))

(defun tired-next-line (&optional arg)
  "Move point ARG lines down and put it inside the name.
ARG defaults to one line.  The `^' interactive code keeps
`shift-select-mode' working, as it does in `dired-next-line'.
The motion drops the path form of `tired-copy-name', so one key
copies a name of the new row first.  While `tired-edit-names'
holds, point keeps its offset inside the name."
  (interactive "^p")
  (tired--line-motion (or arg 1))
  (setq tired--copy-name-absolute nil))

(defun tired-previous-line (&optional arg)
  "Move point ARG lines up and put it inside the name.
ARG defaults to one line.  The `^' interactive code keeps
`shift-select-mode' working, as it does in `dired-previous-line'.
The motion drops the path form of `tired-copy-name', so one key
copies a name of the new row first.  While `tired-edit-names'
holds, point keeps its offset inside the name."
  (interactive "^p")
  (tired--line-motion (- (or arg 1)))
  (setq tired--copy-name-absolute nil))

(defun tired--last-row-position ()
  "Return the position of the last row of the listing, or nil."
  (save-excursion
    (goto-char (point-max))
    (beginning-of-line)
    (while (and (not (bobp)) (null (tired--row-at-point)))
      (forward-line -1))
    (when (tired--row-at-point)
      (point))))

(defun tired--below-last-row-p (position)
  "Return non-nil when POSITION stands on the empty line below the last row.
The printer closes every row with a newline, so the buffer of a
listing ends with an empty line, and the start of that line names no
row.  A listing without a row holds no text and no such line."
  (declare (side-effect-free t))
  (and (> (point-max) (point-min))
       (= position (point-max))))

(defun tired--goto-line (line)
  "Move point to the start of line LINE, clamped to the last row.
`tabulated-list-print' moves point to the first line when the row it
showed is gone, so a redraw puts that line back.  A listing that grew
shorter stops on its last row, and an empty listing keeps point on
the first line."
  (goto-char (point-min))
  (forward-line (1- (max 1 line)))
  (when (eobp)
    (when-let* ((last (tired--last-row-position)))
      (goto-char last))))

(defun tired-goto-last-entry (&optional count)
  "Move point to the last row of the listing.
The buffer ends with an empty line, because the printer closes the
last row with a newline, so the plain motion to the last line lands
below every row.  With COUNT above one, move to line COUNT instead,
which keeps the numeric prefix of `evil-goto-line'."
  (interactive "P")
  (if (and (integerp count) (> count 1))
      (progn
        (goto-char (point-min))
        (forward-line (1- count)))
    (let ((position (tired--last-row-position)))
      (unless position
        (user-error "The listing holds no row"))
      (goto-char position))))

(defun tired--apply-to-rows (function)
  "Run FUNCTION on every target entry, then redraw once.
FUNCTION receives one `tired-entry'.  A failure on one entry does
not stop the rest.  When every entry fails, signal the first error,
so a one-row command keeps its message.  An active region becomes
the selection, so a view command acts on a run and keeps it for the
next command.  Point stays at the start of the name that it acted on."
  (let ((entries (tired--targets)))
    (unless entries
      (user-error "No entry at point"))
    (let ((done 0)
          (failures 0)
          (first-error nil))
      (dolist (entry entries)
        (condition-case err
            (progn (funcall function entry) (setq done (1+ done)))
          (error
           (setq failures (1+ failures))
           (unless first-error (setq first-error err)))))
      (deactivate-mark)
      (tired--redraw-at-name)
      (cond
       ((zerop done)
        (signal first-error))
       ((> failures 0)
        (message "%d of %d rows skipped" failures (+ done failures))))
      done)))

(defun tired--insert-directory (directory &optional branch)
  "Insert the children of DIRECTORY below BRANCH into the listing.
Read the children and leave the redraw to the caller.  Signal a user
error when DIRECTORY is not a directory of the disk.  BRANCH names
the printed copy that shows them: nil the tree that the listing
roots, and the value of `tired--extra-branch' one extra row, so two
rows that name one directory expand on their own."
  (unless (file-directory-p directory)
    (user-error "Not a directory: %s" directory))
  (let ((key (tired--path-key directory)))
    (tired--set-inserted key t branch)
    (puthash key (tired--read-entries key) tired--tables)))

;;; Whole-tree expansion

(defun tired--row-budget (window)
  "Return the number of listing rows that fit the body of WINDOW.
Divide the body pixel height by the height of one default line, so
a `line-spacing' value and the font of the frame reach the answer.
A face that stands taller than the default face still fits fewer
rows, and `tired--printed-overflow' catches that case after the
print."
  (declare (side-effect-free t))
  (let ((height (window-body-height window t))
        (line (with-selected-frame (window-frame window)
                (default-line-height))))
    (if (and (numberp height) (numberp line) (> line 0))
        (max 0 (floor height line))
      0)))

(defun tired--trial-hidden-p (entry)
  "Return non-nil when the whole-tree fill leaves ENTRY collapsed.
Read `tired-hidden-regexps' and `tired-hide-dotfiles' alone, so
`tired-toggle-hidden' never changes which directories the fill
reads.  The row still shows, and a click still expands it."
  (declare (side-effect-free t))
  (let ((name (tired-entry-name entry)))
    (or (tired--hidden-name-p name)
        (and tired-hide-dotfiles (string-prefix-p "." name)))))

(defun tired--expandable-row-p (row branch)
  "Return non-nil when the whole-tree fill expands ROW below BRANCH.
A remote directory stays collapsed, because each level of it costs
a network round trip, and a hidden directory stays collapsed,
because its rows would take the room of the rows that the user
reads."
  (declare (side-effect-free t))
  (let ((entry (car row)))
    (and (tired--directory-entry-p entry)
         (not (tired--entry-remote-p entry))
         (not (tired--trial-hidden-p entry))
         (not (tired--inserted-p (tired-entry-path entry) branch)))))

(defun tired--insert-directory-quiet (entry branch)
  "Insert the children of directory ENTRY below BRANCH.
Return its insert key, or nil when the read fails.  A failure leaves
`tired--inserted' as it was, so the row stays collapsed and a
refresh never retries a directory that the fill could not read."
  (let ((directory (tired-entry-path entry))
        (key (tired--open-key 'inserted branch
                              (tired-entry-path entry))))
    (condition-case nil
        (progn
          (tired--insert-directory directory branch)
          key)
      (error
       (tired--forget-open-key 'inserted key)
       nil))))

(defun tired--trial-key (row branch)
  "Return the insert key that the fill uses for ROW below BRANCH."
  (declare (side-effect-free t))
  (tired--open-key 'inserted branch (tired-entry-path (car row))))

(defun tired--uninsert-directory (key)
  "Take the rows of insert KEY out of the listing again.
KEY is what `tired--trial-key' returned, so the fill undoes one
insert without a copy of the whole table."
  (let ((path (tired--forget-open-key 'inserted key)))
    (unless (tired--inserted-anywhere-p path)
      (remhash path tired--tables))))

(defun tired--listing-within-p (limit)
  "Return non-nil when the listing holds at most LIMIT rows.
Walk with LIMIT as the cap of `tired--display-rows', so the check
costs no more rows than the window holds."
  (catch 'tired--row-overflow
    (tired--display-rows t limit)
    t))

(defun tired--frontier-rows (limit &optional refused)
  "Return the expandable rows of the least printed depth, at most LIMIT.
Keep the display order, and skip a row whose insert key belongs to
REFUSED, so a directory that a read failed never returns to the
frontier.  Each answer is a (BRANCH . ROW) cons, so a caller acts on
one printed copy of a directory.  Return nil when no row expands."
  (catch 'tired--row-overflow
    (let ((rows (tired--display-rows t limit))
          (frontier nil)
          (depth nil))
      (dolist (row rows)
        (let ((branch (gethash row tired--branch-table)))
          (when (and (tired--expandable-row-p row branch)
                     (not (member (tired--trial-key row branch) refused)))
            (let ((row-depth (cdr row)))
              (cond ((null depth)
                     (setq depth row-depth)
                     (push (cons branch row) frontier))
                    ((< row-depth depth)
                     (setq depth row-depth
                           frontier (list (cons branch row))))
                    ((= row-depth depth)
                     (push (cons branch row) frontier)))))))
      (nreverse frontier))))

(defun tired--expand-by-level (limit)
  "Fill the listing one depth at a time while it holds at most LIMIT rows.
Take every expandable row of the least printed depth, then the rows
of the next depth, so no deep subtree takes the rows that its
siblings earn.  Drop the insert that passes LIMIT and keep the rows
that fit.  Return (JOURNAL . CUT).  JOURNAL holds the inserted
directory keys, most recent first.  CUT is non-nil when LIMIT
stopped the fill."
  (let ((journal nil)
        (refused nil)
        (cut nil)
        (more t))
    (while more
      (let ((rows (tired--frontier-rows limit refused)))
        (if (null rows)
            (setq more nil)
          (while (and rows more)
            (let* ((pair (pop rows))
                   (branch (car pair))
                   (row (cdr pair))
                   (key (tired--trial-key row branch)))
              (if (tired--insert-directory-quiet (car row) branch)
                  (progn
                    (push key journal)
                    (unless (tired--listing-within-p limit)
                      (tired--uninsert-directory key)
                      (setq journal (cdr journal)
                            cut t
                            more nil)))
                (push key refused)))))))
    (cons journal cut)))

(defun tired--drop-fill-tail (journal count)
  "Uninsert the newest directories of JOURNAL, at most COUNT of them.
Return the journal that remains, newest first."
  (let ((remaining journal))
    (dotimes (_ count)
      (when remaining
        (tired--uninsert-directory (car remaining))
        (setq remaining (cdr remaining))))
    remaining))

(defun tired--printed-overflow (window)
  "Return the number of rows that the printed listing overflows WINDOW by.
Measure the printed pixels against the body of WINDOW, and return
nil when the listing fits.  WINDOW must show the listing."
  (declare (side-effect-free t))
  (let ((height (window-body-height window t))
        (line (with-selected-frame (window-frame window)
                (default-line-height)))
        (pixels (cdr (window-text-pixel-size window (point-min) (point-max)))))
    (when (and (numberp height) (numberp line) (> line 0)
               (> pixels height))
      (max 1 (ceiling (- pixels height) line)))))

(defun tired--fill-and-fit (window)
  "Fill the listing of the current buffer to the body of WINDOW.
Run the level fill with the row budget, then drop inserts from the
tail while the printed listing stays taller than the body, because
a face can stand taller than the budget expects.  Return non-nil
when the listing keeps a row of the fill, and set
`tired--expand-fits-cut' for the mode line."
  (let* ((result (tired--expand-by-level (tired--row-budget window)))
         (journal (car result))
         (cut (cdr result))
         (passes 0))
    (if (null journal)
        ;; The fill kept no row, so the listing stays as it is.
        (setq tired--expand-fits-cut nil)
      (tired--redraw window)
      (let ((overflow (tired--printed-overflow window)))
        (while (and journal overflow (< passes 2))
          (setq journal (tired--drop-fill-tail journal overflow))
          (setq passes (1+ passes)
                cut t)
          (tired--redraw window)
          (setq overflow (tired--printed-overflow window)))
        (when overflow
          ;; A face still stands taller than the budget expects, so
          ;; the listing goes back to the rows that it held.
          (tired--drop-fill-tail journal (length journal))
          (setq journal nil)
          (tired--redraw window))
        (setq tired--expand-fits-cut (and cut (consp journal)))
        (when (consp journal)
          (setq tired--listing-stamps (tired--shown-stamps)))
        (tired--update-mode-line)))
    (consp journal)))

(defun tired--expand-all-in-buffer (buffer window)
  "Fill BUFFER with every subdirectory that WINDOW can hold.
Fill one depth level at a time and keep the rows that fit, so the
listing never scrolls on its own.  Leave BUFFER as it is when the
base listing already passes the body of WINDOW.  Try once per buffer
lifetime, so a collapse that the user makes later stays.  WINDOW
must show BUFFER."
  (when (and tired-expand-all-if-fits
             (buffer-live-p buffer)
             (window-live-p window)
             (eq (window-buffer window) buffer))
    (with-current-buffer buffer
      (when (and (derived-mode-p 'tired-mode)
                 (not tired--expand-fits-done))
        (setq tired--expand-fits-done t)
        (setq tired--expand-fits-pending nil)
        (let ((tables (copy-hash-table tired--tables))
              (inserted (copy-hash-table tired--inserted))
              (done nil))
          (unwind-protect
              (progn
                (tired--fill-and-fit window)
                (setq done t))
            (unless done
              ;; A quit or an error left a partial fill, so the listing
              ;; goes back to the rows that it held.
              (setq tired--tables tables)
              (setq tired--inserted inserted)
              (setq tired--expand-fits-cut nil)
              (tired--redraw window))))))))

(defun tired--expand-all-when-shown ()
  "Try the whole-tree expansion once a window shows the listing.
`tired-noselect' redraws before `display-buffer' picks a window, so
the first display finishes the attempt through a timer when no
window shows the listing yet."
  (when (and tired-expand-all-if-fits
             (not tired--expand-fits-done))
    (let ((window (car (get-buffer-window-list (current-buffer) nil t))))
      (if window
          (tired--expand-all-in-buffer (current-buffer) window)
        (setq tired--expand-fits-pending t)))))

(defun tired--schedule-expand-all (window)
  "Arrange one whole-tree attempt for WINDOW after this redisplay.
Redisplay runs the window hook that calls this function, and a
reprint must wait for that hook to return."
  (unless (timerp tired--expand-fits-timer)
    (setq tired--expand-fits-timer
          (run-at-time 0 nil #'tired--expand-all-timer
                       (current-buffer) window))))

(defun tired--expand-all-timer (buffer window)
  "Try the whole-tree expansion of BUFFER in WINDOW."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq tired--expand-fits-timer nil)
      (when (and tired--expand-fits-pending
                 (window-live-p window)
                 (eq (window-buffer window) buffer))
        (tired--expand-all-in-buffer buffer window)))))

(defun tired--cancel-expand-all-timer ()
  "Cancel the whole-tree attempt that waits for a display."
  (when (timerp tired--expand-fits-timer)
    (cancel-timer tired--expand-fits-timer)
    (setq tired--expand-fits-timer nil)))

(defun tired--apply-to-rows-per-branch (function)
  "Run FUNCTION on every target entry with the branch that prints it.
FUNCTION receives an entry and a branch.  The branch comes from the
printed row of that entry, so a command on a selection expands the
copy that the user sees: the row at point first, then the tree that
the listing roots, then the copy that prints highest.  That rule
keeps the state out of a branch that prints no row."
  (let* ((point-branch (tired--row-branch))
         (table (tired--row-branches-by-path)))
    (tired--apply-to-rows
     (lambda (entry)
       (funcall function entry
                (tired--branch-for-entry entry table point-branch))))))

(defun tired--expand-path (path &optional branch)
  "Record PATH as expanded below BRANCH, so its sections show.
Signal a user error when no handler claims PATH, or when the handler
found no section."
  (unless (tired-file-handler path)
    (user-error "No section handler for %s"
                (file-name-nondirectory path)))
  (unless (tired-file-sections path)
    (user-error "No sections in %s" (file-name-nondirectory path)))
  (tired--set-expanded path t branch))

(defun tired--collapse-path (path &optional branch)
  "Record PATH as collapsed below BRANCH, so its sections hide.
Signal a user error when PATH is not expanded there."
  (unless (tired--expanded-p path branch)
    (user-error "%s is not expanded" (file-name-nondirectory path)))
  (tired--set-expanded path nil branch))

(defun tired-insert-subdir (&optional directory)
  "Insert the children of every target directory into the listing.
DIRECTORY names one directory and skips the target read.  Inserted
children follow their parent row and indent by one level.  Inserting
an already inserted directory changes nothing.  A directory expands
below the printed copy that shows it, so two rows that name one
directory keep their own children."
  (interactive)
  (if directory
      (progn
        (tired--insert-directory directory (tired--row-branch))
        (tired--redraw-at-name))
    (tired--apply-to-rows-per-branch
     (lambda (entry branch)
       (tired--insert-directory (tired-entry-path entry) branch)))))

(defun tired-remove-subdir ()
  "Remove the inserted children of every target directory.
Every target row clears the copy that shows it."
  (interactive)
  (tired--apply-to-rows-per-branch
   (lambda (entry branch)
     (unless (and (tired--directory-entry-p entry)
                  (tired--inserted-p (tired-entry-path entry) branch))
       (user-error "No inserted directory: %s" (tired-entry-path entry)))
     (tired--forget-inserted (tired-entry-path entry) branch))))

(defun tired-expand-file (&optional path)
  "Show the sections of every target file under its row.
PATH names one file and skips the target read.  Signal a user error
when no handler claims a file, or when the handler found no section.
A file opens below the printed copy that shows it, so two rows that
name one file fold apart."
  (interactive)
  (if path
      (progn
        (tired--expand-path path (tired--row-branch))
        (tired--redraw-at-name)
        (message "Expanded %s" (file-name-nondirectory path)))
    (tired--apply-to-rows-per-branch
     (lambda (entry branch)
       (let ((path (tired-entry-path entry)))
         (tired--expand-path path branch)
         (message "Expanded %s" (file-name-nondirectory path)))))))

(defun tired-collapse-file (&optional path)
  "Hide the sections of every target file.
PATH names one file and skips the target read.  Signal a user error
when a file is not expanded."
  (interactive)
  (if path
      (progn
        (tired--collapse-path path (tired--row-branch))
        (tired--redraw-at-name))
    (tired--apply-to-rows-per-branch
     (lambda (entry branch)
       (tired--collapse-path (tired-entry-path entry) branch)))))

(defun tired--toggle-fold (section &optional branch)
  "Toggle the fold state of SECTION below BRANCH."
  (if (tired--section-folded-p section branch)
      (tired--set-folded section nil branch)
    (tired--set-folded section t branch))
  (tired--redraw-at-name))

(defun tired--row-open-kind (row)
  "Return the open-state kind of ROW, or nil.
The answer names `directory', `file' or `section' for a row that
holds an open-state key, and nil for a row that holds none."
  (declare (side-effect-free t))
  (cond
   ((tired-section-p row) 'section)
   ((tired--directory-entry-p row) 'directory)
   ((and (tired-entry-p row)
         (tired-file-handler (tired-entry-path row)))
    'file)
   (t nil)))

(defun tired--toggle-tree (entry branch)
  "Toggle the subtree of ENTRY alone below BRANCH.
A directory row inserts or removes its children.  A file row with a
section handler expands or collapses its sections.  BRANCH names the
printed copy, so a twin row keeps its own children and its own fold.
Leave the redraw to the caller."
  (let ((path (tired-entry-path entry)))
    (pcase (tired--row-open-kind entry)
      ('directory
       (if (tired--inserted-p path branch)
           (tired--forget-inserted path branch)
         (tired--insert-directory path branch)))
      ('file
       (if (tired--expanded-p path branch)
           (tired--collapse-path path branch)
         (tired--expand-path path branch)))
      (_ (user-error "No subtree at point")))))

(defun tired-toggle-subdir ()
  "Insert, expand or fold the target rows.
A directory row inserts or removes its children.  A file row with a
section handler expands or collapses its sections.  A section row at
point folds or unfolds its own children, because a fold belongs to
one section alone.  A row expands below the printed copy that shows
it, so two extra rows that name one path keep their own children and
their own folds."
  (interactive)
  (let ((row (tired--row-at-point)))
    (if (and (tired-section-p row)
             (null tired--selection)
             (not (use-region-p)))
        (tired--toggle-fold row (tired--row-branch))
      (tired--apply-to-rows-per-branch #'tired--toggle-tree))))

(defun tired--row-depth-at (position)
  "Return the printed depth of the row at POSITION, or nil.
The name cell of a row holds two spaces per depth level, so the
printed cell minus its name cell answers the depth without a tree
walk.  Return nil for a line that holds no row."
  (save-excursion
    (goto-char position)
    (let ((row (tired--row-at-point))
          (columns (tabulated-list-get-entry)))
      (when (and row columns)
        (/ (- (length (aref columns 0))
              (length (tired--row-name-cell row)))
           2)))))

(defun tired--enclosing-fold-position (depth)
  "Return the position of the nearest row above point below DEPTH.
DEPTH is the printed depth of the row at point, so the nearest row
above with a smaller depth holds the row at point.  A line that
holds no row, such as the blank line that an extra row function
prints, is skipped.  Return nil when no row above prints shallower."
  (save-excursion
    (let (found)
      (while (and (not found) (zerop (forward-line -1)))
        (let ((here (tired--row-depth-at (point))))
          (when (and here (< here depth))
            (setq found (point)))))
      found)))

(defun tired--close-fold (row branch)
  "Hide the children of ROW below BRANCH.
ROW is a directory that the listing inserted, a file that it
expanded, or a section whose children it shows.  Signal a user
error on a row that holds no open fold."
  (let ((path (and (tired-entry-p row) (tired-entry-path row))))
    (pcase (tired--row-open-kind row)
      ('section
       (unless (tired--section-folded-p row branch)
         (tired--set-folded row t branch)))
      ('directory
       (unless (tired--inserted-p path branch)
         (user-error "No inserted directory: %s" path))
       (tired--forget-inserted path branch))
      ('file
       (unless (tired--expanded-p path branch)
         (user-error "%s is not expanded"
                     (file-name-nondirectory path)))
       (tired--set-expanded path nil branch))
      (_ (user-error "No fold to close")))))

(defun tired-close-fold ()
  "Close the fold that holds the row at point and land on its row.
A fold is an inserted directory, an expanded file or an unfolded
section, and the command closes the nearest one above point.  Point
goes to the row that held it, so a second call closes the next fold
outward and repeated calls walk out of the tree.  The row at point
stays outside the fold, because `tired-toggle-subdir' closes the
fold of that row itself.  Signal a user error when point holds no
row, or when no row above holds it."
  (interactive)
  (let ((depth (tired--row-depth-at (point))))
    (unless depth
      (user-error "No row at point"))
    (let ((position (tired--enclosing-fold-position depth)))
      (unless position
        (user-error "No fold holds the row at point"))
      (let ((row (tired--row-at position))
            (branch (tired--row-branch position))
            (rank (tired--row-rank position)))
        (tired--close-fold row branch)
        (tired--redraw)
        (tired--goto-row row rank)
        (tired--beginning-of-name)))))

;;; Commands

(defun tired-bookmark-make-record ()
  "Return a bookmark record for the current Tired buffer.
The record keeps the directory and the name filter, so a jump finds
the listing as it stood.  A sort state, a fold and an inserted
subdirectory stay out, because a bookmark names a place and not a
whole view."
  (declare (side-effect-free t))
  (list (abbreviate-file-name tired--directory)
        (cons 'handler #'tired-bookmark-jump)
        (cons 'directory tired--directory)
        (cons 'tired-filter tired--filter)))

(defun tired-bookmark-jump (bookmark)
  "Jump to the Tired buffer described by BOOKMARK.
Restore the name filter that the record carries.  A record without
one, such as a bookmark that older Tired wrote, leaves the filter of
the buffer alone."
  (let ((buffer (tired (bookmark-prop-get bookmark 'directory))))
    (when (assq 'tired-filter bookmark)
      (with-current-buffer buffer
        (tired--apply-filter (bookmark-prop-get bookmark 'tired-filter))))
    buffer))

(defun tired--toggle-selection (paths)
  "Toggle the membership of every path in PATHS in the selection.
An unselected path joins the selection and a selected path leaves
it.  Update the overlays and the mode line afterwards."
  (let ((toggled (make-hash-table :test #'equal))
        selection)
    (dolist (path paths)
      (unless (tired--flagged-deletion-p path)
        (puthash path t toggled)))
    (dolist (path tired--selection)
      (unless (hash-table-contains-p path toggled)
        (push path selection)))
    (maphash (lambda (path _ignore)
               (unless (and (hash-table-p tired--selection-set)
                            (gethash path tired--selection-set))
                 (push path selection)))
             toggled)
    (tired--set-selection selection))
  (tired--selection-changed))

(defun tired-select-toggle ()
  "Toggle the entry at point in the selection.
Signal a user error on a section row, because a section stands for
its file and a file row already covers that file.  On a row that
waits for a delayed `tired-delete', the command drops the flag
instead of selecting the row, so the countdown never owns a selected
path."
  (interactive)
  (let ((entry (tired--row-at-point)))
    (cond
     ((tired-section-p entry)
      (user-error "A section row is not selectable"))
     ((not (tired-entry-p entry))
      (user-error "No entry at point")))
    (let ((path (tired-entry-path entry)))
      (if (tired--flagged-deletion-p path)
          (tired--unflag-deletion (list path))
        (tired--toggle-selection (list path))))))

(defun tired-select-toggle-next ()
  "Toggle the selection at point, then move to the next line."
  (interactive)
  (tired-select-toggle)
  (forward-line 1))

(defun tired-select-none-at-point ()
  "Remove the entry at point from the selection, then move down.
A row that waits for a delayed `tired-delete' loses its flag instead,
so the command unmarks a row in both sets, the way `dired-unmark'
does.  A row that the selection does not hold costs nothing but the
move.  Signal a user error on a section row, because a section stands
for its file and a file row already covers that file."
  (interactive)
  (let ((entry (tired--row-at-point)))
    (cond
     ((tired-section-p entry)
      (user-error "A section row is not selectable"))
     ((not (tired-entry-p entry))
      (user-error "No entry at point")))
    (let ((path (tired-entry-path entry)))
      (cond
       ((tired--flagged-deletion-p path)
        (tired--unflag-deletion (list path)))
       ((tired--selected-p entry)
        (tired--set-selection
         (seq-remove (lambda (selected) (equal selected path))
                     tired--selection))
        (tired--selection-changed)))))
  (forward-line 1))

(defun tired-select-all ()
  "Toggle the selection of every visible entry.
An unselected entry joins the selection and a selected entry leaves
it.  A selected entry that the listing hides stays selected."
  (interactive)
  (tired--toggle-selection
   (mapcar #'tired-entry-path (tired--visible-entries))))

(defun tired-select-extension ()
  "Add every visible file that shares the extension of point.
An extensionless name and a dotfile name share one empty key, so a
name that holds no dot still finds its own group.  A directory
stays out.  A section row stands for the file that holds it.  The
command adds to the selection, so a second extension joins the
first.  Point stays on the row that started the command."
  (interactive)
  (let* ((row (tired--row-at-point))
         (path (cond ((tired-entry-p row) (tired-entry-path row))
                     ((tired-section-p row) (tired-section-path row))
                     (t (user-error "No entry at point"))))
         (extension (or (file-name-extension path) ""))
         (paths (copy-sequence tired--selection))
         (seen (make-hash-table :test #'equal)))
    (dolist (selected paths)
      (puthash selected t seen))
    (dolist (entry (tired--visible-entries))
      (let ((candidate (tired-entry-path entry)))
        (when (and (not (tired--directory-entry-p entry))
                   (equal (or (file-name-extension candidate) "")
                          extension)
                   (not (tired--flagged-deletion-p candidate))
                   (not (hash-table-contains-p candidate seen)))
          (puthash candidate t seen)
          (push candidate paths))))
    (save-excursion
      (tired--set-selection paths)
      (tired--selection-changed))))

(defun tired-select-none ()
  "Clear the transient selection, the active region and every flag.
Both sources feed one target list, so a clear drops both.  A row
that waits for a delayed `tired-delete' loses its flag too, and the
countdown stops when the last row leaves the flag set."
  (interactive)
  (tired--clear-flags)
  (tired--clear-selection))

(defun tired-select-invert ()
  "Invert the selection over the visible entries.
Selected entries outside the visible listing drop out."
  (interactive)
  (tired--set-selection
   (mapcar #'tired-entry-path
           (seq-remove (lambda (entry)
                         (or (tired--selected-p entry)
                             (tired--flagged-deletion-p
                              (tired-entry-path entry))))
                       (tired--visible-entries))))
  (tired--selection-changed))

(defun tired--narrow-ancestors (paths)
  "Return PATHS plus the directories needed to reach them."
  (declare (side-effect-free t))
  (let ((root (tired--path-key tired--directory))
        (result (copy-sequence paths)))
    (dolist (path paths)
      (let ((directory (file-name-directory path)))
        (while (and directory
                    (> (length directory) (length root))
                    (string-prefix-p root directory))
          (push (directory-file-name directory) result)
          (setq directory
                (file-name-directory (directory-file-name directory))))))
    (delete-dups result)))

(defun tired-narrow-to-selection ()
  "Show only the selected entries and the directories that contain them.
An active region joins the selection first."
  (interactive)
  (tired--commit-region)
  (unless tired--selection
    (user-error "No selection"))
  (tired--set-narrowed
   (tired--narrow-ancestors
    (append tired--selection tired--flagged-deletion)))
  (tired--redraw))

(defun tired-widen ()
  "Show the whole listing again."
  (interactive)
  (tired--set-narrowed nil)
  (tired--redraw))

(defun tired-toggle-narrow ()
  "Narrow the listing to the selection, or widen it."
  (interactive)
  (if tired--narrowed
      (tired-widen)
    (tired-narrow-to-selection)))

(defun tired--sort-state-parts (state)
  "Return the `(KEY . FLIP)' pair that sort STATE stands for."
  (declare (pure t) (side-effect-free t))
  (pcase state
    ('name-asc (cons 'name nil))
    ('name-desc (cons 'name t))
    ('size-asc (cons 'size nil))
    ('size-desc (cons 'size t))
    ('modified-asc (cons 'modified nil))
    ('modified-desc (cons 'modified t))
    ('elements-asc (cons 'elements nil))
    ('elements-desc (cons 'elements t))
    ('mode-asc (cons 'mode nil))
    ('mode-desc (cons 'mode t))
    (_ (error "Unknown sort state: %S" state))))

(defun tired--sort-state ()
  "Return the sort state of the listing, or nil.
The value stays nil when `tired-sort-states' leaves out the
current column or the current direction."
  (declare (side-effect-free t))
  (let ((parts (cons tired--sort-key (and tired--sort-flip t))))
    (seq-find (lambda (state)
                (equal (tired--sort-state-parts state) parts))
              tired-sort-states)))

(defun tired--sort-step (step)
  "Move STEP places along `tired-sort-states' and apply that state.
A negative STEP moves back, and the walk wraps around.  A current
state that the list leaves out gives way to the first state when
STEP is positive and to the last state when it is negative."
  (let ((states tired-sort-states))
    (unless states
      (user-error "No sort state to cycle"))
    (let* ((current (tired--sort-state))
           (start (cond (current (seq-position states current))
                        ((< step 0) 0)
                        (t -1)))
           (state (nth (mod (+ start step) (length states)) states))
           (parts (tired--sort-state-parts state)))
      (setq tired--sort-key (car parts)
            tired--sort-flip (cdr parts))
      (tired--redraw))))

(defun tired--sort-select (index)
  "Apply the sort state at INDEX in `tired-sort-states'.
INDEX counts from one, and a value outside the list signals a
user error."
  (let ((states tired-sort-states))
    (unless states
      (user-error "No sort state to cycle"))
    (unless (and (integerp index) (< 0 index) (<= index (length states)))
      (user-error "Sort state %s is outside `tired-sort-states'" index))
    (let ((parts (tired--sort-state-parts (nth (1- index) states))))
      (setq tired--sort-key (car parts)
            tired--sort-flip (cdr parts))
      (tired--redraw))))

(defun tired--sort-by-column (column &optional reverse)
  "Sort the listing by COLUMN.
COLUMN is one of `name', `size', `modified', `elements' or `mode'.
Selecting the current column again flips the direction.  With
REVERSE, start with the opposite direction."
  (if (eq column tired--sort-key)
      (setq tired--sort-flip (not tired--sort-flip))
    (setq tired--sort-key column
          tired--sort-flip (and reverse t)))
  (tired--redraw))

(defun tired-sort (&optional argument)
  "Cycle the listing through the sort states of `tired-sort-states'.
With no ARGUMENT, select the state that follows the current one,
so the command cycles forward.  A positive ARGUMENT selects that
position in the list, where one names the first state.  A negative
ARGUMENT moves back that many states.  The walk wraps around at
both ends of the list, a column that the list leaves out gives way
to the first state forward and to the last state back, and a
position outside the list signals a user error."
  (interactive "P")
  (let ((step (and argument (prefix-numeric-value argument))))
    (cond ((null step) (tired--sort-step 1))
          ((< step 0) (tired--sort-step step))
          (t (tired--sort-select step)))))

(defun tired-sort-backward ()
  "Cycle the listing through `tired-sort-states' in reverse.
The command selects the state before the current one, so it takes
back one move of `tired-sort'.  The walk wraps around at both
ends, and a column that the list leaves out gives way to the last
state."
  (interactive)
  (tired--sort-step -1))

(defun tired--filter-cancel-timer ()
  "Cancel a pending filter redraw, if one waits."
  (when (timerp tired--filter-timer)
    (cancel-timer tired--filter-timer)
    (setq tired--filter-timer nil)))

(defun tired--filter-flush (filter)
  "Cancel a pending filter redraw and apply FILTER at once.
The exit and the quit path call this, because the user expects the
final text to reach the listing without the delay."
  (tired--filter-cancel-timer)
  (tired--apply-filter filter))

(defun tired--apply-filter (filter)
  "Set `tired--filter' to FILTER and redraw the listing.
An empty FILTER removes the current filter.  A pending delayed
redraw goes away, because this call supersedes it."
  (tired--filter-cancel-timer)
  (setq tired--filter (unless (or (null filter) (string-empty-p filter)) filter))
  (tired--redraw))

(defun tired--filter-changed (origin)
  "Apply the current minibuffer text as the filter of ORIGIN.
Delay the redraw by `tired-filter-delay', so a typed word costs one
redraw.  A zero delay applies the text at once.  Read the minibuffer
before the switch, because `minibuffer-contents' returns the text of
the current buffer when that buffer is not a minibuffer."
  (let ((text (minibuffer-contents)))
    (with-current-buffer origin
      (tired--filter-cancel-timer)
      (if (or (null tired-filter-delay) (<= tired-filter-delay 0))
          (tired--apply-filter text)
        (setq tired--filter-timer
              (run-with-idle-timer
               tired-filter-delay nil
               (lambda (buffer filter)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (setq tired--filter-timer nil)
                     (tired--apply-filter filter))))
               origin text))))))

(defun tired--filter-quit-on-command ()
  "Clear the name filter when the next command counts as a quit.
`tired-mode' runs this from `pre-command-hook'.  The hook reads
`this-command' and never the pressed key, so `keyboard-quit' from its
own key, from `M-x' and from a user binding reaches this function
alike, and `tired-filter-quit-commands' adds the evil quit command.
A listing without a filter pays one variable read per command and no
redraw.

The clear keeps its own guard: a signal inside a command hook
removes that function from the buffer, and the command that follows
still quits.  A `quit' arriving during the redraw would remove it the
same way, so the guard catches both."
  (when (and tired--filter (memq this-command tired-filter-quit-commands))
    (condition-case nil
        (tired--apply-filter nil)
      (quit nil)
      (error nil))))

(defun tired-filter ()
  "Narrow the listing while typing a filter.
A change updates the listing after `tired-filter-delay'.
\[exit-minibuffer] keeps the filter and applies the typed text at
once, \[keyboard-quit] restores the previous one.  An empty filter
removes it.  A later quit command clears the kept filter, because
`tired--filter-quit-on-command' reads `this-command' in
`pre-command-hook' and `tired-filter-quit-commands' names those
commands."
  (interactive)
  (unless tired--directory
    (user-error "Not in a Tired buffer"))
  (let ((origin (current-buffer))
        (original tired--filter)
        (start (tired--row-at-point)))
    (condition-case nil
        (let ((result
               (minibuffer-with-setup-hook
                   (lambda ()
                     (add-hook 'after-change-functions
                               (lambda (&rest _)
                                 (tired--filter-changed origin))
                               nil t))
                 (read-string "Filter: " original))))
          (with-current-buffer origin
            (tired--filter-flush result)))
      (quit
       (with-current-buffer origin
         (tired--filter-flush original)
         (tired--goto-entry start))))))

(defun tired-clear-filter ()
  "Remove the name filter."
  (interactive)
  (tired--apply-filter nil))

(defun tired-toggle-dotfiles ()
  "Toggle the display of entries whose name starts with a dot."
  (interactive)
  (setq tired--hide-dotfiles (not tired--hide-dotfiles))
  ;; A dotfile link ends a chain, so the cached chains follow the toggle.
  (setq tired--collapse-cache (make-hash-table :test #'equal))
  (tired--redraw))

(defun tired-toggle-hidden ()
  "Toggle the display of entries that `tired-hidden-regexps' hides."
  (interactive)
  (setq tired--show-hidden (not tired--show-hidden))
  ;; A hidden link ends a chain, so the cached chains follow the toggle.
  (setq tired--collapse-cache (make-hash-table :test #'equal))
  (tired--redraw))

(defun tired-toggle-collapse ()
  "Toggle collapsing of single-entry directory chains in this buffer."
  (interactive)
  (setq-local tired-collapse-single-child
              (not tired-collapse-single-child))
  (setq tired--collapse-cache (make-hash-table :test #'equal))
  (tired--redraw)
  (message "Single-child collapse %s"
           (if tired-collapse-single-child "on" "off")))

(defun tired--copy-name-value (entry)
  "Return the name of ENTRY that `tired-copy-name' copies.
A full path takes the abbreviation of `abbreviate-file-name', so a
path under the home directory starts with a tilde."
  (declare (side-effect-free t))
  (if tired--copy-name-absolute
      (abbreviate-file-name (tired-entry-path entry))
    (tired-entry-name entry)))

(defun tired-copy-name ()
  "Copy the names of the targets to the kill ring.
One call copies the name of each target, and the next call copies
the full path with the home directory abbreviated.  A third call
copies the name again."
  (interactive)
  (tired--copy-targets #'tired--copy-name-value
                       (if tired--copy-name-absolute "path" "name"))
  (setq tired--copy-name-absolute (not tired--copy-name-absolute)))

(defun tired--copy-targets (function description)
  "Copy the result of FUNCTION for each target entry to the kill ring.
FUNCTION receives one entry.  DESCRIPTION names the copied form in
the echo area."
  (let ((targets (tired--targets)))
    (unless targets
      (user-error "No entry at point"))
    (kill-new (mapconcat function targets "\n"))
    (deactivate-mark)
    (message "Copied %d %s%s"
             (length targets)
             description
             (if (= (length targets) 1) "" "s"))))

(defun tired-copy-path ()
  "Copy the full paths of the targets to the kill ring."
  (interactive)
  (tired--copy-targets #'tired-entry-path "path"))

(defun tired-copy-relative-path ()
  "Copy target paths relative to the shown directory."
  (interactive)
  (let ((directory tired--directory))
    (tired--copy-targets
     (lambda (entry)
       (file-relative-name (tired-entry-path entry) directory))
     "relative path")))

(defun tired--project-root ()
  "Return the project root of the shown directory.
Signal a user error when no project contains it."
  (let ((project (project-current nil tired--directory)))
    (unless project
      (user-error "No project at %s" tired--directory))
    (project-root project)))

(defun tired-copy-project-path ()
  "Copy target paths relative to the project root."
  (interactive)
  (let ((root (tired--project-root)))
    (tired--copy-targets
     (lambda (entry)
       (file-relative-name (tired-entry-path entry) root))
     "project path")))

(defun tired--visit-section (section &optional other-window)
  "Visit the file of SECTION at its line and column.
Show it in another window when OTHER-WINDOW is non-nil.  Return the
visited buffer."
  (let* ((path (tired-section-path section))
         (buffer (if other-window
                     (find-file-other-window path)
                   (find-file path))))
    (with-current-buffer buffer
      (goto-char (point-min))
      (forward-line (max 0 (1- (tired-section-line section))))
      (when (tired-section-column section)
        (move-to-column (tired-section-column section)))
      (recenter))
    buffer))

(defun tired--open-section (section &optional other-window)
  "Visit the target of SECTION, in another window when requested.
A section without an action opens its file at the section line and
column.  An action is a function, or a cons of a function and extra
arguments.  The function receives SECTION, then the extra arguments,
then OTHER-WINDOW."
  (let ((action (tired-section-action section)))
    (cond
     ((null action)
      (tired--visit-section section other-window))
     ((consp action)
      (apply (car action) section
             (append (cdr action) (list other-window))))
     (t (funcall action section other-window)))))

(defun tired--open-entry (entry &optional other-window)
  "Visit ENTRY, in another window when OTHER-WINDOW is non-nil.
A section visits its own target.  Directories, including symlinks to
directories, open in a Tired buffer.  All other entry types open
with `find-file'."
  (if (tired-section-p entry)
      (tired--open-section entry other-window)
    (let ((path (tired-entry-path entry)))
      (if (file-directory-p path)
          (if other-window (tired-other-window path) (tired path))
        (if other-window
            (find-file-other-window path)
          (find-file path))))))

(defun tired-find-file (&optional other-window)
  "Visit the target entries.
Visit every target in another window when OTHER-WINDOW is non-nil.
Without a selection or an active region, the row at point is the
target, so a section row visits its own file position.  The
selection is cleared afterwards."
  (interactive "P")
  (let* ((row (tired--row-at-point))
         (section-p (and (tired-section-p row)
                         (null tired--selection)
                         (not (use-region-p))))
         (targets (unless section-p (tired--targets)))
         (origin (current-buffer)))
    (cond
     (section-p (tired--open-entry row other-window))
     (targets
      (dolist (entry targets)
        (tired--open-entry entry other-window)))
     (t (user-error "No entry at point")))
    (when (buffer-live-p origin)
      (with-current-buffer origin
        (tired--clear-selection)))))

(defun tired--open-entry-literally (entry)
  "Visit ENTRY without decoding or format conversion.
A section visits the file that holds it, and a directory opens a
Tired buffer, because the function `find-file-literally' reads a
file alone."
  (let ((path (if (tired-section-p entry)
                  (tired-section-path entry)
                (tired-entry-path entry))))
    (if (file-directory-p path)
        (tired path)
      (find-file-literally path))))

(defun tired-find-file-literally ()
  "Visit the target entries literally.
Read every file with the function `find-file-literally', so Emacs
decodes no text and converts no line ending.  Act on the selection,
then on the active region, then on the row at point.  A directory
target opens a Tired buffer, because that function reads a file
alone.  The selection is cleared afterwards."
  (interactive)
  (let* ((row (tired--row-at-point))
         (targets (or (tired--targets)
                      (cond ((tired-entry-p row) (list row))
                            ((tired-section-p row) (list row)))))
         (origin (current-buffer)))
    (unless targets
      (user-error "No entry at point"))
    (dolist (entry targets)
      (tired--open-entry-literally entry))
    (when (buffer-live-p origin)
      (with-current-buffer origin
        (tired--clear-selection)))))

(defun tired-find-file-other-window ()
  "Visit the target entries in another window.
A directory opens through `switch-to-buffer-other-window', so the
user options `split-height-threshold' and `split-width-threshold'
decide the direction of a split, as they do for
`dired-find-file-other-window'."
  (interactive)
  (tired-find-file t))

(defun tired--click-row (event)
  "Return the row under the mouse click EVENT, or nil.
The click may land in a window that shows another listing, so read
the row from the buffer of that window.  A click below the last row
returns nil."
  (let* ((position (event-start event))
         (window (posn-window position))
         (point (posn-point position)))
    (when (and (window-live-p window)
               (integer-or-marker-p point))
      (with-current-buffer (window-buffer window)
        (when (and (>= point (point-min))
                   (<= point (point-max)))
          (tired--row-at point))))))

(defun tired-mouse-find-file-other-window (event)
  "Visit the entry under the mouse click EVENT in another window.
Read the row under the pointer, not the selection, so one click
opens one entry and the selection stays.  A section row visits its
own file position and a directory row opens a Tired buffer."
  (interactive "e")
  (let ((row (tired--click-row event)))
    (unless row
      (user-error "No entry under the mouse"))
    (mouse-set-point event)
    (tired--open-entry row t)))

(defun tired-mouse-toggle (event)
  "Toggle the row under the mouse double click EVENT.
A directory row inserts or removes its children, a file row with a
handler expands or collapses its sections, and a section row folds
or unfolds its children.  Move point to the row first, so the next
key command acts on it.  A double click makes no region, so drop the
one that the click started."
  (interactive "e")
  (unless (tired--click-row event)
    (user-error "No entry under the mouse"))
  (mouse-set-point event)
  (deactivate-mark)
  (tired-toggle-subdir))

(defun tired--click-selects-row (&rest _)
  "Return nil, so a click moves point and follows no link.
`tabulated-list-mode' binds `follow-link' to `mouse-face', and that
binding turns a click on a marked row into a click on its other
binding.  The name cell of a row carries `mouse-face', so the pointer
highlights a name, and this predicate keeps that highlight from
turning a click into a link.  A Tired row needs one click to move
point, a second click to toggle the row and a drag to make a region,
so no click opens an entry.  The middle button opens a row instead."
  (declare (pure t) (side-effect-free t))
  nil)

(defun tired-browse-url-of-file (&optional secondary)
  "Ask a WWW browser to display the target files.
Use `browse-url-secondary-browser-function' instead of
`browse-url-browser-function' when SECONDARY is non-nil.  Act on
the selection, then on the active region, then on the row at
point.  A section row browses the file that holds it.  A directory
target reaches the browser as a file URL, the way
`browse-url-of-dired-file' does.  Like that command, this one
binds `browse-url-default-handlers' to nil, so no Emacs handler
takes the file back from the browser."
  (interactive "P")
  (let ((targets (tired--targets)))
    (unless targets
      (user-error "No entry at point"))
    (let ((browse-url-browser-function
           (if secondary
               browse-url-secondary-browser-function
             browse-url-browser-function))
          (browse-url-default-handlers nil))
      (dolist (entry targets)
        (browse-url-of-file (tired-entry-path entry))))
    (deactivate-mark)))

(defun tired--context-command (position command)
  "Return a command that runs at POSITION and calls COMMAND.
A context menu click does not move point, so the command moves
there first and then reads the row at point."
  (declare (pure t) (side-effect-free t))
  (lambda ()
    (interactive)
    (when (integer-or-marker-p position)
      (goto-char (min position (point-max))))
    (call-interactively command)))

(defun tired-context-menu (menu click)
  "Populate MENU with the Tired commands for CLICK.
A click on a row adds the commands that act on that row, and the
listing commands follow.  A click below the last row adds nothing,
so the plain Emacs menu stays.  `tired-mode' puts this function
into `context-menu-functions' locally."
  (let ((row (tired--click-row click)))
    (when (and row (derived-mode-p 'tired-mode))
      (let* ((start (event-start click))
             (position (posn-point start))
             (entry (tired-entry-p row))
             (command (lambda (function)
                        (tired--context-command position function))))
        (define-key-after menu [tired-visit]
          (list 'menu-item "Visit" (funcall command #'tired-find-file)))
        (define-key-after menu [tired-visit-other-window]
          (list 'menu-item "Visit in Other Window"
                (funcall command #'tired-find-file-other-window)))
        (define-key-after menu [tired-magit-status]
          (list 'menu-item "Magit Status"
                (funcall command #'tired-magit-status)))
        (define-key-after menu [tired-separator] menu-bar-separator)
        (when (tired--directory-entry-p row)
          (define-key-after menu [tired-insert-subdir]
            (list 'menu-item "Insert Children"
                  (funcall command #'tired-insert-subdir)))
          (define-key-after menu [tired-toggle-subdir]
            (list 'menu-item "Toggle Subtree"
                  (funcall command #'tired-toggle-subdir))))
        (when (and entry (tired-file-handler (tired-entry-path row)))
          (define-key-after menu [tired-expand-file]
            (list 'menu-item "Expand Sections"
                  (funcall command #'tired-toggle-subdir))))
        (when entry
          (define-key-after menu [tired-rename]
            (list 'menu-item "Rename" (funcall command #'tired-rename)))
          (define-key-after menu [tired-copy-name]
            (list 'menu-item "Copy Name"
                  (funcall command #'tired-copy-name))))
        (define-key-after menu [tired-copy-here]
          (list 'menu-item "Copy Here" (funcall command #'tired-copy)))
        (define-key-after menu [tired-move]
          (list 'menu-item "Move" (funcall command #'tired-move)))
        (define-key-after menu [tired-delete]
          (list 'menu-item "Delete" (funcall command #'tired-delete)))
        (define-key-after menu [tired-delete-now]
          (list 'menu-item "Delete at Once"
                (funcall command #'tired-delete-now)))
        (define-key-after menu [tired-separator-2] menu-bar-separator)
        (define-key-after menu [tired-refresh]
          '(menu-item "Refresh" tired-refresh))))
    menu))

(declare-function tired-export-csv "tired-export" ())
(declare-function tired-export-json "tired-export" ())
(declare-function tired-export-text "tired-export" ())

;;; Mode, key map and menu

(defvar-keymap tired-mode-map
  :doc "Local keymap for `tired-mode' buffers."
  :parent tabulated-list-mode-map
  ;; The mouse reads the row under the pointer, so a click still moves
  ;; point and a drag still makes a region.
  "<mouse-2>" #'tired-mouse-find-file-other-window
  "<double-mouse-1>" #'tired-mouse-toggle
  "<follow-link>" #'tired--click-selects-row
  "RET" #'tired-find-file
  "o" #'tired-find-file-other-window
  "^" #'tired-up-directory
  "n" #'tired-next-line
  "p" #'tired-previous-line
  "g" #'tired-refresh
  "M-i" #'tired-remove-subdir
  "TAB" #'tired-toggle-subdir
  "j" #'tired-find-file
  "J" #'tired-find-file-other-window
  "M-f" #'tired-find-file-literally
  "s" #'tired-sort
  "S" #'tired-sort-backward
  ">" #'tired-sort
  "SPC" #'tired-select-toggle-next
  "M-SPC" #'tired-select-toggle
  "S-SPC" #'tired-select-toggle
  "t" #'tired-select-all
  "%" #'tired-select-extension
  "u" #'tired-select-none-at-point
  "U" #'tired-select-none
  "~" #'tired-toggle-hidden
  "N" #'tired-toggle-narrow
  "A" #'tired-toggle-auto-revert
  "C" #'tired-toggle-collapse
  "f" #'tired-filter
  "F" #'tired-clear-filter
  "." #'tired-toggle-dotfiles
  "y" #'tired-copy-name
  "w" #'tired-copy-path
  "W" #'tired-copy-relative-path
  "P" #'tired-copy-project-path
  "c" #'tired-copy
  "m" #'tired-move
  "R" #'tired-rename
  "D" #'tired-delete
  "<undo>" #'tired-undo
  "<redo>" #'tired-redo
  "!" #'tired-do-shell-command
  "+" #'tired-mkdir
  "M-t" #'tired-touch
  "q" #'quit-window
  "<remap> <dired-jump>" #'tired-jump
  "<remap> <end-of-buffer>" #'tired-goto-last-entry
  "<remap> <csv-mode>" #'tired-export-csv
  "<remap> <text-mode>" #'tired-export-text
  "<remap> <js-json-mode>" #'tired-export-json)

(easy-menu-define tired-mode-menu tired-mode-map
  "Menu for `tired-mode'.
The menu names the commands that a new user cannot guess from the
key map.  Each entry tests the listing when the menu opens, so a
command that needs an entry stays insensitive on an empty row."
  '("Tired"
    ["Visit" tired-find-file
     :active (tired--row-at-point)
     :help "Visit the entry at point, or every selected file"]
    ["Visit in other window" tired-find-file-other-window
     :active (tired--row-at-point)]
    ["Magit status" tired-magit-status
     :help "Show the Magit status of the directory at point"]
    ["Up" tired-up-directory]
    "--"
    ["Insert subdirectory" tired-insert-subdir
     :active (tired--directory-entry-p (tired--row-at-point))
     :help "Show the children of the directory at point"]
    ["Remove subdirectory" tired-remove-subdir
     :active (tired--directory-entry-p (tired--row-at-point))]
    ["Toggle subtree" tired-toggle-subdir
     :active (tired--directory-entry-p (tired--row-at-point))]
    ["Close enclosing fold" tired-close-fold
     :active (tired--row-at-point)
     :help "Hide the fold that holds point and land on its row"]
    ["Expand file" tired-expand-file
     :active (tired--row-at-point)
     :help "Show the sections that a handler extracts"]
    ["Collapse file" tired-collapse-file]
    ("Filter"
     ["Set filter" tired-filter
      :help "Narrow the listing while typing"]
     ["Clear filter" tired-clear-filter
      :active tired--filter]
     ["Show dotfiles" tired-toggle-dotfiles
      :style toggle :selected (not tired--hide-dotfiles)]
     ["Show hidden" tired-toggle-hidden
      :style toggle :selected tired--show-hidden])
    ("Select"
     ["Toggle" tired-select-toggle
      :active (tired--row-at-point)]
     ["Toggle and move down" tired-select-toggle-next
      :active (tired--row-at-point)]
     ["All" tired-select-all]
     ["By extension" tired-select-extension
      :active (tired--row-at-point)
      :help "Add every visible file with the extension of point"]
     ["None at point" tired-select-none-at-point
      :active (tired--row-at-point)
      :help "Remove the row at point from the selection and move down"]
     ["None" tired-select-none
      :active tired--selection]
     ["Invert" tired-select-invert]
     ["Narrow to selection" tired-toggle-narrow]
     "--"
     ["Copy name" tired-copy-name
      :active (tired--row-at-point)]
     ["Copy path" tired-copy-path
      :active (tired--selection-targets)]
     ["Copy relative path" tired-copy-relative-path
      :active (tired--selection-targets)]
     ["Copy project path" tired-copy-project-path
      :active (tired--selection-targets)])
    ("Sort"
     ["Name" (tired--sort-by-column 'name)
      :style radio :selected (eq tired--sort-key 'name)]
     ["Size" (tired--sort-by-column 'size)
      :style radio :selected (eq tired--sort-key 'size)]
     ["Modified" (tired--sort-by-column 'modified)
      :style radio :selected (eq tired--sort-key 'modified)]
     ["Mode" (tired--sort-by-column 'mode)
      :style radio :selected (eq tired--sort-key 'mode)]
     "--"
     ["Cycle sort state" tired-sort
      :help "Move to the next state of `tired-sort-states'"]
     ["Cycle sort state backward" tired-sort-backward
      :help "Move to the previous state of `tired-sort-states'"])
    "--"
    ["Copy here" tired-copy
     :active (tired--selection-targets)]
    ["Move" tired-move
     :active (tired--selection-targets)]
    ["Rename" tired-rename
     :active (tired-entry-p (tired--row-at-point))
     :help "Rename the entry at point, without a confirmation"]
    ["Delete" tired-delete
     :active (tired--selection-targets)
     :help "Move the targets into the session trash"]
    ["Delete at once" tired-delete-now
     :active (tired--selection-targets)
     :help "Move the targets into the session trash, without the delay"]
    ["Shell command" tired-do-shell-command
     :active (tired--selection-targets)]
    "--"
    ("Export"
     ["CSV" tired-export-csv
      :help "Write the targets or the whole view as CSV"]
     ["Text" tired-export-text
      :help "Write the view with a full path on every line"]
     ["JSON" tired-export-json
      :help "Write the targets or the whole view in the rclone lsjson shape"])
    "--"
    ["Refresh" tired-refresh]
    ["Automatic refresh" tired-toggle-auto-revert
     :style toggle :selected tired-auto-revert]
    ["Single-child collapse" tired-toggle-collapse
     :style toggle :selected tired-collapse-single-child]))

(define-derived-mode tired-mode tabulated-list-mode "Tired"
  "Major mode for editing a directory as a tabulated list.
The directory contents come from `directory-files' and
`file-attributes', never from parsing `ls -l' output."
  :group 'tired
  :interactive nil
  ;; The mode runs before the directory is known, so it must not set
  ;; `default-directory' or `list-buffers-directory':
  ;; `tired-noselect' owns both.
  (setq-local tired--sort-key 'name)
  (setq-local tired--sort-flip nil)
  (setq-local tired--filter nil)
  (tired--set-selection nil)
  (tired--set-narrowed nil)
  (setq-local tired--hide-dotfiles tired-hide-dotfiles)
  (setq-local tired--tables (make-hash-table :test #'equal))
  (tired--reset-open-state)
  (setq-local tired--row-branches [])
  (setq-local tired--watches nil)
  (setq-local tired--revert-timer nil)
  (setq-local tired--size-timer nil)
  (setq-local tired--size-deferred nil)
  (setq-local tired--expand-fits-done nil)
  (setq-local tired--expand-fits-pending nil)
  (setq-local tired--expand-fits-timer nil)
  (setq-local tired--expand-fits-cut nil)
  (setq-local tired--collapse-cache (make-hash-table :test #'equal))
  (setq-local tired--sections (make-hash-table :test #'equal))
  (setq-local tired--listing-stamps nil)
  (add-hook 'kill-buffer-hook #'tired--stop-watching nil t)
  (add-hook 'kill-buffer-hook #'tired--queue-forget-current nil t)
  (add-hook 'kill-buffer-hook #'tired--stop-delete-timer nil t)
  (add-hook 'kill-buffer-hook #'tired--cancel-expand-all-timer nil t)
  (setq-local tabulated-list-format (tired--format))
  (setq-local tabulated-list-entries #'tired--tabulated-entries)
  ;; Every printed line takes its help text and its mouse face from the
  ;; print itself, so no second pass walks the buffer after it.
  (setq-local tabulated-list-printer #'tired--print-row)
  ;; Emacs draws the sort arrow in the padding, and every Tired column
  ;; stays unsortable, so a blank padding column would carry nothing.
  (setq-local tabulated-list-padding 0)
  (setq-local tabulated-list-sort-key nil)
  (setq-local revert-buffer-function #'tired--revert)
  (setq-local bookmark-make-record-function #'tired-bookmark-make-record)
  ;; A row name is a file name at point, so `thing-at-point', `ffap'
  ;; and `embark' read the name column alone.
  (setq-local thing-at-point-provider-alist
              (cons '(filename . tired--filename-at-point)
                    thing-at-point-provider-alist))
  (setq-local bounds-of-thing-at-point-provider-alist
              (append '((filename . tired--filename-bounds)
                        (tired-subtree . tired-subtree-bounds))
                      bounds-of-thing-at-point-provider-alist))
  ;; A depth-zero row with the rows that it prints forms one subtree,
  ;; so a reader of `thingatpt' steps one subtree at a time.
  (setq-local forward-thing-provider-alist
              (cons '(tired-subtree . tired--forward-subtree)
                    forward-thing-provider-alist))
  (setq-local tired--mode-line-base (default-value 'mode-line-format))
  (setq-local tired--mode-line-cache "")
  (setq-local mode-line-format tired--mode-line-base)
  (add-hook 'post-command-hook #'tired--mode-line-maybe-update nil t)
  ;; A quit command clears the filter before it runs, whatever key
  ;; reached it.  The hook belongs to the major mode, so a change of
  ;; major mode drops it together with the mode.
  (add-hook 'pre-command-hook #'tired--filter-quit-on-command nil t)
  ;; A redraw that no window shows leaves the directory sizes
  ;; unwalked, so the first display of the buffer walks them.
  (add-hook 'window-buffer-change-functions
            #'tired--window-buffer-changed nil t)
  ;; A scroll reveals rows that the last redraw never queued for an
  ;; element count, and `tired-elements' answers the seam.
  (add-hook 'post-command-hook #'tired--elements-queue-shown nil t)
  ;; `context-menu-functions' lives in mouse.el.  A session without a
  ;; menu has no context menu mode, so skip the hook there.
  (when (boundp 'context-menu-functions)
    (add-hook 'context-menu-functions #'tired-context-menu nil t)))

(provide 'tired-core)

;;; tired-core.el ends here
