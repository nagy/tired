# AGENTS.md — tired

## Purpose

A directory editor on `tabulated-list-mode`.  Entries come from
`directory-files-and-attributes`, never from `ls -l` output.  A row is
a `tired-entry` or a `tired-section`, where a section belongs to a file
that a handler can read.  A user command, a key and a lisp caller stay
the same because `tired.el` requires every library.

Minimum Emacs 31.1, because `tabulated-list-print-entry` wants a vector
row there.  `README.org` holds the user view and `docs/adr/` the
reasons.

## Layout

- `tired.el` — entry point: commentary, the five requires, the public
  commands (`tired`, `tired-other-window`, `tired-noselect`,
  `tired-find-file-mode`, `tired-jump`, `tired-project`,
  `tired-magit-status`, `tired-clear-caches`, `tired-compute-sizes`),
  the evil hook
- `tired-queue.el` — the idle job queue that the size walks and the
  element counts ride: the job record, the queue tables, the pass, its
  timer chain and the reprint
- `tired-core.el` — entries, section framework, display, selection,
  redraw, watches, the size caches, the whole-tree level fill,
  `tired-mode`, and the point
  accessors `tired-directory-at-point`, `tired-path-at-point`,
  `tired-with-directory-at-point` and `tired-run-at-point`
- `tired-parquet.el` — the Thrift compact reader, the Parquet footer
  location, the `FileMetaData` and `SchemaElement` readers, and the
  schema tree that a footer carries
- `tired-pmtiles.el` — the PMTiles header, metadata range and vector
  layer reader
- `tired-sections.el` — the Org, Emacs Lisp, Rust, Python, Go,
  Markdown, Cargo, KiCad schematic, SQLite, Parquet, PMTiles and tar
  handlers
- `tired-elements.el` — the Elements column, its dissector hook and the
  global count caches
- `tired-file-ops.el` — copy, move, rename, delete, undo and redo, mkdir,
  touch, shell, and the in-place name edit
- `tired-export.el` — the CSV, text and `rclone lsjson` exports and
  their read-only buffers
- `tired-evil.el` — optional evil bindings
- `tired-nixos.el` — optional rows for the packages of the flake in the
  listed root directory, through nixos.el
- `test/` — the ERT suites.  `tired-test-helper.el` holds the shared
  fixtures, helpers and setup, and `tired-core-test.el`,
  `tired-sections-test.el`, `tired-elements-test.el`,
  `tired-parquet-test.el`, `tired-pmtiles-test.el`,
  `tired-file-ops-test.el`, `tired-export-test.el`,
  `tired-evil-test.el` and `tired-nixos-test.el` give one suite per
  library
- `flake.nix`, `README.org`, `GLOSSARY.md`, `docs/adr/`, `LICENSE`

Each library keeps a "Design notes" list in its `;;; Commentary:`.  Read
the notes of the file that you change.  This file holds only the rules
that span more than one file.

## Build and test

```sh
nix build                       # package
nix flake check                 # package + ERT suite + lint, relint and treefmt
nix develop                     # Emacs with evil and the grammars, git, gzip, zstd
nix fmt                         # nixfmt only
emacs --batch -L . -L test --eval '(setq byte-compile-error-on-warn t)' \
  -f batch-byte-compile *.el test/*.el
emacs --batch -L . -L test \
  $(printf -- "-l %s " test/*-test.el) \
  -f ert-run-tests-batch-and-exit
```

Run `nix flake check` before a commit.  A new file must be `git add`-ed
first, because the flake sources take git-tracked files alone.

- `packages.tired` (= `default`) comes from the shared `common` Emacs flake
  part.  The flake sets only what the header cannot: `buildRequires` holds
  evil and the tree-sitter Rust, Python, Go, Markdown and TOML grammars, so
  the wrapper's `treesit-extra-load-path` reaches the suite and a missing
  grammar skips its test instead of failing.  `checkInputs` puts `gzip` and
  `zstd` on the `PATH` of `checkPhase` for the archive and PMTiles fixtures,
  and `tests.byteCompile` compiles the suites with warnings as errors.
  `packageRequires` stays empty, so the metadata names no elisp dependency.
- The style gate is the part's `checks.lint`: `package-lint` on `tired.el` and
  `test/*.el` and `checkdoc` over every library and suite.  `checks.relint`
  is this repository's own, because the part runs no third program: it feeds
  every file to `relint` and gates on output, since relint exits 0 while it
  reports.
- Systems: `x86_64-linux`.  The grammars are ELF libraries, so the outputs
  stay tied to the platform they were built on.
