# Let one extra row expand its children alone

`docs/adr/0047` printed one directory below every extra row that a
command inserted, and let every copy of that directory share one
insert.  The second `TAB` below `share/emacs` then collapsed the
directory below the twin row too, and a directory deep inside one
store path expanded below both rows.  The user pressed a row and the
rows of a directory that they never touched moved: two rows that name
one path read one expansion state, and the state that matters is the
one that the user sees under the row they pressed.

The row now owns the expansion.  Every insert keys on the branch
beside the path, where the branch names the extra row that the line
prints below, and the walk passes it down so a directory inside a
branch keys on the same branch.  `tired--row-branches' holds one
branch per printed line, filled by the redraw from the walk, because
a printed row carries no branch of its own: two copies of a directory
share one `tired-entry` struct, and the printed ids alone cannot tell
them apart.  A command then reads the branch of the row at point.

The entry tables stay keyed by the path alone, so a directory that two
copies print still reads once, and the size cache, the element
counts, the watches and the chain results keep one answer per path.
The sections of a file split the same way as the children of a
directory: `tired--expanded' and `tired--folded' take the branch, so
one copy opens a file and folds one of its sections apart from the
twin, while `tired--sections' keeps one parse of the bytes and
`tired--tables' one read of a directory.

A command that acts on a selection reads the branch of every target
from the printed rows, and it prefers the copy that point stands in,
then the tree, then the copy that prints highest.  A key therefore
never lands in a branch that prints no row, which would hide the rows
and leave the next key with nothing to remove.

The trade-off: a command that acts on a selection or a region reads
the branch of the row at point for every target, because the
selection holds paths and a path names both copies.  A region over
rows below both rows therefore expands the copy that point stands in,
and the copy above keeps its own rows.  Selecting one row keeps the
simple answer exact, and the alternative - a branch beside every path
in the selection, the narrow snapshot and every path-keyed table -
costs an identity that the printed row does not carry.
