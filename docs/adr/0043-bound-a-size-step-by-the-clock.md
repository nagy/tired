# Bound a size step by the clock as well as by the count

ADR 0029 cut a directory size step into one name list, one batch of
`tired--size-walk-batch` attributes or one frame, so no C call holds the
interpreter for a whole directory.  Two pieces of that step still
followed the size of the directory:

- The step that read the names of a directory also walked every name in
  Lisp: it asked the session table of `tired-persistent-files` for each
  one and split the names into kept and pending.  On a directory of
  200 000 names that loop cost 0.16 s and the whole step cost 0.22 s.
- The attribute batch took a fixed 64 names.  On a warm page cache one
  `file-attributes` call costs about 5 µs, so 64 names cost 0.35 ms.  On
  a cold disk or a network file system one call costs a hundred times
  that, and the same batch then holds a keystroke for 35 ms or more.

## Decision

A directory above `tired--size-walk-single-read-limit` now leaves its
names in the frame's `:pending` slot, and the read step does no per-name
work at all.  `tired--size-walk-stat` takes a batch of names from
`:pending`, asks the session table for their sizes and reads the
attributes of the rest, so the batch loop owns both halves of the work.

The batch stops at `tired--size-walk-batch` names or after
`tired--size-walk-batch-seconds`, 5 ms, whichever comes first, and it
always takes one name so a step can never spin on the clock.  The clock
is tested before every name and the attribute read of that name follows
the test, because the read is the part that a slow medium stretches: a
clock around the name count alone would measure nothing but the pops off
the list.  A name that the session table of `tired-persistent-files`
answers costs no read and so no clock.

`tired--size-walk-kept` holds the session-table half that the read step
and the batch step share.

## Consequences

The worst step of a walk over a directory of 200 000 names falls from
131 to 182 ms to 85 to 120 ms, measured over several runs, because the
step no longer walks the name list in Lisp.  The 85 ms that remain are
the one `directory-files` call that reads the name list, which no Lisp
change can split; a step of such a directory is one name-list read, and
then batches.

A directory of a few names is unchanged: it still takes its whole
directory in one `directory-files-and-attributes` call, so a deep tree
of small directories pays nothing for the batching.  Measured on an
ext4 tree of 666 directories and 3 940 files: 56 to 64 µs per
directory, the same as before this change, cold and warm.

A walk over a very large tree still keeps Emacs busy while it runs, so
the `tired-directory-size-budget` of a job is what bounds the share of
the processor that the walk takes, and the count of batches is what
bounds a single keystroke.
