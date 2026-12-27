# AGENTS.md — tired

## Purpose

Directory editor for Emacs on `tabulated-list-mode`, reading entries with
`directory-files-and-attributes` and never `ls -l`.  Emacs Lisp, minimum Emacs
31.1, AGPL-3.0-or-later.  Produces the `tired` package.  `README.org` holds the
user view and `docs/adr/` the reasons.

## Layout

- `tired.el` — entry point, public commands, autoload cookies, evil hook.
- `tired-queue.el` — idle job queue, timers and reprint for sizes and counts.
- `tired-core.el` — entries, section framework, listing, selection, redraw,
  watches, size caches, whole-tree fill, `tired-mode` and point accessors.
- `tired-parquet.el` — Parquet footer and Thrift reader.
- `tired-pmtiles.el` — PMTiles header and metadata reader.
- `tired-elf.el` — ELF section header and name table reader.
- `tired-wasm.el` — WebAssembly section header and custom name reader.
- `tired-sections.el` — file section handlers.
- `tired-elements.el` — Elements column, dissector hook and count caches.
- `tired-file-ops.el` — copy, move, rename, delete, undo/redo, mkdir, touch,
  shell and name edit.
- `tired-export.el` — CSV, text and `rclone lsjson` exports.
- `tired-evil.el` — optional evil bindings.
- `tired-nixos.el` — optional flake package rows through nixos.el.
- `test/` — ERT suites, one per library, with shared fixtures in
  `test/tired-test-helper.el`.
- `flake.nix` — package, checks, dev shell and formatter.
- `docs/adr/` — design decisions; `GLOSSARY.md` — terms where code and README
  disagree.

Each library keeps file-local invariants in its `;;; Commentary:` design notes;
read the notes of a file you change.

## Build and test

- `nix flake check` — the gate.  Run it before done.
- `nix develop` — Emacs with evil and grammars, git, gzip and zstd.
- `nix fmt` — nixfmt only.
- Inside the dev shell:

```sh
emacs --batch -L . -L test --eval '(setq byte-compile-error-on-warn t)' \
  -f batch-byte-compile *.el test/*.el
emacs --batch -L . -L test \
  $(printf -- "-l %s " test/*-test.el) \
  -f ert-run-tests-batch-and-exit
```

## Architecture

Dependency order: `tired-queue`, `tired-parquet`, `tired-pmtiles`, `tired-elf` and
`tired-wasm` require no sibling; `tired-core` requires `tired-queue`; `tired-sections`,
`tired-elements`, `tired-file-ops` and `tired-export` require `tired-core`,
`tired-sections` also requires `tired-parquet`, `tired-pmtiles`, `tired-elf` and
`tired-wasm`, and `tired-elements` also requires `tired-parquet` and `tired-pmtiles`;
`tired` requires those five; `tired-evil` and `tired-nixos` require `tired`.
Cross-library calls use `declare-function`, shared variables use valueless
`defvar`, and `tired-queue` calls `tired--redraw` through a declaration.

### Entry and loading

`tired.el` owns entry points, public commands and the evil hook; command
autoload cookies sit there, except `tired-evil.el` keeps its own because it
requires `tired`, and `tired-mode` has none because `tired-noselect` runs it.
Install the evil hook after `provide` so both load orders work.  `tired-nixos.el`
carries no cookie and loads no package at load time; its job requires `nixos.el`.

### Listing and queue

`tired-core.el` owns `tired-entry` and `tired-section` rows, the section
framework, display, selection, redraw, watches, size caches, whole-tree fill,
`tired-mode` and the point accessors.  `tired-queue.el` owns idle jobs, queue
tables, timers and the reprint for size walks and element counts.

### Readers and handlers

`tired-parquet.el`, `tired-pmtiles.el`, `tired-elf.el` and `tired-wasm.el` own
file-format readers.  `tired-sections.el` owns file section handlers;
`tired-elements.el` owns the Elements column, its dissector hook and global count
caches.

### File operations and export

`tired-file-ops.el` owns copy, move, rename, delete, undo/redo, mkdir, touch,
shell and in-place name edit.  `tired-export.el` owns CSV, text and
`rclone lsjson` exports and their read-only buffers.

### Optional integrations

`tired-evil.el` owns evil bindings; `tired-nixos.el` owns flake package rows
through optional nixos.el.

## Rules

- Extra rows register in `tired-extra-row-functions` (root directory ->
  `(ROW . DEPTH)` conses; nil ROW is a blank line), never through a call in
  `tired-core`.  Rows stand outside tree sort, filter, narrow and whole-tree
  fill; a row that hides reads `tired--filter` and `tired--narrowed` itself.
  A symlink-like row uses link type, store path in both `path` and `link`, and
  no time.  A branch joins the path or section key for `tired--inserted`,
  `tired--expanded` and `tired--folded`, while `tired--tables` and
  `tired--sections` key the path alone.  Commands act per branch through
  `tired--row-branches` and `tired--apply-to-rows-per-branch` (point copy, then
  tree, then highest); point, mark and window views return through
  `tired--row-rank`.  Blank lines keep point at line start.  See
  `docs/adr/0048`.