- The version string is the header's `0.1.0` plus the part's
  `-unstable-<commit date>` suffix, so package.el, package-lint and the store
  path agree.

## Architecture

Dependencies point one way: `tired-queue`, `tired-parquet` and
`tired-pmtiles` require no sibling, `tired-core` requires
`tired-queue`, `tired-sections`, `tired-elements`, `tired-file-ops`
and `tired-export` require `tired-core`, `tired-sections` and
`tired-elements` also require `tired-parquet` and `tired-pmtiles`, and
`tired` requires the last five.  `tired-evil`
and `tired-nixos` require `tired`.  A call into
another library takes a `declare-function`, so no load-time dependency
forms, and a variable of another library takes a `defvar` with no
value, as `tired-python-section-depth` shows in `tired-core`.  The
queue calls `tired--redraw` for its reprint through a declaration,
because the queue sits below the listing.  `tired.el` installs the evil
hook after `provide`, so both load orders work.

Every `;;;###autoload` cookie for a command sits in `tired.el`, because
the file that holds a cookie names the file that its autoload loads.  A
cookie in `tired-core` would load the core alone, so `M-x tired` from a
`package.el` install would reach a void `tired-file-sections-elisp` and
a void `tired-delete`.  A command that other libraries call, such as
`tired-noselect`, stays in `tired.el` for that reason, and `tired-mode`
carries no cookie at all: `tired-noselect` runs the mode.
`tired-evil.el` keeps its own cookie, because the file requires
`tired`.  `tired-nixos.el` carries no cookie and loads no other package
at load time: `nixos.el` stays optional, so the file loads without it,
the call takes a `declare-function`, and the job requires `nixos.el`
when it runs.

## Rules

- A library that prints rows below the tree registers them in
  `tired-extra-row-functions`, never through a call in `tired-core`.
  Each function takes the root directory and returns (ROW . DEPTH)
  conses, where a nil ROW prints one blank line that holds no row.  A
  function that hides its rows reads `tired--filter` and
  `tired--narrowed` itself, and a row it wants to read like a
  symbolic link builds a `tired-entry` with the link type, the store
  path in both `path` and `link`, and no time: an empty time prints an
  empty Modified cell.  Such a row stands outside the tree, so the
  sort, the filter, the narrow snapshot and the whole-tree fill leave
  it alone, but a command still inserts its children: the walk in
  `tired--display-rows` prints the children of an extra row that is an
  inserted directory, which is how `TAB` on a package row reaches the
  store path.  Two extra rows can name one directory, as two flake
  package attributes share a store path, so each of them walks a
  branch of its own and the branch is part of every state key:
  `tired--open-key' joins it to the path or section key for
  `tired--inserted', `tired--expanded' and `tired--folded', while
  `tired--tables' and `tired--sections' key the path alone, so one
  directory reads once and one file parses once however many copies
  print them.  A command
  reads the branch of each target from `tired--row-branches', which
  the redraw fills from the walk, because a path names two printed
  rows there: `tired--apply-to-rows-per-branch' prefers the copy that
  point stands in, then the tree, then the copy that prints highest,
  so a key never lands in a branch that prints no row.  The expansion
  belongs to the row: a key below one copy expands or collapses that
  directory, that file or that fold below that copy alone.  Point, the
  mark and the window views come back to their own row through
  `tired--row-rank'.  See `docs/adr/0048'.  A line that holds no
  row, such as that blank line, keeps point at the line start,
  because the printer pads its empty cells into spaces that lead to
  no name.

- A rule in `tired-persistent-files` states that a file never
  changes, so `tired--persistent-file-cache` holds its size for the
  whole session and a walk adds that row with no file system call.
  The table holds regular files alone, so a hit names no directory and
  no symbolic link.  `tired--persistent-file-matcher` joins the rules
  into one alternation and rebuilds it when the option changed, and no
  `:set` hook carries that work: a `setq` reaches the next walk alone.

- `tired-shorten-path` is the one shortening engine.  It reads
  `tired-shorthand-rules`, and it returns display text alone, so no
  caller reads its result as a path.  The symlink suffix reaches it
  through `tired--shorthand-target`, and another package reaches it
  through a `fboundp` guard.

- `tired-mode-menu` mirrors the key map on the menu bar.  Add a command
  when its key alone does not explain it.  An `:active` form reads the
  listing when the menu opens, and it uses `(bound-and-true-p VARIABLE)`
  for a variable that another library owns.

- The mode map remaps `csv-mode`, `text-mode` and `js-json-mode` to the
  three export commands.  The JSON mode reads `js-json-mode`.  A remap
  reaches a key that runs the major mode command, not `M-x`.

