# Use built-in faces where Emacs already names the target

Tired defines no face where Emacs already exposes a theme target: names
use the Dired faces directly, a directory slash takes `shadow`, a symlink
target follows Dired, and the mode and modified cells use the matching
Dired faces.  SQLite and Parquet rows use the matching Font Lock faces
directly.  Selection and deletion overlays carry a face list of
`dired-marked` or `dired-flagged` with an anonymous `(:extend t)` face,
because the overlay covers the line and the newline and Dired's faces do
not extend past the line.

`tired-section-face`, `tired-section-heading-face`, `tired-date`,
`tired-date-day` and `tired-file-size` stay custom because they name a
Tired section kind or column, not a source-language token.  The removed
`tired-*` names get no obsolete aliases: this package is unreleased and
an alias would preserve a second name for a face that has no attributes
of its own.
