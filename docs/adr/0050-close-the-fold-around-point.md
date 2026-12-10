# Close the fold around point

`TAB` acts on the row at point.  A user who stands inside an inserted
directory, an expanded file or an unfolded section therefore has to find
the row that holds those printed rows and press it.  The listing prints
the tree as a flat list of lines, so the holding row can sit far above
point, and a deep subtree moves it off the screen.

## Decision

`tired-close-fold` closes the nearest fold above point and puts point on
the row that held it.  The nearest fold is the closest row above point
whose printed depth is smaller, and the depth comes from the printed cell
as built by `tired--row`: the cell holds two spaces per level ahead of
the name cell, so the difference between the two lengths answers the
depth, and a name that starts with a space cannot move it.  A line
without a row, such as the blank line that an extra row function prints,
holds no depth and is skipped.

The row at point stays outside the fold.  Its own fold is what `TAB`
already closes, so the command names the fold that holds the row, and a
repeated call climbs one level: it closes the parent of the row that the
previous call made point land on.

The command closes all three kinds of fold: it removes the inserted
children of a directory, clears the expansion of a file and folds a
section.  The walk does not need to tell the kinds apart to find the row,
and the state functions already carry the branch, so the next redraw
prints the rows of that printed copy alone.

## Consequences

A command that closes a directory that the whole-tree fill inserted takes
that insert and every insert below it, so the fill does not run again for
the buffer.  This matches `TAB` on the same row.

Point lands on the row that held the fold, at the start of its name, so
the display does not jump to a line that an earlier redraw chose.  A row
that a refresh no longer prints leaves point at the first line.

The ancestor relation is the printed indentation and not a stored parent
link.  A listing that prints a row at a depth without a row above it,
which an extra row function could do, has no fold to close, and the
command signals a `user-error`.
