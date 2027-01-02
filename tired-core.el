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
;;   `face' and `font-lock-face' and uses the Dired faces directly, so
;;   a Dired theme reaches a Tired row.
;; - The name, mode, selection and deletion faces are Emacs built-ins.
;;   A directory slash takes `shadow', a symlink target follows the
;;   Dired rule and the selection and flag overlays use an anonymous
;;   `:extend t' face beside `dired-marked' or `dired-flagged'.
;;   `tired-section-face', `tired-section-heading-face', `tired-date',
;;   `tired-date-day' and `tired-file-size' stay custom so a theme can
;;   color one section kind or column alone.  See `docs/adr/0053'.
;; - The Mode cell dims in `dired-ignored' when its bits match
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
;; - `tired--format-time' is the one call of `format-time-string' in
;;   Tired, so one advice reaches every stamp, and `tired--modified-places'
;;   measures through it.  Exports and trash names call it too, so advice
;;   that rewrites every result must keep their formats; a result whose
;;   width varies with TIME breaks the column measure.  The Modified cell
;;   keeps a stamp that already carries a face and propertizes only a
;;   plain one.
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
;;   `tired-section' structs.  `tired-file-handler' tries the filename
;;   regexps first, then the magic prefixes of
;;   `tired-file-magic-handlers'.  The row help and redraw check filename
;;   rules alone, so a listing opens no unclaimed file; the magic lookup
;;   runs on expansion, toggle and the Elements fallback, skips
;;   non-regular files, and caches per path key.  A cache clear,
;;   `tired-refresh' or a changed option list empties it.  A function
;;   that fills that cache carries no `side-effect-free' declaration.
;;   The result caches under a key of the
;;   modification time, the handler and the options that handler reads,
;;   so a replaced handler or a new `tired-python-section-depth' reaches
;;   an unchanged file, and the handler compares by identity because
;;   `equal' compares two closures by their code.  A handler of another
;;   package reaches the same effect through `tired-clear-caches', which
;;   empties the table of every Tired buffer.  A
;;   section row takes its count from the `count' slot and never through
;;   `tired-elements-functions', because a dissector reads the file again.
;;   Its size comes from the `size' slot and shows in the Size column,
;;   never through the size walk.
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
  "List of regexps that hide an entry from the listing."
  :type '(repeat regexp))

(defcustom tired-sort-by-extension t
  "When non-nil, sort a name by its file extension before its name."
  :type 'boolean)

(defcustom tired-group-directories t
  "When non-nil, sort every directory before every file."
  :type 'boolean)

(defcustom tired-sort-states
  '(name-asc name-desc size-asc size-desc
    elements-asc elements-desc modified-asc modified-desc)
  "Sort states that `tired-sort' cycles."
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
  "Format string for the modification time column."
  :type 'string)

