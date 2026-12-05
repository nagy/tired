# Land point on a collapsed chain component

`tired-collapse-single-child` folds a chain of directories that hold one
entry each into one row, and the row names the leaf of the chain.  So a
directory that a listing folds has no line of its own, while the row that
stands for it answers the leaf alone.

`tired-jump` opens the parent of the listing and moves point to the row of
the directory that the buffer left.  A folded directory had no such row,
the search for its path failed, and point stayed on the first line of the
new listing, which reads like a jump to an unrelated row.  The same miss
reached `tired-rename`, which puts point on the new name of a file.

## Decision

`tired--goto-path` tries the exact path first, as before.  A listing that
holds no row for it then looks for a collapsed row whose chain holds the
path, and it moves point to the chain component that names the path.
`tired--goto-chain-component` reads the component paths from
`tired--component-path`, the function that the `filename` thing already
uses for a collapsed row, so a path has one answer per row.

Point on such a component makes the rest of the listing read as it does
on a plain row: `tired-path-at-point` names the directory that the jump
came from, and the face of the component is the face of a directory.

## Consequences

A jump from a directory that its parent folds lands on the component of
the row, and the origin directory reads as a directory under point.  The
row keeps its chain, so the listing still shows the same rows: the jump
does not unfold the chain, which would change the shape of the tree that
the user left.

A path that the listing does not show at all, because a hidden rule drops
the row or because the path left the disk, still leaves point on the
first line.
