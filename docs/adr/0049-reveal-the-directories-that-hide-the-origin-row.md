# Reveal the directories that hide the origin row

`tired-jump` shows the parent of the current directory, so the buffer that
the user leaves always prints one level below the new root, and the row
that it came from exists.  `tired-project` shows the project root instead,
which can stand many levels above the origin file, and a listing prints a
directory only when the user inserted it.  A project listing therefore
held no row for the file that the buffer left, and point stayed on the
first line.

## Decision

`tired--reveal-path` answers a path the way `tired--goto-path` does.  A
listing that holds no row for the path first inserts the children of every
directory between the root and the path, repaints once and searches again.
The insert fills `tired--inserted' and the entry table of each directory,
and no other state, so the tree that the user left keeps every level that
it showed.  A level that the listing already shows takes no second read,
and a level that left the disk or that the read cannot open stays
collapsed, so no `user-error` reaches the command.

The search runs first, because a path that the listing already shows needs
no insert.  That order also reaches a path inside a collapsed chain, which
`tired--goto-chain-component` answers without unfolding the chain.

## Consequences

`tired-project` puts point on the file that the buffer left, or on the
directory that a Tired buffer listed, which reads like the jump that
`tired-jump` makes.

A single-entry chain still folds, because `tired--collapsed-display-entry`
reads the disk and never `tired--inserted': an insert below a folded level
changes no printed row.  The point then lands on the chain component, as
the jump has always landed, and `tired-toggle-collapse` still unfolds the
whole buffer.

A path that the root does not hold, that a hidden rule, the filter or the
narrow snapshot drops, or that sits below a directory that left the disk
keeps no row, so point stays on the first line.