- A `tired-persistent-files` rule promises a file never changes:
  `tired--persistent-file-cache` holds its size for the whole session with no
  file system call, and the table holds regular files only.
  `tired--persistent-file-matcher` rebuilds its alternation when the option
  changes; no `:set` hook does it, so a `setq` reaches the next walk alone.

- `tired-shorten-path` is the one shortening engine; it reads
  `tired-shorthand-rules` and returns display text alone.
  `tired--shorthand-target` carries the symlink suffix, and another package
  calls it through an `fboundp` guard.

- `tired-mode-menu` mirrors the key map; add a command when its key alone does
  not explain it.  An `:active` form reads the listing and uses
  `(bound-and-true-p VARIABLE)` for another library's variable.

- The mode map remaps `csv-mode`, `text-mode` and `js-json-mode` to the export
  commands; a remap covers the mode command key, not `M-x`.

- A new key goes in `tired-mode-map` and `tired-evil-keys`, in
  `tired-evil-visual-keys` when it reads the region, and in
  `tired-evil-region-commands` for `:exclude-newline`.  Mouse events go in the
  mode map, and in evil keys only when evil shadows them; evil shadows `i`,
  `e`, `E` and TAB in visual state.

- Commands without a printable key are declared in
  `tired-commands-take-no-printable-key` (M-x/menu-only, or `<undo>`/`<redo>`
  keysyms alone); a command that gains a key updates that table alone.

- Every file command clears the selection through `tired--clear-selection`;
  only `tired-select-none` clears deletion flags.  A flagged path never joins
  `tired--selection`: `tired--set-selection` drops it, and a selection command
  drops the flag or skips the row.

- A section row is not selectable and stands for its file; change
  `tired--selection` and `tired--narrowed` only through their setters.  A
  region over a section reaches its file through `tired--display-entry-table`.

- A tree-sitter spec's `:require` library and `:mode` are optional: the walker
  requires the library with NOERROR and calls the mode only when bound, so a
  missing mode leaves plain labels and no warning.

- A section names a parent through `:parent`; `tired--section-rows` builds depth
  and fold chain from that line.  Set it only where rows leave source order (Go
  methods/types); tree-sitter handlers keep `:level` and name no parent.  A
  parent line naming a later row falls back to levels.  See `docs/adr/0028`.

- A name cell carries `face` and `font-lock-face`; `tired--section-cell` mirrors
  handler faces.  Use Dired/Font Lock faces directly (directory slash `shadow`,
  symlink target like Dired, mode/date/SQLite/Parquet cells matching), except
  custom `tired-section-face`, `tired-section-heading-face`, `tired-date`,
  `tired-date-day` and `tired-file-size`.  Overlays use `dired-marked`/
  `dired-flagged` with `(:extend t)`; a handler face writes `:group 'tired`.

- Handlers that read a byte range name themselves as symbols in
  `tired-section-path-handlers`; `tired--call-handler` gives every other handler
  the whole file and compares with `memq`, so other packages join by name.

- `tired-file-handler` matches `tired-file-handlers` regexps first, then
  `tired-file-magic-handlers` bytes.  The redraw and row help check filename
  rules alone through `tired--filename-handler`; the magic lookup runs on
  expansion, toggle and the Elements fallback, skips non-regular files and
  caches by path key.  It fills that cache, so callers carry no
  `side-effect-free` declaration; `tired--invalidate-listing`,
  `tired-clear-caches` and a changed option list empty it.

- A collapsed row answers the `filename` thing one chain component at a time,
  a slash names the component it closes, and `tired--name-region` keeps the
  whole name for mouse face and name edit.  Point on a symlink target names the
  target through `tired--filename-at-point` and `tired--filename-bounds`; the
  region covers printed target text alone, so no sigil reaches a path answer,
  and the bounds provider names `tired--filename-bounds`, never
  `tired--name-bounds`.

- Path lookup goes through `tired--entry-for-path`, never a parent table alone;
  collapsed chain leaves fall back to displayed rows.
  `tired--prune-selection` keeps rows hidden by filter or narrow, because they
  stay in the listing model.

- Embark gets one buffer-local Tired `filename` finder from `tired-mode-hook`
  and `after-load-functions`, dropping the two built-in finders and checking
  `boundp`.  The finder returns dotted `(file PATH START . END)`; a proper
  four-element list breaks `embark-act`.

- A library that paints overlays uses `tired-after-redraw-hook`, never a call
  from `tired-core`; a hook body never runs a view command.

- A disk-changing command prints one `message` line naming verb, count,
  destination and first failed path, with no `display-warning`.  A file command
  never asks confirmation and never calls a shell except
  `tired-do-shell-command`; removal uses `tired--trash-move`, never
  `delete-file`.

