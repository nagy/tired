# Treat a tree-sitter section mode as optional

The tree-sitter section walker required the spec's `:require` library and
`:mode` to be present: `require` signalled on a missing library and
`funcall` on a missing mode.  Blood's major mode lives in a separate
Emacs package and not in Emacs or nixpkgs, so a Blood file in an Emacs
with the grammar but without that package would warn on every listing, or
need a private handler that repeated the spec logic.

The walker now loads `:require` with NOERROR and calls `:mode` only when
the symbol is bound.  It also calls `treesit-parser-create` before it
reads the root node, which reuses the parser a mode made and creates one
when the mode is absent.  A missing mode library therefore leaves the
parse tree walk alone; labels take plain names, and
`tired--treesit-keyword-text` still paints their prefixes with
`font-lock-keyword-face`.  A present mode fontifies the buffer as before
and the labels keep its source faces.

Rejected alternatives: a presence check inside each handler, because
every future handler would repeat it; a new spec key for an optional
mode, because `:mode` is already optional in intent and a second key
would split the contract; a warning on a missing mode, because a listing
is not the place to complain about an optional editing package.

Consequences: a spec can name a mode that the user did not install
without breaking section expansion, and `markdown-ts-mode`,
`go-ts-mode` and `toml-ts-mode` stay optional too.  The section cache key
names the availability of Blood's optional mode, so a mode that loads
later re-parses the file.  The Blood handler adds one spec and one label
function to `tired-sections.el`, and its tests need the grammar alone.
