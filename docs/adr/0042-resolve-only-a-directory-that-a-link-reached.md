# Resolve only a directory that a link reached

`file-truename` reads every level of a path from the disk to fold its
symbolic links, and a redraw called it once per walked directory.  On
`/nix/store` that cost 1.7 s of a 16 s redraw, and most of it came from
the single-entry chain walk, which resolved the path of every level that
it entered.

Two walks needed the resolution for one reason: a directory that the
tree reaches twice must appear once, and a cycle must not run forever.
Both walks already answer the second question themselves.

- A chain follows a real directory alone.  `tired--make-entry` sets
  `:dirp` from `(eq t (file-attribute-type ...))`, which is true for a
  directory and false for a symbolic link, and
  `tired--single-entry-leaf` descends only through `:dirp`.  A chain
  therefore ends at the first symbolic link, and no cycle closes
  through one.
- A bind mount can still show one directory under two names, and no
  `file-truename` call resolves a bind mount, so the visited set that
  the chain walk kept never caught that cycle either.

## Decision

`tired--display-rows` walks with a `linked` flag, which says whether a
symbolic link led to this directory.  Only such a directory takes a
`file-truename` call, because only a link can give one directory two
names in the tree; a plain directory keeps its own name in the visited
set.

A listing that the user opened through a link needs one more step.  Its
root path does not spell its true name, while a resolved key holds the
true name of every level, so the two spellings of one directory would
stay apart and a subtree that a link points back at would print twice.
The walk therefore resolves the root once and swaps that prefix onto the
name of a plain directory, which costs one `file-truename` call per
redraw and one string operation per directory, and none at all when the
root is already its true name.

`tired--single-entry-leaf` drops its `file-truename` set and its hash
table.  `tired--chain-limit`, 64 levels, replaces them: it bounds the
work of a pathological chain and it stops a bind-mount loop, which the
resolved set could not do.

## Consequences

The redraw of `/nix/store` with its 86 954 names saves the 1.7 s that
the resolved keys cost it.  The redraw of that listing measures 11.1 to
11.5 s before the four changes of this series and 9.3 to 9.9 s after
them, together with the sort and print changes of ADR 0040 and
ADR 0041.

A directory that a symbolic link reached still resolves, so a tree that
shows one directory twice through two links still prints it once, in the
first place that the walk reaches it.  That holds when the listing
itself was opened through a link too, because of the root swap.

A chain deeper than 64 single-entry levels collapses 64 levels and
shows the directory that it reached as its row.  Expanding that row
still shows the real children, so the limit costs a longer row name
alone.

A symlink cycle in the listing now costs one `file-truename` call per
link row instead of one per level of every row.