- A file command signals `user-error` while `tired--name-edit` holds;
  `tired--line-motion` backs both line motions and keeps point's offset inside
  the name.  A directory gone from disk keeps no entry table, so refresh and
  timers print empty, never `file-missing`; a single-path command signals
  `user-error`, and `tired--apply-to-targets` counts it as failure.

- `tired` shows through `tired--show-buffer`, which passes
  `tired-display-buffer-action` to `display-buffer` and selects the returned
  window; keep the action a cons cell.  `tired-other-window` and directory rows
  with OTHER-WINDOW call `switch-to-buffer-other-window`, never a display
  action.

- Whole-tree fill runs once per buffer through `tired--expand-all-in-buffer`;
  entry commands attempt it after `tired--show-buffer` picks a window, and
  `tired-noselect` defers through `tired--expand-fits-pending` plus
  `window-buffer-change-functions`.  Fill one depth level at a time through
  `tired--expand-by-level` and `tired--frontier-rows`; keep
  `tired--display-rows` LIMIT and `tired--row-overflow`, measure budget as
  `tired--row-budget` does (body pixels, `default-line-height`), journal
  inserts for `tired--drop-fill-tail`, and restore `tired--tables`/`tired--inserted`
  on quit or error.  A cut fill sets `tired--expand-fits-cut` for the mode
  line; hidden directories stay collapsed (`tired--trial-hidden-p` reads
  `tired-hidden-regexps` and `tired-hide-dotfiles` alone, never
  `tired--hidden-p`).  See `docs/adr/0027` and `docs/adr/0031`.

## Conventions

- Package prefix `tired-`, private helpers `tired--`.
- Keep docstrings compact: a one-line checkdoc summary and only non-obvious
  contract; flag variables start with `When non-nil`.  Every Elisp file carries
  the AGPL3+ header.
- A helper whose value depends on arguments alone declares `(pure t)
  (side-effect-free t)`; one that reads state or the file system but writes
  nothing declares `(side-effect-free t)`.  Never declare a function that sets
  match data, fills a cache, prints or moves point, and keep user-option readers
  out of the pure form.

## Testing

- One `test/<unit>-test.el` per library; shared fixtures and macros live in
  `test/tired-test-helper.el`.  Read macro docstrings before writing a test.
- A family of cases differing in one token is one `dolist` table with `ert-info`
  per case.
- Batch Emacs runs no queue timer, reprint timer,
  `window-buffer-change-functions` entry, file notification event, mouse event
  or command loop.  Use `tired-test--with-fixture`,
  `tired-test--with-deferred-sizes`, `tired-test--with-remote`,
  `tired-test--with-trash`, `tired-test--flush-sizes`,
  `tired-test--flush-elements`, `tired-test--click` and the other helpers; stub
  `run-at-time` for a real scheduler.
- `tired-test--with-fixture` resets caches and queue and binds
  `tired-delete-delay` and `tired-expand-all-if-fits` to nil; bind the latter to
  t to test expansion.  A hidden listing test binds
  `tired-test--with-deferred-sizes` and `tired-test--window-shown` to t.
- A deferred expansion test calls `tired--window-buffer-changed` then
  `tired--expand-all-timer`; `window-text-pixel-size` counts one pixel per line.
  A region test enables `transient-mark-mode` or runs `post-command-hook`.
- No test reaches the network; `tired-test--with-remote` stubs `file-remote-p`,
  and `tired-nixos-test` stubs `nixos-flake-package-paths`.
- Parquet fixtures come from `tired-test--parquet-element` and
  `tired-test--parquet-footer`; PMTiles fixtures from
  `tired-test--pmtiles-content`; ELF fixtures from `tired-test--elf-content`;
  WebAssembly fixtures from `tired-test--wasm-content`.
  The Parquet footer builder writes empty row groups, and an early-stop test
  writes the list header alone.
- `tired-autoload-cookies-stay-in-a-loading-entry-point` guards autoload cookie
  placement.

## Dependencies

| Dependency | Required? | Why |
|---|---|---|
| Emacs 31.1 | required | `tabulated-list-print-entry` takes a vector row. |
| `evil` | optional | `tired-evil.el` loads late; `packageRequires` stays empty. |
| `nixos.el` | optional | `tired-nixos.el` calls `nixos-flake-package-paths` behind `fboundp`; the job requires it at run time. |
| tree-sitter grammars (Rust, Python, Go, Markdown, TOML) | test only | Build inputs for `checkPhase`; a missing grammar skips its test. |
| `zstd` | test only | Archive fixtures need it on `PATH`. |
| `gzip` | optional | Bounded PMTiles metadata decompression when the built-in reader refuses; `checkInputs` supplies it for tests. |

`packageRequires` stays empty; optional integrations load behind guards.

## Workflow

- User-visible command, key or option goes in `README.org`; read README before
  documenting.
- Design decision goes in `docs/adr/` with reason and trade-off, next number
  `NNNN-title.md`.
- Term where code and README disagree goes in `GLOSSARY.md`; file-local invariant
  goes in the library's Design notes, narrow trap in a comment beside its
  function.
- Commit messages use an imperative sentence.
