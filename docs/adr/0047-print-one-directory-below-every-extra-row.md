# Print one directory below every extra row that names it

Status: superseded by
[ADR 0048](0048-let-one-extra-row-expand-alone.md).  The row owns the
expansion now, so one printed copy expands apart from its twin.  The
walk that prints the children below every extra row and the restore by
rank still stand.

Two flake package attributes can name one store path, as
`packages.default` and `packages.tired` do, so the group below a
listing held two rows with one path.  `tired--inserted` keys the path
alone, so a `TAB` on either row inserted that path, and the walk
printed the children below the first of them.  The row that the user
pressed stayed empty, and the redraw put point on its twin, because
`tired--row-key` named the path and no one printed row.

The walk now prints the children below every extra row that a command
inserted, and each of those rows walks a branch of its own: the
visited set that stops a symbolic-link loop belongs to the branch, so
a directory below the store path prints under both rows too.

An insert still belongs to the directory and not to the printed row.
A `TAB` on `share/emacs` below the second row expands that directory
below both rows, and the second `TAB` collapses it below both.  A path
names one directory, and every table that keys a path — the entry
tables, the size caches, the element counts, the watches, the chain
results — keeps one answer for it.  Point, the mark and the window
views restore by path and rank instead: a rank counts the printed rows
above one that show the same file, so a redraw lands on the row it
started from even when a subtree above it collapses.

The alternative, one expansion state per printed row, needs an
identity that a row does not carry: two printed copies share one
`tired-entry' struct that comes from the entry table, so a toggle
could not tell which copy it acted on without a branch field on every
row, and each path-keyed table would need the branch beside the path.
The listing keeps the directory as the unit that expands, and the row
as the unit that holds point.