(defcustom tired-short-date nil
  "When non-nil, print the Modified column as ten digits."
  :type 'boolean)

(defcustom tired-ignored-date-directory "/nix/store/"
  "Directory whose entries carry the epoch as their modification time."
  :type '(choice (const :tag "Off" nil) directory)
  :group 'tired)

(defcustom tired-short-mode t
  "When non-nil, print the Mode column in octal."
  :type 'boolean)

(defcustom tired-refresh-keeps-an-unchanged-listing t
  "When non-nil, a refresh keeps the rows that the disk did not change."
  :type 'boolean
  :group 'tired)

(defcustom tired-auto-revert t
  "When non-nil, refresh the listing when a watched directory changes."
  :type 'boolean)

(defcustom tired-auto-revert-remote nil
  "When non-nil, watch a remote directory too."
  :type 'boolean)

(defcustom tired-auto-revert-delay 0.5
  "Seconds to wait after a file notification before refreshing."
  :type 'number)

(defcustom tired-display-buffer-action
  '(display-buffer-same-window (inhibit-same-window . nil))
  "Display action that `tired' uses for the listing."
  :type 'display-buffer--action-custom-type)

(defcustom tired-filter-delay 0.15
  "Seconds to wait before a typed filter redraws the listing."
  :type 'number
  :group 'tired)

(defcustom tired-filter-quit-commands '(keyboard-quit keyboard-escape-quit)
  "Commands that clear the name filter before they run."
  :type '(repeat symbol)
  :group 'tired)

(defcustom tired-after-redraw-hook nil
  "Hook that runs at the end of every redraw of a listing."
  :type 'hook
  :group 'tired)

(defcustom tired-collapse-single-child t
  "When non-nil, collapse a single-entry directory chain into one row."
  :type 'boolean)

(defcustom tired-expand-all-if-fits t
  "When non-nil, fill the window with subdirectories when it opens."
  :type 'boolean)

(defcustom tired-name-column-min-width 20
  "Minimum width of the name column."
  :type 'integer)

(defcustom tired-check-symlinks t
  "When non-nil, check whether a symbolic link resolves."
  :type 'boolean)

(defcustom tired-directory-size nil
  "When non-nil, show the recursive size of each directory."
  :type 'boolean)

(defcustom tired-directory-size-walk t
  "When nil, Tired queues no recursive directory size walk."
  :type 'boolean
  ;; The standard value must not run the setter while this file loads,
  ;; because the setter redraws the listings and calls functions that
  ;; the rest of the file defines.
  :initialize #'custom-initialize-default
  :set #'tired--size-walk-set)

(defcustom tired-directory-size-exclude nil
  "List of regexps that name directories without a recursive size."
  :type '(repeat regexp))

(defcustom tired-persistent-directories nil
  "List of regexps that name directories with a permanent cache."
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
  "List of regexps that name files whose attributes never change."
  :type '(repeat regexp))

(defcustom tired-size-cache-ttl 60
  "Seconds a computed directory size stays valid."
  :type 'natnum)

(defcustom tired-directory-size-budget 0.2
  "Seconds that one idle pass spends on one directory size walk."
  :type '(choice (natnum :tag "Seconds") (const :tag "No budget" nil)))

(defcustom tired-dwim-target t
  "When non-nil, `tired-copy' and `tired-move' read a destination."
  :type 'boolean)

(defcustom tired-delete-delay 3
  "Seconds that `tired-delete' waits before it removes its targets."
  :type '(choice (number :tag "Seconds")
                 (const :tag "Delete at once" nil)))

(defcustom tired-name-faces nil
  "Alist of rules that colorize entry names."
  :type '(alist :key-type regexp :value-type sexp))

(defcustom tired-shorthand-rules nil
  "Alist of rules that shorten the target text of a symbolic link."
  :type '(alist :key-type regexp :value-type string))

(defcustom tired-file-handlers
  '(("\\.org\\'" . tired-file-sections-org)
    ("\\.el\\'" . tired-file-sections-elisp)
    ("\\.rs\\'" . tired-file-sections-rust)
    ("\\.blood\\'" . tired-file-sections-blood)
    ("\\.go\\'" . tired-file-sections-go)
    ("\\.pyi?\\'" . tired-file-sections-python)
    ("\\.\\(?:md\\|markdown\\)\\'" . tired-file-sections-markdown)
    ("/Cargo\\.toml\\'" . tired-file-sections-cargo)
    ("\\.kicad_sch\\'" . tired-file-sections-kicad-sch)
    ("\\.tar\\'" . tired-file-sections-tar)
    ("\\.tar\\.\\(?:gz\\|zst\\)\\'" . tired-file-sections-tar)
    ("\\.parquet\\'" . tired-file-sections-parquet)
    ("\\.pmtiles\\'" . tired-file-sections-pmtiles)
    ("\\.wasm\\'" . tired-file-sections-wasm)
    ("\\.\\(?:db\\|sqlite\\|sqlite3\\)\\'" . tired-file-sections-sqlite))
  "Alist of regexp to a function that extracts sections from a file."
  :type '(alist :key-type regexp :value-type function))

(defcustom tired-file-magic-handlers
  '(("\177ELF" . tired-file-sections-elf)
    ("\0asm" . tired-file-sections-wasm))
  "Alist of magic prefix to a function that extracts sections from a file."
  :type '(alist :key-type string :value-type function))

(defcustom tired-section-path-handlers
  '(tired-file-sections-parquet tired-file-sections-pmtiles
    tired-file-sections-elf tired-file-sections-wasm
    tired-file-sections-sqlite)
  "Handlers that read the file from its name alone."
  :type '(repeat function))

(defcustom tired-section-file-size-limit nil
  "Largest file size in bytes that a section handler reads."
  :type '(choice (const :tag "No limit" nil) integer))

(defcustom tired-org-narrow-on-open t
  "When non-nil, narrow an org buffer to the subtree that RET visits."
  :type 'boolean)

(defface tired-section-face
  '((t :inherit default))
  "Face for a section row without a more specific face.")

(defface tired-section-heading-face
  '((t :inherit bold))
  "Face for a section row whose kind is `heading'.")

(defface tired-date
  '((t :inherit org-date))
  "Face for the modification time column.")

(defface tired-date-day
  '((t :inherit bold))
  "Face for the date part of a short modification time.")

(defface tired-file-size
  '((t :inherit default))
  "Face for the size column.")

;;; Entry and section structs

(cl-defstruct (tired-entry (:constructor tired--entry-create))
  "One entry of a directory listing."
  name
  path
  type
  dirp
  size
  mtime
  mode
  link
  broken
  link-dirp
  collapsed
  (remote 'unknown))

(cl-defstruct (tired-section (:constructor tired--section-create))
  "One row that a file handler extracted from a file."
  label
  path
  line
  column
  level
  parent
  kind
  action
  count
  size)

(defvar-local tired--directory nil
  "Absolute name of the directory shown in the current buffer.")

;;; Buffer state

(defvar-local tired--tables nil
  "Hash table mapping absolute directory names to entry tables.")

(defvar-local tired--inserted nil
  "Hash table of the directory children that the listing prints.")

(defvar-local tired--branch-table nil
  "Hash table mapping a walked row cons to the branch that prints it.")

(defvar-local tired--row-branches []
  "Vector holding the branch of every printed line.")

(defvar-local tired--sort-key 'name
  "Column used to sort the listing.")

(defvar-local tired--sort-flip nil
  "When non-nil, sort the listing in descending order.")

(defvar-local tired--filter nil
  "Name substring used to filter the listing, or nil.")

(defvar-local tired--hide-dotfiles nil
  "When non-nil, hide entries whose name starts with a dot.")

(defvar-local tired--hidden-total 0
  "Number of entries that `tired-hidden-regexps' matches.")

(defvar-local tired--show-hidden nil
  "When non-nil, show the entries that `tired-hidden-regexps' hides.")

(defvar-local tired--copy-name-absolute nil
  "When non-nil, `tired-copy-name' copies a full path.")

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
  "Mode line format without the Tired part.")

(defvar-local tired--mode-line-cache ""
  "Tired part of the mode line, as `tired--update-mode-line' left it.")

(defvar-local tired--mode-line-region nil
  "Region state that `tired--mode-line-cache' was built from.")

(defvar-local tired--rows nil
  "Visible rows of the current redraw, as (ROW . DEPTH) conses.")

(defvar-local tired--rows-ready nil
  "Non-nil while `tired--rows' holds the rows of the current redraw.")

(defvar-local tired--subtree-starts []
  "Vector of buffer positions that start a subtree.")

(defvar-local tired--watches nil
  "Hash table of watched directory names to file descriptors.")

(defvar-local tired--revert-timer nil
  "Pending `tired-auto-revert-delay' timer, or nil.")

(defvar-local tired--filter-timer nil
  "Pending `tired-filter-delay' timer, or nil.")

(defvar-local tired--flagged-deletion nil
  "List of paths that a delayed `tired-delete' waits to remove.")

(defvar-local tired--flagged-deletion-set nil
  "Hash set of the paths in `tired--flagged-deletion'.")

(defvar-local tired--delete-timer nil
  "Pending `tired-delete-delay' countdown, or nil.")

(defconst tired--delete-retry-delay 0.2
  "Seconds that a countdown waits for an active minibuffer prompt.")

(defconst tired--revert-retry-delay 0.5
  "Seconds that a file change waits for an active minibuffer prompt.")

(defvar-local tired--collapse-cache nil
  "Hash table mapping a directory to its `tired--chain' result.")

(defvar-local tired--collapse-generation 0
  "Counter that a refresh bumps when it re-reads the disk.")

(defvar-local tired--listing-stamps nil
  "Alist of the paths that the last read covered to their stamp.")

(defvar-local tired--expanded nil
  "Hash set of the files whose sections the listing shows.")

(defvar-local tired--sections nil
  "Hash table mapping an absolute file name to its parsed sections.")

(defvar-local tired--folded nil
  "Hash set of folded sections.")

(defvar-local tired--expand-fits-done nil
  "Non-nil when the whole-tree expansion of this buffer finished a try.")

(defvar-local tired--expand-fits-pending nil
  "Non-nil while the whole-tree expansion waits for a window.")

(defvar-local tired--expand-fits-timer nil
  "Pending timer that finishes a whole-tree expansion, or nil.")

(defvar-local tired--expand-fits-cut nil
  "Non-nil when the whole-tree fill left a directory collapsed.")

(defvar-local tired--name-edit nil
  "Non-nil while the listing shows editable name cells.")

;;; Elements hooks

(defvar tired--elements-value-function nil
  "Function that returns the element count of a row, or nil.")

(defvar tired--elements-queue-function nil
  "Function that queues the rows of the current redraw for a count.")

(defvar tired--elements-prune-function nil
  "Function that drops stale element counts.")

;;; Entries, tables and sorting

(defun tired--read-entries (directory &optional noerror)
  "Return a hash table of entries for DIRECTORY, or nil on error with NOERROR."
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
  "Return the path that DIRECTORY joins to NAME, keeping a tilde a name."
  (declare (side-effect-free t))
  (expand-file-name (concat (file-name-as-directory directory) name)))

(defun tired--make-entry (directory name &optional attributes remote)
  "Return the `tired-entry' of DIRECTORY for NAME from ATTRIBUTES and REMOTE."
  (declare (side-effect-free t))
  (let* ((path (tired--path-in-directory directory name))
         (attributes (or attributes (file-attributes path)))
         (type (file-attribute-type attributes))
         (remote (cond ((eq remote 'local) nil)
                       (remote t)
                       (t (and (file-remote-p path) t))))
         (broken (and (stringp type) (tired--broken-link-p path)))
         (link-dirp (and (stringp type)
                         tired-check-symlinks
                         (not broken)
                         (file-directory-p path))))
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
     :broken broken
     :link-dirp link-dirp
     :remote remote)))

(defun tired--broken-link-p (path)
  "Return non-nil when the symbolic link at PATH does not resolve."
  (declare (side-effect-free t))
  (and tired-check-symlinks
       (not (ignore-errors (file-exists-p (file-truename path))))))

(defun tired--path-key (path)
  "Return the identity of PATH in the tables that key a path."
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
  "Return PATH with the prefix FROM replaced by TO."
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
  "Point every Tired buffer listing FROM or below at TO."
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
  "Return non-nil when the listing holds ENTRY back as hidden."
  (declare (side-effect-free t))
  (and (not tired--show-hidden)
       (save-match-data
         (seq-some #'tired--hidden-name-p
                   (split-string (tired-entry-name entry) "/" t)))))

(defun tired--chain-name-hidden-p (name)
  "Return non-nil when NAME, one link of a collapsed chain, stays hidden."
  (declare (side-effect-free t))
  (or (and (not tired--show-hidden)
           (tired--hidden-name-p name))
      (and tired--hide-dotfiles
           (string-prefix-p "." name))))

(defun tired--name-dotfile-p (name)
  "Return non-nil when NAME holds a dotfile component."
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
  "Return the extension of ENTRY, folded to lower case."
  (declare (pure t) (side-effect-free t))
  (downcase (or (file-name-extension (tired-entry-name entry)) "")))

(defun tired--shown-size (entry)
  "Return the byte count that the size column shows for ENTRY, or nil."
  (declare (side-effect-free t))
  (cond
   ((eq (tired-entry-type entry) 'symlink) nil)
   ((not (tired-entry-dirp entry)) (or (tired-entry-size entry) 0))
   ((not tired-directory-size) nil)
   ((tired--size-skip-p (tired-entry-path entry) entry) nil)
   (t (tired--directory-total (tired-entry-path entry)))))

(defun tired--directory-matches-p (directory regexps)
  "Return non-nil when DIRECTORY matches one regexp of REGEXPS."
  (declare (pure t) (side-effect-free t))
  (when (and (stringp directory) regexps)
    (let* ((name (tired--path-key directory))
           (slashed (file-name-as-directory name)))
      (seq-some (lambda (regexp)
                  (or (string-match-p regexp name)
                      (string-match-p regexp slashed)))
                regexps))))

(defun tired--persistent-p (directory)
  "Return non-nil when DIRECTORY keeps its cache for the session."
  (declare (side-effect-free t))
  (tired--directory-matches-p directory tired-persistent-directories))

(defvar tired--persistent-file-cache (make-hash-table :test #'equal)
  "Session table of the sizes of `tired-persistent-files'.")

(defvar tired--persistent-file-rules :none
  "Value of `tired-persistent-files' that the matcher holds.")

(defvar tired--persistent-file-regexp nil
  "Combined alternation of `tired-persistent-files', or nil.")

(defun tired--persistent-file-matcher ()
  "Return the combined matcher of `tired-persistent-files', or nil."
  (unless (equal tired--persistent-file-rules tired-persistent-files)
    (setq tired--persistent-file-rules
          (copy-sequence tired-persistent-files))
    (setq tired--persistent-file-regexp
          (and tired-persistent-files
               (mapconcat (lambda (rule) (concat "\\(?:" rule "\\)"))
                          tired-persistent-files "\\|"))))
  tired--persistent-file-regexp)

(defun tired--persistent-file-size (path rules)
  "Return PATH's session size in bytes under RULES, or nil."
  (declare (side-effect-free t))
  (and rules
       (string-match-p rules path)
       (gethash path tired--persistent-file-cache)))

(defun tired--size-excluded-p (directory)
  "Return non-nil when DIRECTORY matches `tired-directory-size-exclude'."
  (declare (side-effect-free t))
  (tired--directory-matches-p directory tired-directory-size-exclude))

(defun tired--entry-remote-p (entry)
  "Return non-nil when ENTRY sits on a network file system."
  (declare (side-effect-free t))
  (let ((remote (tired-entry-remote entry)))
    (if (eq remote 'unknown)
        (and (file-remote-p (tired-entry-path entry)) t)
      remote)))

(defun tired--size-skip-p (directory &optional entry)
  "Return non-nil when DIRECTORY takes no size walk, with row ENTRY when known."
  (declare (side-effect-free t))
  (and (stringp directory)
       (or (if entry
               (tired--entry-remote-p entry)
             (and (file-remote-p directory) t))
           (tired--size-excluded-p directory))))

(defun tired--mode-octal (modes)
  "Return the permission bits of MODES as an integer, or nil."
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
  "Return the value that `tired--sort-key' compares for ENTRY."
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
  "One row while a listing level sorts."
  entry
  display
  value
  name)

(defun tired--sort-row (directory entry)
  "Return the `tired-sort-row' that DIRECTORY gives ENTRY."
  (let* ((clone (tired--collapsed-display-entry directory entry))
         (subject (if (eq tired--sort-key 'name) entry (or clone entry))))
    (tired--sort-row-create
     :entry entry
     :display clone
     :value (tired--sort-value subject)
     :name (tired-entry-name subject))))

(defun tired--sort-value-lessp (a b)
  "Return non-nil when sort value A lists before sort value B."
  (declare (pure t) (side-effect-free t))
  (cond
   ((and (numberp a) (numberp b)) (< a b))
   ((and (stringp a) (stringp b)) (string< a b))
   ((numberp a) t)
   (t nil)))

(defun tired--sort-sorted-values (values)
  "Return the distinct sort VALUES of one level in ascending order."
  (let ((numbers t)
        (strings t))
    (dolist (value values)
      (unless (numberp value) (setq numbers nil))
      (unless (stringp value) (setq strings nil)))
    (if (or numbers strings)
        (sort values)
      (sort values #'tired--sort-value-lessp))))

(defun tired--sort-ranks (rows)
  "Return (WIDTH . RANKS) for the sort values of ROWS."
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
  "Return the key string of ROW for FORMAT, ABSENT and RANKS."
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
  "Return ROWS in the order that `tired--sort-key' and the options set."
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
  "Return the key of KIND for BRANCH and OBJECT."
  (declare (side-effect-free t))
  (cons branch (tired--open-identity kind object)))

(defun tired--open-p (kind branch object)
  "Return non-nil when KIND and BRANCH hold OBJECT open."
  (declare (side-effect-free t))
  (let ((table (tired--open-table kind)))
    (and (hash-table-p table)
         (gethash (tired--open-key kind branch object) table))))

(defun tired--set-open (kind object value &optional branch)
  "Record the open state of KIND for OBJECT as VALUE, in BRANCH when given."
  (let ((table (tired--open-table kind)))
    (when (hash-table-p table)
      (let ((key (tired--open-key kind branch object)))
        (if value
            (puthash key t table)
          (remhash key table))))))

(defun tired--open-anywhere-p (kind object)
  "Return non-nil when KIND holds OBJECT open below any branch."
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
  "Return the path that KIND's KEY names."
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
  "Drop the open-state KIND entry KEY and return the path it named."
  (let ((path (tired--open-key-path kind key))
        (table (tired--open-table kind)))
    (when (hash-table-p table)
      (remhash key table))
    path))

(defun tired--forget-open (kind path branch)
  "Drop open state of KIND at or below PATH in BRANCH and return removed paths."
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
  "Return the branch key of the children that extra row ENTRY holds."
  (declare (side-effect-free t))
  (cons (tired-entry-name entry)
        (tired--path-key (tired-entry-path entry))))

(defun tired--inserted-directories ()
  "Return the directories whose children the listing shows."
  (declare (side-effect-free t))
  (tired--open-paths 'inserted))

(defun tired--row-branch (&optional position)
  "Return the branch that prints the row at POSITION."
  (declare (side-effect-free t))
  (let ((line (1- (line-number-at-pos (or position (point))))))
    (and (vectorp tired--row-branches)
         (>= line 0)
         (< line (length tired--row-branches))
         (aref tired--row-branches line))))

(defun tired--row-branches-by-path ()
  "Return a hash table mapping a row key to the branches that print it."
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
  "Return the branch for ENTRY via TABLE and POINT-BRANCH."
  (declare (side-effect-free t))
  (let ((branches (gethash (tired--row-key entry) table)))
    (cond ((member point-branch branches) point-branch)
          ((member nil branches) nil)
          (t (car branches)))))

(defun tired--inserted-p (directory &optional branch)
  "Return non-nil when DIRECTORY's children show, in BRANCH when given."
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
  "Return non-nil when ENTRY can hold children."
  (declare (side-effect-free t))
  (and (tired-entry-p entry)
       (or (tired-entry-dirp entry)
           (and (eq (tired-entry-type entry) 'symlink)
                (file-directory-p (tired-entry-path entry))))))

(defun tired--sorted-directory-rows (directory visible-only)
  "Return `tired-sort-row' rows of DIRECTORY; VISIBLE-ONLY drops hidden entries."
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
  "Return (NAMES . READABLE) for DIRECTORY."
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
  "One cached single-child chain walk."
  leaf
  visited
  stamps
  leaf-stamp
  generation)

(defun tired--directory-stamp (directory)
  "Return the `(MTIME . SIZE)' stamp of DIRECTORY, or nil."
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
  "One derivation of the paths that the current listing reads."
  root
  inserted
  expanded
  chains)

(defun tired--listing-read-set ()
  "Return the read set of the current listing."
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
  "Return the directories whose entry tables READ-SET reads."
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
  "Return the stamp of PATH that a refresh compares."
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
  "Return the stamp of every path that the listing reads."
  (declare (side-effect-free t))
  (mapcar (lambda (path)
            (cons path (tired--listing-stamp path)))
          (tired--read-set-paths (tired--listing-read-set))))

(defun tired--listing-changed-p ()
  "Return non-nil when a path that the listing reads did change."
  (declare (side-effect-free t))
  (not (equal (tired--shown-stamps) tired--listing-stamps)))

(defconst tired--chain-limit 64
  "Levels that one single-entry chain walk follows.")

(defun tired--single-entry-leaf (directory)
  "Return the `tired--chain' of the single-entry walk from DIRECTORY."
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
  "Return non-nil when CHAIN still describes the disk."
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
  "Return the cached `tired--chain' result for DIRECTORY."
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
  "Return the display clone that DIRECTORY lists for ENTRY, or nil."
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

(defconst tired--magic-handler-missing (make-symbol "tired--magic-handler-missing")
  "Sentinel for a path not yet in the magic handler cache.")

(defvar tired--magic-handler-cache (make-hash-table :test #'equal)
  "Table of path keys to the handler that their magic bytes select.")

(defvar tired--magic-handler-rules :none
  "Value of `tired-file-magic-handlers' in the magic handler cache.")

(defun tired--magic-handler-clear ()
  "Empty the magic handler cache."
  (clrhash tired--magic-handler-cache)
  (setq tired--magic-handler-rules :none))

(defun tired--file-magic-bytes (path length)
  "Return PATH's first LENGTH bytes as a unibyte string, or nil."
  (declare (side-effect-free t))
  (when (and (file-regular-p path) (> length 0))
    (condition-case nil
        (with-temp-buffer
          (set-buffer-multibyte nil)
          (insert-file-contents-literally path nil 0 length)
          (buffer-string))
      (error nil))))

(defun tired--file-magic-handler (path)
  "Return the handler that PATH's magic bytes select, or nil."
  (unless (equal tired-file-magic-handlers tired--magic-handler-rules)
    (clrhash tired--magic-handler-cache)
    (setq tired--magic-handler-rules
          (copy-tree tired-file-magic-handlers)))
  (let* ((key (tired--path-key path))
         (cached (gethash key tired--magic-handler-cache
                          tired--magic-handler-missing)))
    (if (not (eq cached tired--magic-handler-missing))
        cached
      (let ((length 0))
        (dolist (rule tired-file-magic-handlers)
          (setq length (max length (length (car rule)))))
        (let* ((bytes (tired--file-magic-bytes path length))
               (handler (and bytes
                             (cdr (seq-find
                                   (lambda (rule)
                                     (string-prefix-p (car rule) bytes))
                                   tired-file-magic-handlers)))))
          (puthash key handler tired--magic-handler-cache)
          handler)))))

(defun tired--filename-handler (path)
  "Return the section handler that `tired-file-handlers' selects for PATH."
  (declare (side-effect-free t))
  (let ((name (expand-file-name path)))
    (cdr (seq-find (lambda (rule) (string-match-p (car rule) name))
                   tired-file-handlers))))

(defun tired-file-handler (path)
  "Return the section handler for PATH, from its name or its magic bytes."
  (let ((name (expand-file-name path)))
    (or (tired--filename-handler name)
        (tired--file-magic-handler name))))

(defun tired--call-handler (handler path)
  "Return the raw section plists that HANDLER extracts from PATH."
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
  "Return ITEM as a `tired-section' struct for PATH."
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
   :count (plist-get item :count)
   :size (plist-get item :size)))

(defun tired--section-cache-key (handler time size)
  "Return the cache key for HANDLER, TIME and SIZE."
  (declare (side-effect-free t))
  (list time size handler
        (and (eq handler 'tired-file-sections-python)
             tired-python-section-depth)
        (and (eq handler 'tired-file-sections-blood)
             (fboundp 'blood-ts-mode))))

(defun tired--section-cache-p (cached key)
  "Return non-nil when CACHED holds the sections that KEY describes."
  (declare (pure t) (side-effect-free t))
  (and (equal (car cached) (car key))
       (equal (nth 1 cached) (nth 1 key))
       (eq (nth 2 cached) (nth 2 key))
       (equal (nth 3 cached) (nth 3 key))
       (equal (nth 4 cached) (nth 4 key))))

(defun tired--section-attributes (path)
  "Return the attributes of PATH, following a symbolic link to its target."
  (declare (side-effect-free t))
  (let ((attributes (file-attributes path)))
    (when (and attributes (stringp (file-attribute-type attributes)))
      (setq attributes (ignore-errors
                         (file-attributes (file-truename path)))))
    attributes))

(defun tired-file-sections (path &optional force)
  "Return PATH's sections as `tired-section' structs, parsing again with FORCE."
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
  "Return non-nil when the sections of PATH appear below BRANCH."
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
  "Return the files whose sections the listing shows, once per path."
  (declare (side-effect-free t))
  (tired--open-paths 'expanded))

(defun tired--section-key (section)
  "Return the identity of SECTION inside the listing."
  (declare (pure t) (side-effect-free t))
  (cons (tired-section-path section) (tired-section-line section)))

(defun tired--section-folded-p (section &optional branch)
  "Return non-nil when SECTION hides its child sections below BRANCH."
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
  "Return the name column string for SECTION, without indentation."
  (declare (pure t) (side-effect-free t))
  (tired--paint-missing-face (tired-section-label section)
                            (tired--section-face section)))

(defun tired--section-rows (entry depth &optional branch)
  "Return conses for ENTRY's sections at DEPTH in BRANCH."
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
  "Return the absolute file name that ROW describes."
  (declare (pure t) (side-effect-free t))
  (cond
   ((null row) nil)
   ((tired-section-p row) (tired-section-path row))
   (t (tired-entry-path row))))

(defun tired--row-key (row)
  "Return the identity of ROW inside the listing."
  (declare (side-effect-free t))
  (when row
    (cond
     ((tired-section-p row) (tired--section-key row))
     ((tired-entry-p row)
      (tired--path-key (tired-entry-path row))))))

(defun tired--row-name-cell (row)
  "Return the name cell for ROW, without indentation."
  (cond
   ((null row) "")
   ((tired-section-p row) (tired--section-cell row))
   (t (tired--name-cell row))))

;;; Rows and name faces

(defvar tired-extra-row-functions nil
  "Functions that append rows below the listing of a directory.
Each function receives the root directory and returns (ROW . DEPTH)
conses; nil ROW prints a blank line and rows stand outside the tree.")

(defun tired--display-rows (&optional visible-only limit)
  "Return the listing as (ROW . DEPTH) conses, honoring VISIBLE-ONLY and LIMIT."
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
  "Return the rows of the printed lines from START to END."
  (save-excursion
    (goto-char start)
    (let (rows)
      (while (and (< (point) end) (not (eobp)))
        (let ((row (tabulated-list-get-id)))
          (when row (push row rows)))
        (forward-line 1))
      (nreverse rows))))

(defun tired--visible-rows ()
  "Return the visible (ROW . DEPTH) conses of the current listing."
  (if tired--rows-ready
      tired--rows
    (tired--display-rows t)))

(defun tired--visible-entries ()
  "Return the entries that are currently shown, in display order."
  (seq-filter #'tired-entry-p (mapcar #'car (tired--visible-rows))))

(defun tired--subtree-start-positions (rows)
  "Return the start position of each subtree in printed ROWS."
  (save-excursion
    (goto-char (point-min))
    (let (starts)
      (dolist (row rows)
        (when (zerop (cdr row))
          (push (point) starts))
        (forward-line 1))
      (vconcat (nreverse starts)))))

(defun tired--subtree-index (position)
  "Return the index of the subtree that holds POSITION, or nil."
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
  "Return the bounds of the subtree that holds point, or nil."
  (declare (side-effect-free t))
  (when-let* ((index (tired--subtree-index (point))))
    (cons (aref tired--subtree-starts index)
          (if (< (1+ index) (length tired--subtree-starts))
              (aref tired--subtree-starts (1+ index))
            (point-max)))))

(defun tired--forward-subtree (backward)
  "Move point to the next subtree start, or the previous one with BACKWARD."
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
  "Return the regexp that matches a name Dired shows as ignored."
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
  "Return the submatch index that RULE names, or nil."
  (declare (pure t) (side-effect-free t))
  (let ((third (and (proper-list-p rule) (nth 2 rule))))
    (and (integerp third) third)))

(defun tired--user-name-face (name)
  "Return the whole-name face for NAME from `tired-name-faces'."
  (declare (side-effect-free t))
  (seq-some (lambda (rule)
              (and (not (tired--rule-subexp rule))
                   (string-match-p (car rule) name)
                   (cdr rule)))
            tired-name-faces))

(defun tired--user-name-spans (name)
  "Return the (START END FACE) spans that `tired-name-faces' paints on NAME."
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
  "Return the `tired-name-faces' spans that ENTRY gives to NAME."
  (unless (tired-entry-dirp entry)
    (tired--user-name-spans name)))

(defun tired--paint-name-spans (name spans)
  "Paint NAME with SPANS and return the result."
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
  "Return non-nil when DIRECTORY's subtree holds no byte, with ENTRY."
  (declare (side-effect-free t))
  (and (stringp directory)
       (not (tired--size-skip-p directory entry))
       (let ((total (tired--directory-total directory)))
         (and total (zerop total)))))

(defsubst tired--directory-slash-face (face)
  "Return the face for the slash of a directory whose name takes FACE."
  (declare (pure t) (side-effect-free t))
  (if (eq face 'dired-ignored)
      face
    'shadow))

(defun tired--name-face (entry &optional name)
  "Return the name face of ENTRY, or of NAME when given."
  (let ((name (or name (tired-entry-name entry))))
    (cond
     ((and (tired-entry-dirp entry)
           (tired--directory-empty-p (tired-entry-path entry) entry))
      'dired-ignored)
     ((tired-entry-dirp entry) 'dired-directory)
     ((and (eq (tired-entry-type entry) 'symlink)
           (tired-entry-broken entry))
      'dired-broken-symlink)
     ((tired--user-name-face name))
     ((tired--ignored-name-p name) 'dired-ignored)
     ((eq (tired-entry-type entry) 'symlink) 'dired-symlink)
     ((eq (tired-entry-type entry) 'special) 'dired-special)
     (t nil))))

(defsubst tired--face-properties (face)
  "Return the text properties that show FACE."
  (declare (pure t) (side-effect-free t))
  (list 'face face 'font-lock-face face))

(defun tired--paint-missing-face (string face)
  "Return STRING with FACE on every part that carries no face."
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
  "Return NAME with FACE and optional SPANS applied."
  (declare (pure t) (side-effect-free t))
  (let ((string (if face
                    (apply #'propertize name (tired--face-properties face))
                  name)))
    (if spans
        (tired--paint-name-spans string spans)
      string)))

(defun tired-shorten-path (path)
  "Return PATH with the first rule of `tired-shorthand-rules' applied."
  (catch 'done
    (dolist (rule tired-shorthand-rules path)
      (when (string-match (car rule) path)
        (throw 'done (replace-match (cdr rule) t t path))))))

(defun tired--shorthand-target (target)
  "Return TARGET shortened as `tired-shorten-path' shortens it."
  (tired-shorten-path target))

(defconst tired--link-arrow " -> "
  "Text that separates the name of a symbolic link from its target.")

(defun tired--symlink-target-face (entry)
  "Return the face for the target of symbolic link ENTRY."
  (declare (side-effect-free t))
  (cond
   ((tired-entry-broken entry) 'dired-broken-symlink)
   ((tired-entry-link-dirp entry) 'dired-directory)
   (t 'default)))

(defun tired--symlink-suffix (entry)
  "Return the arrow and the target text for the symbolic link ENTRY."
  (concat tired--link-arrow
          (apply #'propertize
                 (tired--shorthand-target
                  (or (tired-entry-link entry) "?"))
                 (tired--face-properties
                  (tired--symlink-target-face entry)))))

(defun tired--collapsed-name-cell (entry)
  "Return the name cell for the collapsed ENTRY."
  (let* ((name (tired-entry-name entry))
         (file (file-name-nondirectory name))
         (head (string-remove-suffix file name))
         (face (tired--name-face entry file)))
    (concat (tired--propertize-name head 'dired-directory)
            (tired--propertize-name file face
                                    (tired--entry-name-spans entry file))
            (when (tired-entry-dirp entry)
              (tired--propertize-name "/" (tired--directory-slash-face face)))
            (when (eq (tired-entry-type entry) 'symlink)
              (tired--symlink-suffix entry)))))

(defvar tired--name-cells nil
  "Hash table of name cells for one redraw, or nil.")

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
  "Return the mouse help text for ROW."
  (declare (side-effect-free t))
  (cond
   ((tired-section-p row)
    "mouse-2: visit in another window, double-click: fold")
   ((tired--directory-entry-p row)
    (concat "mouse-2: visit in another window, "
            "double-click: show or hide the children"))
   ((tired--filename-handler (tired-entry-path row))
    "mouse-2: visit in another window, double-click: expand or collapse")
   (t "mouse-2: visit in another window")))

(defun tired--print-row (id columns)
  "Print row ID for COLUMNS with help text and mouse face."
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
  "Global memo table for the directory size walks.")

(defvar tired--size-cache-permanent (make-hash-table :test #'equal)
  "Memo table for the totals of `tired-persistent-directories'.")

(defvar tired--child-cache (make-hash-table :test #'equal)
  "Global table of directory child counts.")

(defvar tired--size-cache-rules nil
  "Value of `tired-persistent-directories' that the table holds.")

(defvar tired--size-always nil
  "When non-nil, queue a directory size walk even without a window.")

(defvar-local tired--elements-deferred nil
  "Non-nil when a redraw left the element counts of its rows unqueued.")

(defvar-local tired--size-deferred nil
  "Non-nil when a redraw left a directory size unqueued.")

(defvar-local tired--size-forced nil
  "Time of the refresh that wants every shown total recomputed.")

(defvar tired--size-walk-once nil
  "Non-nil while one manual walk overrides `tired-directory-size-walk'.")

(defvar-local tired--size-timer nil
  "Timer that redraws the listing to queue its directory size walks.")

(defconst tired--size-redraw-delay 0.3
  "Idle seconds before a redraw queues a deferred directory size.")

(defconst tired--size-walk-batch 64
  "Names that one directory size step reads the attributes of.")

(defconst tired--size-walk-batch-seconds 0.005
  "Seconds that one directory size step spends on a batch of names.")

(defconst tired--size-walk-single-read-limit 2000
  "Largest directory that one directory size step reads whole.")

(cl-defstruct (tired--size-walk (:constructor tired--size-walk-create))
  "State of one resumable directory size walk."
  stamp
  stack)

(defun tired--size-walk-frame (directory)
  "Return a fresh size walk frame for DIRECTORY."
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
  "Drop every cached directory total and every child count."
  (clrhash tired--size-cache)
  (clrhash tired--size-cache-permanent)
  (clrhash tired--child-cache))

(defun tired--size-cache-clear ()
  "Drop every cached directory size and persistent file size."
  (tired--size-total-clear)
  (clrhash tired--persistent-file-cache))

(defun tired--size-cache-prune ()
  "Drop every cached total that `tired-size-cache-ttl' expired."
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
  "Return non-nil when a window shows the listing."
  (declare (side-effect-free t))
  (or tired--size-always
      (and (get-buffer-window-list (current-buffer) nil t) t)))

(defun tired--child-count (directory)
  "Return the number of names that the size walk saw in DIRECTORY."
  (declare (side-effect-free t))
  (gethash (tired--path-key directory) tired--child-cache))

(defun tired--size-store (key total walk)
  "KEY's total becomes TOTAL as of the start stamp of WALK."
  (puthash key (cons total (or (tired--size-walk-stamp walk) (float-time)))
           (if (tired--persistent-p key)
               tired--size-cache-permanent
             tired--size-cache)))

(defun tired--size-walk-fold (frame pairs)
  "Return FRAME with the attributes of PAIRS folded into it."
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
  "Return FRAME ready to visit its children, with its count recorded."
  (let ((key (tired--path-key (plist-get frame :directory))))
    (if (plist-get frame :readable)
        (puthash key (plist-get frame :count) tired--child-cache)
      (remhash key tired--child-cache)))
  (plist-put frame :phase 'visit))

(defun tired--size-walk-whole-pairs (directory pending rules)
  "Return DIRECTORY's attribute pairs for PENDING under RULES."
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
  "Return non-nil when one directory read for NAMES beats reads for PENDING."
  (declare (side-effect-free t))
  (and (<= (length names) tired--size-walk-single-read-limit)
       (< (length names) (* 3 (length pending)))))

(defun tired--size-walk-kept (frame names)
  "Return (FRAME . WAITING) with the kept sizes of NAMES added to FRAME."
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
  "Read the names of the head frame of WALK and fold them in."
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
  "Read the attributes of one batch of the head frame of WALK."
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
  "Close the head frame of WALK and add its total to the parent."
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
  "Advance the walk of JOB by one directory, batch or frame."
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
  "Advance JOB by one step and stop a walk that signals."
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
  "Drop the queued size walks that a reload of DIRECTORY makes stale."
  (when directory
    (dolist (job (copy-sequence tired--queue-jobs))
      (when (and (tired--size-walk-job-p job)
                 (tired--size-walk-under-p (tired--job-key job) directory))
        (let ((owners (delq (current-buffer) (tired--job-owners job))))
          (if owners
              (setf (tired--job-owners job) owners)
            (tired--queue-drop job)))))))

(defun tired--size-enqueue (key directory &optional force entry)
  "Queue for KEY an idle size walk of DIRECTORY, using FORCE and ENTRY."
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
  "Return non-nil when a directory above KEY waits for a walk in DIRECTORIES."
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
  "Queue the visible directory rows for an idle size walk."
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
  "Start or stop the idle size walks after the walk option changed."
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
  "Set SYMBOL to VALUE and resync the idle size walks."
  (set-default symbol value)
  (tired--size-walk-resync))

(defun tired--directory-total (directory)
  "Return the byte total that the memo table holds for DIRECTORY, or nil."
  (declare (side-effect-free t))
  (let ((key (tired--path-key directory)))
    (let ((hit (or (gethash key tired--size-cache-permanent)
                   (gethash key tired--size-cache))))
      (when (consp hit)
        (car hit)))))

(defvar-local tired--name-column-window-width nil
  "Width of the window that the last print sized the name column for.")

(defvar-local tired--width-window nil
  "Window that decides the name column width, or nil before a redraw.")

(defun tired--width-window (&optional hint)
  "Return the window for the name column width, using HINT when possible."
  (declare (side-effect-free t))
  (let ((shown (get-buffer-window-list (current-buffer) nil t)))
    (cond
     ((memq tired--width-window shown) tired--width-window)
     ((memq hint shown) hint)
     ((memq (selected-window) shown) (selected-window))
     ((car shown))
     (t (selected-window)))))

(defun tired--pin-width-window (&optional hint)
  "Pin and return the window for the name column width, using HINT."
  (let ((window (tired--width-window hint)))
    (when (memq window (get-buffer-window-list (current-buffer) nil t))
      (setq tired--width-window window))
    window))

(defun tired--schedule-size-redraw (&optional delay)
  "Redraw the listing after DELAY seconds to queue a deferred size or count."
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
  "Queue the element counts that the windows of the listing show."
  (when (and tired--elements-queue-function
             (tired--size-window-p))
    (funcall tired--elements-queue-function)))

(defun tired--window-buffer-changed (window)
  "Redraw the listing after WINDOW starts to show it."
  (when (eq (window-buffer window) (current-buffer))
    (when tired--expand-fits-pending
      (tired--schedule-expand-all window))
    (when (or tired--size-deferred tired--elements-deferred)
      (tired--schedule-size-redraw 0))))

(defun tired--size-cell (row)
  "Return the size column string for ROW."
  (declare (side-effect-free t))
  (let ((size (if (tired-section-p row)
                  (tired-section-size row)
                (tired--shown-size row))))
    (if (integerp size) (file-size-human-readable size) "")))

(defun tired--size-column (row)
  "Return the size cell for ROW, painted with `tired-file-size'."
  (declare (side-effect-free t))
  (let ((text (tired--size-cell row)))
    (if (string-empty-p text)
        text
      (propertize text 'face 'tired-file-size
                  'font-lock-face 'tired-file-size))))

(defun tired--elements-show (row)
  "Return the element count that ROW shows, or nil."
  (if (tired-section-p row)
      (tired-section-count row)
    (if tired--elements-value-function
        (funcall tired--elements-value-function row)
      nil)))

(defun tired--elements-cell (row)
  "Return the Elements cell for ROW."
  (let ((count (tired--elements-show row)))
    (if (integerp count) (number-to-string count) "")))

;;; Columns, header and mode line

(defun tired--mode-expected (entry)
  "Return the permission bits that the type of ENTRY expects."
  (declare (pure t) (side-effect-free t))
  (pcase (tired-entry-type entry)
    ('file #o644)
    ('directory #o755)
    ('symlink #o777)))

(defun tired--mode-expected-p (entry modes)
  "Return non-nil when ENTRY expects exactly the bits in MODES."
  (declare (pure t) (side-effect-free t))
  (and (stringp modes)
       (let ((expected (tired--mode-expected entry)))
         (and expected (= expected (tired--mode-octal modes))))))

(defun tired--mode-cell (entry)
  "Return the Mode column string for ENTRY."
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
             (tired--face-properties 'dired-ignored)))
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
                                  'dired-perm-write)
                                 cell))
          (setq index (+ index 3)))
        cell)))))

(defconst tired--short-date-format "%y%m%d%H%M"
  "Format string of the ten digits that `tired-short-date' prints.")

(defun tired--format-time (format time &optional zone)
  "Return FORMAT applied to TIME, passing ZONE to `format-time-string'."
  (declare (side-effect-free t))
  (format-time-string format time zone))

(defun tired--date-expected-p (entry)
  "Return non-nil when the Modified cell of ENTRY holds no date."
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
  "Return the format string that the Modified column prints."
  (declare (side-effect-free t))
  (if tired-short-date tired--short-date-format tired-date-format))

(defun tired--date-text (mtime)
  "Return the Modified cell text that MTIME prints, without a face."
  (declare (side-effect-free t))
  (tired--format-time (tired--modified-format) mtime))

(defun tired--date-cell (entry)
  "Return the Modified column string for ENTRY."
  (declare (side-effect-free t))
  (let ((mtime (tired-entry-mtime entry)))
    (cond
     ((null mtime) "")
     (t
      (let ((cell (tired--date-text mtime)))
        (cond
         ((or (text-property-not-all 0 (length cell) 'face nil cell)
              (text-property-not-all 0 (length cell) 'font-lock-face nil cell))
          cell)
         ((tired--date-expected-p entry)
          (apply #'propertize cell
                 (tired--face-properties 'dired-ignored)))
         (t
          (let ((cell (apply #'propertize cell
                             (tired--face-properties 'tired-date))))
            (when tired-short-date
              (add-text-properties
               0 6 (tired--face-properties '(tired-date tired-date-day))
               cell))
            cell))))))))

(defun tired--row (row depth)
  "Return the tabulated list row for ROW at DEPTH."
  (cond
   ((null row) (vector "" "" "" "" ""))
   ((tired-section-p row)
    (vector (concat (make-string (* 2 depth) ?\s)
                    (tired--section-cell row))
            (tired--size-column row)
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
  "Return `tabulated-list-entries' for the current listing."
  (mapcar (lambda (row)
            (list (car row) (tired--row (car row) (cdr row))))
          (tired--visible-rows)))

(defun tired--column-sort-keymap (key)
  "Return a key map that sorts the listing by KEY."
  (declare (side-effect-free t))
  (let ((map (make-sparse-keymap))
        (command (lambda () (interactive) (tired--sort-by-column key))))
    (define-key map [header-line mouse-1] command)
    ;; `follow-link' can turn a click into a drag event.  Bind the
    ;; second button too, so the header sorts either way.
    (define-key map [header-line mouse-2] command)
    map))

(defun tired--sort-indicator ()
  "Return the character that marks the current sort direction."
  (declare (side-effect-free t))
  (if tired--sort-flip
      tabulated-list-gui-sort-indicator-desc
    tabulated-list-gui-sort-indicator-asc))

(defun tired--column-label (label key)
  "Return LABEL with a direction indicator when KEY is the sort key."
  (declare (side-effect-free t))
  (propertize (if (eq key tired--sort-key)
                  (concat label (format " %c" (tired--sort-indicator)))
                label)
              'keymap (tired--column-sort-keymap key)
              'mouse-face 'header-line-highlight
              'help-echo "mouse-1: sort by this column"))

(defun tired--modified-places ()
  "Return the places the Modified column takes."
  (declare (side-effect-free t))
  (string-width (tired--format-time (tired--modified-format) 0)))

(defun tired--fixed-column-width ()
  "Return the width of the columns that keep their size."
  (declare (side-effect-free t))
  (+ 23 (tired--modified-places) (if tired-short-mode 4 10)))

(defun tired--name-column-width (&optional window)
  "Return the width of the name column for WINDOW."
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
  "Return `tabulated-list-format' for the sort state with NAME-WIDTH."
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
  "Return TEXT with every percent sign doubled."
  (declare (pure t) (side-effect-free t))
  (replace-regexp-in-string "%" "%%" text t t))

(defun tired--header-title ()
  "Return the listing state shown in the header line."
  (declare (side-effect-free t))
  (let ((parts '()))
    (when tired--narrowed
      (push "[narrowed]" parts))
    (when tired--hide-dotfiles
      (push "[dotfiles hidden]" parts))
    (mapconcat #'identity (nreverse parts) "  ")))

(defun tired--count-hidden ()
  "Return the number of entries that `tired-hidden-regexps' matches."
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
  "Return the `tired-mode' mode line string."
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
  "Rebuild the Tired part of the mode line and install it."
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
  "Return a value that changes when the active region changes."
  (declare (side-effect-free t))
  (when (region-active-p)
    (list (region-beginning) (region-end))))

(defun tired--mode-line-maybe-update ()
  "Rebuild the mode line when the active region changed."
  (unless (equal (tired--region-signature) tired--mode-line-region)
    (tired--update-mode-line)))

;;; Point and path answers

(defun tired--row-at-point ()
  "Return the row at point, or nil when there is none."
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
  "Return the displayed name of ROW without indentation and decoration."
  (let ((cell (tired--row-name-cell row)))
    (cond
     ((and (tired-entry-p row)
           (eq (tired-entry-type row) 'symlink))
      (string-remove-suffix (tired--symlink-suffix row) cell))
     ((and (tired-entry-p row) (tired-entry-dirp row))
      (string-remove-suffix "/" cell))
     (t cell))))

(defun tired--name-region-at (row columns start end)
  "Return the name region of ROW in COLUMNS between START and END."
  (when (and row columns)
    (let* ((cell (aref columns 0))
           (indent (- (length cell) (length (tired--row-name-cell row))))
           (from (+ start indent))
           (to (min (+ from (length (tired--name-text row))) end)))
      (when (and (<= start from) (<= from to))
        (cons from to)))))

(defun tired--name-region ()
  "Return the buffer region that shows the name of the row on this line."
  (let ((row (tired--row-at-point))
        (columns (tabulated-list-get-entry)))
    (when (and row columns)
      (tired--name-region-at row columns
                             (line-beginning-position) (line-end-position)))))

(defun tired--name-component-regions (row region)
  "Return (START . END) conses for the name components of ROW in REGION."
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
  "Return the absolute name of the chain component of ROW at INDEX."
  (declare (pure t) (side-effect-free t))
  (let* ((name (tired-entry-name row))
         (count (1+ (seq-count (lambda (char) (eq char ?/)) name)))
         (path (tired-entry-path row)))
    (dotimes (_ (- count 1 index))
      (setq path (directory-file-name (file-name-directory path))))
    path))

(defun tired--chain-name-at-point ()
  "Return (BOUNDS . PATH) for the chain component at point, or nil."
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
  "Return the buffer region that shows the name of the row at point."
  (if-let* ((chain (tired--chain-name-at-point)))
      (car chain)
    (let ((region (tired--name-region)))
      (when (and region
                 (<= (car region) (point))
                 (<= (point) (cdr region)))
        region))))

(defun tired--link-region ()
  "Return the buffer region that shows the target of the link on this line."
  (when-let* ((row (tired--row-at-point))
              ((tired-entry-p row))
              ((eq (tired-entry-type row) 'symlink))
              (name (tired--name-region)))
    (let* ((printed (- (length (tired--symlink-suffix row))
                       (length tired--link-arrow)))
           (start (+ (cdr name) (length tired--link-arrow))))
      (cons start (min (+ start printed) (line-end-position))))))

(defun tired--link-bounds ()
  "Return the buffer region of the link target under point, or nil."
  (when-let* ((region (tired--link-region)))
    (when (and (<= (car region) (point))
               (<= (point) (cdr region)))
      region)))

(defun tired--link-path (entry)
  "Return the absolute target path of the symbolic link ENTRY, or nil."
  (declare (pure t) (side-effect-free t))
  (when-let* ((link (tired-entry-link entry)))
    (expand-file-name link (file-name-directory (tired-entry-path entry)))))

(defun tired--filename-bounds ()
  "Return the buffer region that shows the file name at point, or nil."
  (or (tired--name-bounds) (tired--link-bounds)))

(defun tired--filename-at-point ()
  "Return the absolute name of the row at point, or nil."
  (if-let* ((chain (tired--chain-name-at-point)))
      (cdr chain)
    (when-let* ((row (tired--row-at-point)))
      (if (tired--link-bounds)
          (tired--link-path row)
        (when (tired--name-bounds)
          (tired--row-path row))))))

(defun tired-path-at-point ()
  "Return the absolute path that the row at point stands for."
  (declare (side-effect-free t))
  (or (cdr-safe (tired--chain-name-at-point))
      (when-let* ((row (tired--row-at-point)))
        (tired--row-path row))
      tired--directory
      default-directory))

(defun tired-directory-at-point ()
  "Return the directory that the row at point stands for."
  (declare (side-effect-free t))
  (if-let* ((path (tired-path-at-point)))
      (if (file-directory-p path)
          (file-name-as-directory path)
        (file-name-directory path))
    default-directory))

(defun tired-with-directory-at-point (function)
  "Call FUNCTION with `default-directory' from the row at point."
  (declare (indent 0))
  (let ((default-directory (tired-directory-at-point)))
    (funcall function)))

(defun tired-run-at-point (command)
  "Run COMMAND in the directory that the row at point stands for."
  (declare (modes tired-mode))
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
  "Return the selected entries in display order."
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
  "Return the byte count that ENTRY adds to a total."
  (declare (side-effect-free t))
  (cond
   ((not (tired-entry-dirp entry)) (or (tired-entry-size entry) 0))
   ((tired--size-skip-p (tired-entry-path entry) entry) 0)
   (t (or (tired--directory-total (tired-entry-path entry)) 0))))

(defun tired--entries-size (entries)
  "Return the total size of ENTRIES in bytes."
  (declare (side-effect-free t))
  (let ((total 0))
    (dolist (entry entries total)
      (setq total (+ total (tired--entry-size entry))))))

(defun tired--selection-size ()
  "Return the total size of the selected entries in bytes."
  (tired--entries-size
   (mapcar #'cdr (tired--entries-for-paths tired--selection t))))

(defun tired--selection-targets ()
  "Return the entries a command acts on."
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
  "Return the entries a command acts on, and commit an active region."
  (tired--commit-region)
  (tired--selection-targets))

(defun tired--commit-region ()
  "Turn the active region into the transient selection."
  (when (and (use-region-p) (null tired--selection))
    (let ((entries (tired--region-entries)))
      (when entries
        (tired--set-selection (mapcar #'tired-entry-path entries))
        (tired--selection-changed)))))

(defun tired--display-entry-table (&optional all-rows)
  "Return a table of listed paths to entries, with ALL-ROWS for hidden rows."
  (let ((table (make-hash-table :test #'equal)))
    (dolist (row (tired--display-rows (not all-rows)) table)
      (let ((entry (car row)))
        (when (tired-entry-p entry)
          (puthash (tired-entry-path entry) entry table))))))

(defun tired--region-entries ()
  "Return the entries inside the active region, or nil."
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
  "Return (PATH . ENTRY) conses for PATHS, with ALL-ROWS including hidden rows."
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
  "Return the listed entry for PATH, or nil."
  (or (tired--parent-entry-for-path path)
      (gethash path (tired--display-entry-table))
      (tired--collapsed-entry-for-path path)))

(defun tired--set-selection (paths)
  "Set the transient selection to PATHS and rebuild its lookup table."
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
  "Return SELECTION without paths that no longer exist in the listing."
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
          (overlay-put overlay 'face '(dired-marked (:extend t)))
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
  "Start the deletion countdown again, or stop it."
  (tired--stop-delete-timer)
  (when (and (numberp tired-delete-delay)
             (> tired-delete-delay 0)
             tired--flagged-deletion)
    (setq tired--delete-timer
          (run-at-time tired-delete-delay nil
                       #'tired--delete-flagged (current-buffer)))))

(defun tired--apply-flag-overlays ()
  "Highlight every entry that waits for a delayed `tired-delete'."
  (remove-overlays (point-min) (point-max) 'tired--flagged-deletion t)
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
              (overlay-put overlay 'face '(dired-flagged (:extend t)))
              (overlay-put overlay 'tired--flagged-deletion t)
              (overlay-put overlay 'evaporate t))))
        (forward-line 1)))))

(defun tired--selection-changed ()
  "Repaint the selection and rebuild what reads it."
  (tired--apply-selection-overlays)
  (tired--restart-delete-timer)
  (tired--update-mode-line))

(defun tired--set-flags (paths)
  "Set the deletion flag set to PATHS and repaint the listing."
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
  "Flag PATHS for the delayed deletion of `tired-delete'."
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
  "Drop PATHS from the deletion flag set."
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
  "Drop every flagged path that left the disk."
  (let ((kept (seq-filter (lambda (path)
                            (or (file-exists-p path) (file-symlink-p path)))
                          tired--flagged-deletion)))
    (unless (= (length kept) (length tired--flagged-deletion))
      (tired--set-flags kept)
      (unless kept
        (tired--stop-delete-timer)))))

(defun tired--forward-past-flags ()
  "Move point to the next row that waits for no delayed deletion."
  (forward-line 1)
  (while (and (not (eobp))
              (let ((row (tired--row-at-point)))
                (and (tired-entry-p row)
                     (tired--flagged-deletion-p (tired-entry-path row)))))
    (forward-line 1))
  (when (eobp)
    (goto-char (or (tired--last-row-position) (point-min)))))

(defun tired--clear-selection ()
  "Clear the transient selection and the active region."
  (tired--set-selection nil)
  (deactivate-mark)
  (tired--selection-changed))

(defun tired--delete-flagged (buffer)
  "Remove the flagged paths for BUFFER's delayed `tired-delete' countdown."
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
  "Move point to the chain component of ROW that names PATH."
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
  "Move point to the line showing PATH."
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
  "Move point to the line showing PATH, expanding the directories it needs."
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
  "Return non-nil when two printed rows can show one file."
  (declare (side-effect-free t))
  (and tired-extra-row-functions
       (hash-table-p tired--inserted)
       (> (hash-table-count tired--inserted) 0)))

(defun tired--row-rank (position)
  "Return the number of listed rows above POSITION that show its row."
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
  "Move point to ROW's line and return non-nil if found, using RANK."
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
  "Move point to ROW's line when listed, using RANK."
  (when (or (tired-entry-p row) (tired-section-p row))
    (tired--goto-row row rank)))

(defun tired--restore-mark (row below &optional rank)
  "Restore the mark to ROW's line, or below the last row with BELOW, using RANK."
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
  "Return the skipped paths of every cached collapse."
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
  "Return the paths that need a file notification watch."
  (declare (side-effect-free t))
  (tired--read-set-paths (tired--listing-read-set)))

(defun tired--listing-affected-p (paths)
  "Return non-nil when the current listing reads one of PATHS."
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
  "Return non-nil when the current buffer may watch its paths."
  (declare (side-effect-free t))
  (and tired-auto-revert
       (or tired-auto-revert-remote
           (not (file-remote-p (or tired--directory
                                   default-directory))))))

(defun tired--sync-watches ()
  "Add missing watches and remove watches for vanished paths."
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
  "Refresh BUFFER after a file change."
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
  "Handle file notification EVENT by scheduling a refresh."
  (let ((file (nth 2 event)))
    (unless (and file (string-prefix-p ".#" (file-name-nondirectory file)))
      (tired--schedule-revert))))

(defun tired-toggle-auto-revert ()
  "Toggle automatic refresh of the current buffer."
  (declare (modes tired-mode))
  (interactive)
  (setq-local tired-auto-revert (not tired-auto-revert))
  (tired--sync-watches)
  (tired--update-mode-line)
  (message "Auto-revert %s" (if (tired--auto-revert-enabled-p) "on" "off")))

;;; Redraw, refresh and motion

(defun tired--point-position (window)
  "Return the position whose row a redraw treats as point for WINDOW."
  (declare (side-effect-free t))
  (if (and (window-live-p window)
           (not (eq window (selected-window)))
           (eq (window-buffer window) (current-buffer)))
      (window-point window)
    (point)))

(defun tired--row-position (row &optional rank)
  "Return the buffer position of ROW's line, using RANK."
  (save-excursion
    (when (tired--goto-row row rank)
      (point))))

(defun tired--row-name-position (row offset &optional rank)
  "Return ROW's name position OFFSET characters in, using RANK."
  (save-excursion
    (when (tired--goto-row row rank)
      (tired--goto-name-offset offset)
      (point))))

(defun tired--window-views ()
  "Return one view per window that shows the listing."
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
  "Put every window in VIEWS back to the view it showed before a reprint."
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
  "Redraw the listing for WINDOW, unless an edit owns the buffer text."
  (unless tired--name-edit
    (tired--redraw-buffer window)))

(defun tired--redraw-buffer (&optional window)
  "Redraw the listing from cached entries for WINDOW."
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
  "Return non-nil when WINDOW shows a listing that needs another width."
  (declare (side-effect-free t))
  (/= (window-width (tired--width-window window))
      (or tired--name-column-window-width 0)))

(defun tired--window-size-changed (frame)
  "Redraw Tired listings in the windows of FRAME."
  (dolist (window (window-list frame 'nomini))
    (with-current-buffer (window-buffer window)
      (when (and (derived-mode-p 'tired-mode)
                 tired--directory
                 (tired--width-changed-p window))
        (tired--redraw window)))))

(add-hook 'window-size-change-functions #'tired--window-size-changed)

(defun tired--forget-inserted (directory &optional branch)
  "Remove DIRECTORY and its inserted descendants from the listing in BRANCH."
  (let ((base (tired--path-key directory)))
    (dolist (path (tired--forget-open 'inserted directory branch))
      (unless (tired--inserted-anywhere-p path)
        (remhash path tired--tables)))
    (tired--forget-chains base)))

(defun tired--forget-open-state (path)
  "Drop every branch's open state at or below PATH."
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
  "Return a hash table of the entries of every directory the listing reads."
  (declare (side-effect-free t))
  (let ((tables (make-hash-table :test #'equal)))
    (dolist (directory (tired--read-set-directories
                        (tired--listing-read-set)))
      (when (file-directory-p directory)
        (when-let* ((table (tired--read-entries directory t)))
          (puthash directory table tables))))
    tables))

(defun tired--tables-equal-p (first second)
  "Return non-nil when FIRST and SECOND hold the same entries."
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
  "Return non-nil when the entry tables FIRST and SECOND agree."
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
  "Drop cached state that a fresh read of the listing invalidates."
  (setq tired--collapse-generation (1+ tired--collapse-generation))
  (tired--magic-handler-clear)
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
  "Read the root and inserted directories, reusing TABLES when given."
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
  "Reload the listing from disk and redraw the buffer."
  (declare (modes tired-mode))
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
  "Revert the buffer by refreshing the listing."
  (tired-refresh))

(defun tired-up-directory ()
  "Open the parent of the current directory."
  (declare (modes tired-mode))
  (interactive)
  (unless tired--directory
    (user-error "Not in a Tired buffer"))
  (tired (file-name-directory (directory-file-name tired--directory))))

(defun tired--beginning-of-name ()
  "Move point to the first character of the name on the current line."
  (beginning-of-line)
  (when (tired--row-at-point)
    (skip-chars-forward " "))
  (point))

(defun tired--name-offset (&optional position)
  "Return the distance from the start of the name to POSITION."
  (save-excursion
    (when position
      (goto-char position))
    (- (point) (tired--beginning-of-name))))

(defun tired--goto-name-offset (offset)
  "Move point OFFSET characters past the first character of the name."
  (let ((start (tired--beginning-of-name)))
    (goto-char (if (tired--row-at-point)
                   (max start
                        (min (+ start (or offset 0))
                             (line-end-position)))
                 start))))

(defun tired--redraw-at-name ()
  "Redraw the listing and put point at the start of the name it shows."
  (tired--redraw)
  (tired--beginning-of-name))

(defun tired--line-motion (lines)
  "Move point LINES rows and place it inside the name."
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
  "Move point ARG lines down and put it inside the name."
  (declare (modes tired-mode))
  (interactive "^p")
  (tired--line-motion (or arg 1))
  (setq tired--copy-name-absolute nil))

(defun tired-previous-line (&optional arg)
  "Move point ARG lines up and put it inside the name."
  (declare (modes tired-mode))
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
  "Return non-nil when POSITION stands on the empty line below the last row."
  (declare (side-effect-free t))
  (and (> (point-max) (point-min))
       (= position (point-max))))

(defun tired--goto-line (line)
  "Move point to the start of line LINE, clamped to the last row."
  (goto-char (point-min))
  (forward-line (1- (max 1 line)))
  (when (eobp)
    (when-let* ((last (tired--last-row-position)))
      (goto-char last))))

(defun tired-goto-last-entry (&optional count)
  "Move point to the last row, or to line COUNT when given."
  (declare (modes tired-mode))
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
  "Run FUNCTION on every target entry, then redraw once."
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
  "Insert the children of DIRECTORY below BRANCH into the listing."
  (unless (file-directory-p directory)
    (user-error "Not a directory: %s" directory))
  (let ((key (tired--path-key directory)))
    (tired--set-inserted key t branch)
    (puthash key (tired--read-entries key) tired--tables)))

;;; Whole-tree expansion

(defun tired--row-budget (window)
  "Return the number of listing rows that fit the body of WINDOW."
  (declare (side-effect-free t))
  (let ((height (window-body-height window t))
        (line (with-selected-frame (window-frame window)
                (default-line-height))))
    (if (and (numberp height) (numberp line) (> line 0))
        (max 0 (floor height line))
      0)))

(defun tired--trial-hidden-p (entry)
  "Return non-nil when the whole-tree fill leaves ENTRY collapsed."
  (declare (side-effect-free t))
  (let ((name (tired-entry-name entry)))
    (or (tired--hidden-name-p name)
        (and tired-hide-dotfiles (string-prefix-p "." name)))))

(defun tired--expandable-row-p (row branch)
  "Return non-nil when the whole-tree fill expands ROW below BRANCH."
  (declare (side-effect-free t))
  (let ((entry (car row)))
    (and (tired--directory-entry-p entry)
         (not (tired--entry-remote-p entry))
         (not (tired--trial-hidden-p entry))
         (not (tired--inserted-p (tired-entry-path entry) branch)))))

(defun tired--insert-directory-quiet (entry branch)
  "Insert the children of directory ENTRY below BRANCH."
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
  "Take the rows of insert KEY out of the listing again."
  (let ((path (tired--forget-open-key 'inserted key)))
    (unless (tired--inserted-anywhere-p path)
      (remhash path tired--tables))))

(defun tired--listing-within-p (limit)
  "Return non-nil when the listing holds at most LIMIT rows."
  (catch 'tired--row-overflow
    (tired--display-rows t limit)
    t))

(defun tired--frontier-rows (limit &optional refused)
  "Return the shallowest expandable rows up to LIMIT, skipping REFUSED."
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
  "Fill the listing one depth at a time while it holds at most LIMIT rows."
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
  "Uninsert the newest directories of JOURNAL, at most COUNT of them."
  (let ((remaining journal))
    (dotimes (_ count)
      (when remaining
        (tired--uninsert-directory (car remaining))
        (setq remaining (cdr remaining))))
    remaining))

(defun tired--printed-overflow (window)
  "Return the number of rows that the printed listing overflows WINDOW by."
  (declare (side-effect-free t))
  (let ((height (window-body-height window t))
        (line (with-selected-frame (window-frame window)
                (default-line-height)))
        (pixels (cdr (window-text-pixel-size window (point-min) (point-max)))))
    (when (and (numberp height) (numberp line) (> line 0)
               (> pixels height))
      (max 1 (ceiling (- pixels height) line)))))

(defun tired--fill-and-fit (window)
  "Fill the listing of the current buffer to the body of WINDOW."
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
  "Fill BUFFER with every subdirectory that WINDOW can hold."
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
  "Try the whole-tree expansion once a window shows the listing."
  (when (and tired-expand-all-if-fits
             (not tired--expand-fits-done))
    (let ((window (car (get-buffer-window-list (current-buffer) nil t))))
      (if window
          (tired--expand-all-in-buffer (current-buffer) window)
        (setq tired--expand-fits-pending t)))))

(defun tired--schedule-expand-all (window)
  "Arrange one whole-tree attempt for WINDOW after this redisplay."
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
  "Run FUNCTION on every target entry with the branch that prints it."
  (let* ((point-branch (tired--row-branch))
         (table (tired--row-branches-by-path)))
    (tired--apply-to-rows
     (lambda (entry)
       (funcall function entry
                (tired--branch-for-entry entry table point-branch))))))

(defun tired--expand-path (path &optional branch)
  "Record PATH as expanded below BRANCH, so its sections show."
  (unless (tired-file-handler path)
    (user-error "No section handler for %s"
                (file-name-nondirectory path)))
  (unless (tired-file-sections path)
    (user-error "No sections in %s" (file-name-nondirectory path)))
  (tired--set-expanded path t branch))

(defun tired--collapse-path (path &optional branch)
  "Record PATH as collapsed below BRANCH, so its sections hide."
  (unless (tired--expanded-p path branch)
    (user-error "%s is not expanded" (file-name-nondirectory path)))
  (tired--set-expanded path nil branch))

(defun tired-insert-subdir (&optional directory)
  "Insert target directory children, or only DIRECTORY when given."
  (declare (modes tired-mode))
  (interactive)
  (if directory
      (progn
        (tired--insert-directory directory (tired--row-branch))
        (tired--redraw-at-name))
    (tired--apply-to-rows-per-branch
     (lambda (entry branch)
       (tired--insert-directory (tired-entry-path entry) branch)))))

(defun tired-remove-subdir ()
  "Remove the inserted children of every target directory."
  (declare (modes tired-mode))
  (interactive)
  (tired--apply-to-rows-per-branch
   (lambda (entry branch)
     (unless (and (tired--directory-entry-p entry)
                  (tired--inserted-p (tired-entry-path entry) branch))
       (user-error "No inserted directory: %s" (tired-entry-path entry)))
     (tired--forget-inserted (tired-entry-path entry) branch))))

(defun tired-expand-file (&optional path)
  "Show target files' sections, or only PATH when given."
  (declare (modes tired-mode))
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
  "Hide target files' sections, or only PATH when given."
  (declare (modes tired-mode))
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
  "Return the open-state kind of ROW, or nil."
  (cond
   ((tired-section-p row) 'section)
   ((tired--directory-entry-p row) 'directory)
   ((and (tired-entry-p row)
         (tired-file-handler (tired-entry-path row)))
    'file)
   (t nil)))

(defun tired--toggle-tree (entry branch)
  "Toggle the subtree of ENTRY alone below BRANCH."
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
  "Insert, expand or fold the target rows."
  (declare (modes tired-mode))
  (interactive)
  (let ((row (tired--row-at-point)))
    (if (and (tired-section-p row)
             (null tired--selection)
             (not (use-region-p)))
        (tired--toggle-fold row (tired--row-branch))
      (tired--apply-to-rows-per-branch #'tired--toggle-tree))))

(defun tired--row-depth-at (position)
  "Return the printed depth of the row at POSITION, or nil."
  (save-excursion
    (goto-char position)
    (let ((row (tired--row-at-point))
          (columns (tabulated-list-get-entry)))
      (when (and row columns)
        (/ (- (length (aref columns 0))
              (length (tired--row-name-cell row)))
           2)))))

(defun tired--enclosing-fold-position (depth)
  "Return the position of the nearest row above point below DEPTH."
  (save-excursion
    (let (found)
      (while (and (not found) (zerop (forward-line -1)))
        (let ((here (tired--row-depth-at (point))))
          (when (and here (< here depth))
            (setq found (point)))))
      found)))

(defun tired--close-fold (row branch)
  "Hide the children of ROW below BRANCH."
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
  "Close the fold that holds the row at point and land on its row."
  (declare (modes tired-mode))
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
  "Return a bookmark record for the current Tired buffer."
  (declare (side-effect-free t))
  (list (abbreviate-file-name tired--directory)
        (cons 'handler #'tired-bookmark-jump)
        (cons 'directory tired--directory)
        (cons 'tired-filter tired--filter)))

(defun tired-bookmark-jump (bookmark)
  "Jump to the Tired buffer described by BOOKMARK."
  (let ((buffer (tired (bookmark-prop-get bookmark 'directory))))
    (when (assq 'tired-filter bookmark)
      (with-current-buffer buffer
        (tired--apply-filter (bookmark-prop-get bookmark 'tired-filter))))
    buffer))

(defun tired--toggle-selection (paths)
  "Toggle the membership of every path in PATHS in the selection."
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
  "Toggle the entry at point in the selection."
  (declare (modes tired-mode))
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
  (declare (modes tired-mode))
  (interactive)
  (tired-select-toggle)
  (forward-line 1))

(defun tired-select-none-at-point ()
  "Remove the entry at point from the selection, then move down."
  (declare (modes tired-mode))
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
  "Toggle the selection of every visible entry."
  (declare (modes tired-mode))
  (interactive)
  (tired--toggle-selection
   (mapcar #'tired-entry-path (tired--visible-entries))))

(defun tired-select-extension ()
  "Add every visible file that shares the extension of point."
  (declare (modes tired-mode))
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
  "Clear the transient selection, the active region and every flag."
  (declare (modes tired-mode))
  (interactive)
  (tired--clear-flags)
  (tired--clear-selection))

(defun tired-select-invert ()
  "Invert the selection over the visible entries."
  (declare (modes tired-mode))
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
  "Show only the selected entries and the directories that contain them."
  (declare (modes tired-mode))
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
  (declare (modes tired-mode))
  (interactive)
  (tired--set-narrowed nil)
  (tired--redraw))

(defun tired-toggle-narrow ()
  "Narrow the listing to the selection, or widen it."
  (declare (modes tired-mode))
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
  "Return the sort state of the listing, or nil."
  (declare (side-effect-free t))
  (let ((parts (cons tired--sort-key (and tired--sort-flip t))))
    (seq-find (lambda (state)
                (equal (tired--sort-state-parts state) parts))
              tired-sort-states)))

(defun tired--sort-step (step)
  "Move STEP places along `tired-sort-states' and apply that state."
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
  "Apply the sort state at INDEX in `tired-sort-states'."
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
  "Sort the listing by COLUMN, starting opposite with REVERSE."
  (if (eq column tired--sort-key)
      (setq tired--sort-flip (not tired--sort-flip))
    (setq tired--sort-key column
          tired--sort-flip (and reverse t)))
  (tired--redraw))

(defun tired-sort (&optional argument)
  "Cycle the listing through `tired-sort-states', with ARGUMENT as prefix."
  (declare (modes tired-mode))
  (interactive "P")
  (let ((step (and argument (prefix-numeric-value argument))))
    (cond ((null step) (tired--sort-step 1))
          ((< step 0) (tired--sort-step step))
          (t (tired--sort-select step)))))

(defun tired-sort-backward ()
  "Cycle the listing through `tired-sort-states' in reverse."
  (declare (modes tired-mode))
  (interactive)
  (tired--sort-step -1))

(defun tired--filter-cancel-timer ()
  "Cancel a pending filter redraw, if one waits."
  (when (timerp tired--filter-timer)
    (cancel-timer tired--filter-timer)
    (setq tired--filter-timer nil)))

(defun tired--filter-flush (filter)
  "Cancel a pending filter redraw and apply FILTER at once."
  (tired--filter-cancel-timer)
  (tired--apply-filter filter))

(defun tired--apply-filter (filter)
  "Set `tired--filter' to FILTER and redraw the listing."
  (tired--filter-cancel-timer)
  (setq tired--filter (unless (or (null filter) (string-empty-p filter)) filter))
  (tired--redraw))

(defun tired--filter-changed (origin)
  "Apply the current minibuffer text as the filter of ORIGIN."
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
  "Clear the name filter when the next command counts as a quit."
  (when (and tired--filter (memq this-command tired-filter-quit-commands))
    (condition-case nil
        (tired--apply-filter nil)
      (quit nil)
      (error nil))))

(defun tired-filter ()
  "Narrow the listing while typing a filter."
  (declare (modes tired-mode))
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
  (declare (modes tired-mode))
  (interactive)
  (tired--apply-filter nil))

(defun tired-toggle-dotfiles ()
  "Toggle the display of entries whose name starts with a dot."
  (declare (modes tired-mode))
  (interactive)
  (setq tired--hide-dotfiles (not tired--hide-dotfiles))
  ;; A dotfile link ends a chain, so the cached chains follow the toggle.
  (setq tired--collapse-cache (make-hash-table :test #'equal))
  (tired--redraw))

(defun tired-toggle-hidden ()
  "Toggle the display of entries that `tired-hidden-regexps' hides."
  (declare (modes tired-mode))
  (interactive)
  (setq tired--show-hidden (not tired--show-hidden))
  ;; A hidden link ends a chain, so the cached chains follow the toggle.
  (setq tired--collapse-cache (make-hash-table :test #'equal))
  (tired--redraw))

(defun tired-toggle-collapse ()
  "Toggle collapsing of single-entry directory chains in this buffer."
  (declare (modes tired-mode))
  (interactive)
  (setq-local tired-collapse-single-child
              (not tired-collapse-single-child))
  (setq tired--collapse-cache (make-hash-table :test #'equal))
  (tired--redraw)
  (message "Single-child collapse %s"
           (if tired-collapse-single-child "on" "off")))

(defun tired--copy-name-value (entry)
  "Return the name of ENTRY that `tired-copy-name' copies."
  (declare (side-effect-free t))
  (if tired--copy-name-absolute
      (abbreviate-file-name (tired-entry-path entry))
    (tired-entry-name entry)))

(defun tired-copy-name ()
  "Copy the names of the targets to the kill ring."
  (declare (modes tired-mode))
  (interactive)
  (tired--copy-targets #'tired--copy-name-value
                       (if tired--copy-name-absolute "path" "name"))
  (setq tired--copy-name-absolute (not tired--copy-name-absolute)))

(defun tired--copy-targets (function description)
  "Copy FUNCTION's result for each target entry, describing it as DESCRIPTION."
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
  (declare (modes tired-mode))
  (interactive)
  (tired--copy-targets #'tired-entry-path "path"))

(defun tired-copy-relative-path ()
  "Copy target paths relative to the shown directory."
  (declare (modes tired-mode))
  (interactive)
  (let ((directory tired--directory))
    (tired--copy-targets
     (lambda (entry)
       (file-relative-name (tired-entry-path entry) directory))
     "relative path")))

(defun tired--project-root ()
  "Return the project root of the shown directory."
  (let ((project (project-current nil tired--directory)))
    (unless project
      (user-error "No project at %s" tired--directory))
    (project-root project)))

(defun tired-copy-project-path ()
  "Copy target paths relative to the project root."
  (declare (modes tired-mode))
  (interactive)
  (let ((root (tired--project-root)))
    (tired--copy-targets
     (lambda (entry)
       (file-relative-name (tired-entry-path entry) root))
     "project path")))

(defun tired--visit-section (section &optional other-window)
  "Visit SECTION's file position, in another window with OTHER-WINDOW."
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
  "Visit SECTION's target, in another window with OTHER-WINDOW."
  (let ((action (tired-section-action section)))
    (cond
     ((null action)
      (tired--visit-section section other-window))
     ((consp action)
      (apply (car action) section
             (append (cdr action) (list other-window))))
     (t (funcall action section other-window)))))

(defun tired--open-entry (entry &optional other-window)
  "Visit ENTRY, in another window when OTHER-WINDOW is non-nil."
  (if (tired-section-p entry)
      (tired--open-section entry other-window)
    (let ((path (tired-entry-path entry)))
      (if (file-directory-p path)
          (if other-window (tired-other-window path) (tired path))
        (if other-window
            (find-file-other-window path)
          (find-file path))))))

(defun tired-find-file (&optional other-window)
  "Visit the target entries, in another window when OTHER-WINDOW."
  (declare (modes tired-mode))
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
  "Visit ENTRY without decoding or format conversion."
  (let ((path (if (tired-section-p entry)
                  (tired-section-path entry)
                (tired-entry-path entry))))
    (if (file-directory-p path)
        (tired path)
      (find-file-literally path))))

(defun tired-find-file-literally ()
  "Visit the target entries literally."
  (declare (modes tired-mode))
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
  "Visit the target entries in another window."
  (declare (modes tired-mode))
  (interactive)
  (tired-find-file t))

(defun tired--click-row (event)
  "Return the row under the mouse click EVENT, or nil."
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
  "Visit the entry under the mouse click EVENT in another window."
  (declare (modes tired-mode))
  (interactive "e")
  (let ((row (tired--click-row event)))
    (unless row
      (user-error "No entry under the mouse"))
    (mouse-set-point event)
    (tired--open-entry row t)))

(defun tired-mouse-toggle (event)
  "Toggle the row under the mouse double click EVENT."
  (declare (modes tired-mode))
  (interactive "e")
  (unless (tired--click-row event)
    (user-error "No entry under the mouse"))
  (mouse-set-point event)
  (deactivate-mark)
  (tired-toggle-subdir))

(defun tired--click-selects-row (&rest _)
  "Return nil, so a click moves point and follows no link."
  (declare (pure t) (side-effect-free t))
  nil)

(defun tired-browse-url-of-file (&optional secondary)
  "Display target files in the browser, or the secondary one with SECONDARY."
  (declare (modes tired-mode))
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
  "Return a command that runs at POSITION and calls COMMAND."
  (declare (pure t) (side-effect-free t))
  (lambda ()
    (interactive)
    (when (integer-or-marker-p position)
      (goto-char (min position (point-max))))
    (call-interactively command)))

(defun tired-context-menu (menu click)
  "Populate MENU with the Tired commands for CLICK."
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
  "Menu for `tired-mode'."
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
  "Major mode for editing a directory as a tabulated list."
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