- A new key belongs in `tired-mode-map` and in `tired-evil-keys`, and in
  `tired-evil-visual-keys` when it reads the region.  A command that
  reads the region joins `tired-evil-region-commands`, because evil
  expands a linewise range to the row below it and that entry names
  the commands that carry `:exclude-newline`.  A mouse event
  belongs in `tired-mode-map`, and in `tired-evil-keys` only when evil
  shadows it.  Evil shadows `i`, `e`, `E` and `TAB` in visual state, so
  that table never names a subdir, expand, collapse or toggle command.

- Some commands carry no binding on purpose: `tired-clear-caches`,
  `tired-compute-sizes`, `tired-delete-now`, `tired-edit-names`,
  `tired-commit-edits`, `tired-abort-edits`, `tired-insert-subdir`,
  `tired-expand-file`, `tired-collapse-file`, `tired-close-fold`,
  `tired-project` and `tired-magit-status` take `M-x` and the menu
  alone.  `tired-undo` and `tired-redo` take the `<undo>` and `<redo>`
  keysyms alone, so no printable key and no menu entry reaches them.
  That list is one table in `tired-commands-take-no-printable-key`,
  which states for each command whether it takes no key, the menu
  entry alone or its keysym, so a command that gains a key fails the
  suite.  A command that joins the list joins that table alone.

- Every file command clears the selection through
  `tired--clear-selection`.  Only the interactive `tired-select-none`
  clears the deletion flags too, so a copy or a move never cancels a
  pending deletion.  A flagged path never joins the selection:
  `tired--set-selection` drops it, and a selection command that touches
  a flagged row either drops the flag or skips the row.

- A section row is not selectable and stands for its file.  Do not add
  one to `tired--selection`: the selection and the narrow snapshot key
  by path alone, so change them only through `tired--set-selection` and
  `tired--set-narrowed`.  A region over a section row reaches that row's
  file instead, through `tired--display-entry-table`.

- A section names its parent through `:parent`, the line of the parent
  row, and `tired--section-rows` builds the depth and the fold chain from
  that line alone.  Set it only where the rows leave source order, as the
  Go handler does for a method and its type.  A handler whose rows nest
  through the tree-sitter walk keeps `:level` and names no parent.  The
  level stack ignores a row that names a parent, and a parent line that
  names a later row falls back to the level rule.  See `docs/adr/0028`.

- A name cell carries `face` and `font-lock-face`.  `tired--section-cell`
  mirrors the faces of a handler label the same way.  A name takes its
  Dired face directly, a directory slash takes `shadow`, a symlink
  target follows Dired, and the mode, date and SQLite/Parquet cells use
  the matching Dired or Font Lock faces directly.  A selection overlay
  carries `dired-marked` with an anonymous `(:extend t)` face, and a
  deletion overlay carries `dired-flagged` the same way, because the
  overlay covers the line and the newline.  `tired-section-face`,
  `tired-section-heading-face`, `tired-date`, `tired-date-day` and
  `tired-file-size` stay custom.  A handler face writes `:group 'tired`,
  because `tired-sections` holds no `defgroup`.

- A handler that reads a range of a file names itself in
  `tired-section-path-handlers`.  `tired--call-handler` fills the
  buffer of every other handler with the whole file, and a handler in
  that list gets the empty buffer and reads the bytes it wants from the
  path.  The Parquet handler reads the footer at the end of the file,
  and the PMTiles handler reads the 127-byte header and the metadata
  range that the header names, so either copy would cost a megabyte per
  megabyte of the file.  The variable holds symbols and
  `tired--call-handler` compares them with `memq`, so a handler of
  another package joins the list by name.

- A collapsed row answers the `filename` thing one chain component at
  a time: `tired--filename-at-point` and `tired--name-bounds` split the
  name at the slashes, and point on a slash names the component that
  the slash closes.  `tired--name-region` keeps the whole name, because
  the mouse face and the in-place name edit read that region.

- A path answer goes through `tired--entry-for-path`, never through
  the table of a parent directory alone.  A collapsed chain row holds a
  leaf whose levels no table loaded, so the lookup falls back to the
  displayed rows, and `tired--prune-selection` reads that table once for
  the whole list.  The prune keeps every row that a filter or a narrow
  snapshot hides, because a hidden row stays in the listing model.

- Point on the target text of a symbolic link names the link target:
  `tired--filename-at-point` and `tired--filename-bounds` fall back to
  `tired--link-region` and `tired--link-path`.  The region covers the
  printed target text alone, so a `tired-shorthand-rules` sigil never
  reaches a path answer.  `bounds-of-thing-at-point-provider-alist`
  names `tired--filename-bounds`, never `tired--name-bounds`.

- `embark` reads the `filename` thing for its file target, so
  `tired.el` gives `embark-target-finders` a buffer-local Tired finder
  and drops the two built-in file finders.  The swap runs from
  `tired-mode-hook` and from `after-load-functions`, so both load
  orders work, and it checks `boundp` because Embark stays optional.
  One finder per row keeps `embark-act` unambiguous.  The finder
  answers `(file PATH START . END)`, a dotted pair, because Embark
  reads the bounds as `(cdr (cdr TARGET))`.  A proper list of four
  elements hands `(END)` to `make-overlay`, and `embark-act` dies with
  `wrong-type-argument integer-or-marker-p`.

- A library that paints overlays on the printed rows uses
  `tired-after-redraw-hook` and no call from `tired-core`.  A body of the
  hook never runs a view command, because the redraw calls the hook.

- A command that changes the disk prints exactly one line through
  `message`, and no `display-warning` runs beside it.  The line names the
  verb, the count, the destination and the first failed path.

- A file command signals a user error while `tired--name-edit` holds:
  `tired--apply-to-targets` refreshes, `tired--redraw` draws nothing
  then, and the listing would disagree with the disk.  While the flag
  holds, `tired--line-motion` backs both line motions and keeps the
  offset of point inside the name, so no motion jumps to the first
  character of the new name.

- A shown directory that left the disk keeps no entry table, so a
  refresh and a timer print an empty listing and never a
  `file-missing`.  A command that acts on one path, such as
  `tired-rename`, signals a `user-error` for a path that left the disk,
  and `tired--apply-to-targets` counts that path as a failure.

- A file command never asks a confirmation and never calls a shell,
  except `tired-do-shell-command`.  Removal goes through
  `tired--trash-move`, never through `delete-file`, so undo restores the
  path.

- `tired` goes through `tired--show-buffer`, which hands
  `tired-display-buffer-action` to `display-buffer` and selects the
  returned window, because `tired-jump` moves point afterwards.  Keep
  that action value a cons cell: `display-buffer` reads any other value
  as the old request for another window.  `tired-other-window` and every
  directory row that opens with OTHER-WINDOW call
  `switch-to-buffer-other-window`, never a display action, because an
  action that only reuses a window finds none on a one-window frame and
  pops a new frame.

- The whole-tree expansion runs once per buffer through
  `tired--expand-all-in-buffer`, and both entry commands attempt it
  after `tired--show-buffer` picks a window.  `tired-noselect` sets
  `tired--expand-fits-pending` when no window shows the listing, and
  the `window-buffer-change-functions` entry finishes that attempt
  through a timer, because `tired-noselect` redraws before
  `find-file` displays the buffer.  The fill goes one depth level at a
  time through `tired--expand-by-level`, so `tired--frontier-rows`
  takes the shallowest expandable rows and no deep subtree takes the
  rows of its siblings.  The fill journals the key of every insert,
  newest first, so `tired--drop-fill-tail` undoes an insert with two
  `remhash` calls and a print that stands taller drops rows from the
  same journal.  A quit or an error restores `tired--tables` and
  `tired--inserted` as they stood before the attempt.  Measure the
  budget as `tired--row-budget` does, with body pixels and
  `default-line-height`, never with canonical lines.  The fill reads a
  directory only until the budget passes, so keep the LIMIT and
  `tired--row-overflow` of `tired--display-rows`.  A fill that leaves a
  directory out sets `tired--expand-fits-cut`, and the mode line
  reports the cut tree.  A hidden directory stays collapsed during the
  fill, and `tired--trial-hidden-p` reads `tired-hidden-regexps` and
  `tired-hide-dotfiles` alone, never `tired--hidden-p`, so
  `tired-toggle-hidden` changes no fill.  See `docs/adr/0027` and
  `docs/adr/0031`.

## Conventions

- Package prefix `tired-`, private helpers `tired--`.

- Every function has a docstring, and `checkdoc`, `relint` and byte
  compilation with `byte-compile-error-on-warn` pass.  A
  `define-minor-mode` form defines a defcustom, so it needs
  `:group 'tired` or byte compilation fails.  Every Elisp file carries
  the AGPL3+ header.

- A helper whose value comes from its arguments alone carries
  `(declare (pure t) (side-effect-free t))`.  A helper that reads state
  or the file system, but writes nothing, carries
  `(declare (side-effect-free t))`.  Do not declare a function that sets
  match data, fills a cache, prints or moves point: the byte compiler
  drops an unused call of a side-effect-free function.  A function that
  reads a user option stays out of the pure form, or the compiler folds
  a call under a `let` that binds the option.

## Testing

A suite file is `test/<unit>-test.el` and holds one library.  The
glob loader in `checkPhase` reads every such file, so a new suite needs
no flake edit.  `test/tired-test-helper.el` carries no `-test.el'
suffix, because the loader must stay a test-only list.

`test/tired-test-helper.el` holds the macros.  Read their docstrings
before you write a test.

- A family of cases that differs in one token, such as the copy and
  the move of one rule, is one `dolist` table with an `ert-info` row
  per case, so a failure still names the command and the input that
  broke.

- Batch Emacs runs no queue timer and no reprint timer.
  `tired-test--with-fixture` binds a private element cache and an empty
  idle queue, stubs the two schedulers, binds
  `tired-delete-delay` to nil and binds `tired-expand-all-if-fits` to
  nil, because the fixture tree fits a window.  A test of the expansion
  binds the option to t.  `tired-test--flush-sizes` and
  `tired-test--flush-elements` both run the queue and then the reprint.
  A test that needs the real scheduler stubs `run-at-time`.
- Batch Emacs runs no `window-buffer-change-functions` entry during
  redisplay, so a test of the deferred expansion calls
  `tired--window-buffer-changed` and then `tired--expand-all-timer`
  itself.  Batch Emacs lays text out at one pixel per line, so
  `window-text-pixel-size` answers a row count and the printed fit
  check stays exact.
- Batch Emacs opens a window for `tired`.  A test that needs a hidden
  listing binds `tired-test--with-deferred-sizes`, which stubs
  `tired--size-window-p`.  Bind `tired-test--window-shown` to t inside
  that macro to act as the display does.
- Batch Emacs dispatches no file notification event during `sit-for`,
  so a test stubs `file-notify-add-watch`.
- Batch Emacs sends no mouse event, so a test builds one with
  `tired-test--click`.
- The region needs `transient-mark-mode`, which starts off, and no
  command loop runs `post-command-hook`, so a test enables the first or
  runs the second.
- A test never reaches the network.  `tired-test--with-remote` stubs
  `file-remote-p` for a real temporary directory.
- A Parquet fixture is a list of Thrift bytes that
  `tired-test--parquet-element' and `tired-test--parquet-footer' build,
  so a test states the schema it wants.  The footer builder writes the
  row groups as empty structs, and a test of the early stop writes the
  list header alone.
- A PMTiles fixture is a 127-byte header and a metadata section that
  `tired-test--pmtiles-content' builds, so a test chooses the metadata
  and its compression code.  The builder places the metadata at the
  offset that the header names, 127 by default.
- `tired-test--with-trash` binds a private trash, an empty undo stack,
  an empty redo stack and an empty `tired-undo-push-functions`.  Use it
  to remove or replace a path.
- `tired-core-test` holds
  `tired-autoload-cookies-stay-in-a-loading-entry-point`, so a cookie in
  a sub-library fails the suite.
- `tired-nixos-test` stubs `nixos-flake-package-paths`, so the suite
  needs neither nixos.el nor the nix CLI and runs no network call.

## Dependencies

| Dependency | Required? | Why |
|---|---|---|
| Emacs 31.1 | required | `tabulated-list-print-entry` wants a vector row there. |
| `evil` | optional | `tired-evil.el` loads late, and `packageRequires` stays empty. |
| `nixos.el` | optional | `tired-nixos.el` calls `nixos-flake-package-paths` behind an `fboundp` guard, and `packageRequires` stays empty. |
| tree-sitter grammars (Rust, Python, Go, Markdown, TOML) | test only | `checkInputs` gives `checkPhase` its grammars. A missing grammar skips its test. |
| `zstd` | test only | Puts `zstd` on the path for the archive fixtures. |
| `gzip` | optional | A gzip PMTiles metadata range above the DEFLATE ratio guard runs `gzip` with a bounded output and a timeout. `checkInputs` supplies it for the tests. |

## Workflow

- A user-visible command, key or option goes in `README.org`.  Read the
  README before you document a command.
- A design decision that a future reader may undo goes in `docs/adr/`.
  Record the reason and the trade-off, not the code.
- A term goes in `GLOSSARY.md` when the code and the README disagree on
  its meaning.  An ADR takes the next free number, `NNNN-title.md`.
- A file-local invariant goes in that library's "Design notes", and a
  narrow trap goes in a comment beside the function that it guards.
