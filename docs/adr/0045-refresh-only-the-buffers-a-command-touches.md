# Refresh only the buffers that a command touches

Status: the read-path consequence is superseded by
[ADR 0051](0051-derive-the-listing-read-set-once.md).  Targeted
refresh by changed path still stands.

`tired--apply-to-targets` refreshed every live Tired buffer after a
copy, a move or a deletion.  The intent was immediate consistency:
the destination window of a dwim copy must show the new entry
without waiting for a file notification.  The cost fell on every
other buffer too.  `0022` makes an unchanged refresh read
`tired--read-tables` and compare every entry, so a background listing
of 45,000 entries adds about 0.45 seconds to a command in a small
listing, and two such buffers add about a second.  A deletion also
re-read the current directory and reprinted every row.

A command now names the paths it changed.  `tired--refresh-buffers`
takes those paths and refreshes a buffer only when
`tired--buffer-affected-p` finds one of them in what the buffer
reads: its root, an inserted directory, an expanded file or a
collapsed chain level.  A delete passes the paths that reached the
trash, a copy passes the sources and the destinations, and a move
passes the sources and the destinations.  Undo and redo keep the
all-buffer refresh, because their journals may name paths anywhere.

A delete also updates the current listing without a directory read.
`tired--forget-deleted-path` removes the entry from its parent table,
drops an inserted subtree and clears the expansion, section and fold
state of the path and its descendants.  The caller bumps
`tired--collapse-generation', so a collapsed chain that reached the
path checks its stamps again, and then redraws.  The redraw still
sorts and prints the rows, but it reads no directory.

Two smaller fast paths remove work that the same command paid.
`tired--selected-entries` walks no row while the selection is empty,
so a command on the row at point does not build the whole listing to
discover that.  `tired--rows-ready' distinguishes an empty redraw
from no redraw, so deleting the last visible row does not walk the
tree three more times for the width pass, the print and the size
queue.

Trade-offs:

- A buffer that shows an ancestor of a changed path, but not the
  path or its parent, waits for its file notification.  A buffer
  with `tired-auto-revert' off waits for `g`.  This matches the
  behavior that `tired-rename', `tired-touch' and the shell command
  already had.
- `tired--buffer-affected-p' reads `tired--watch-paths', so a new
  read path must join that function, just as it must join
  `tired--shown-stamps'.
- The incremental delete handles the current buffer alone.  A
  buffer that shows the same directory through another path, such as
  a symbolic link, relies on the affected-path check and its
  notification.

Rejected: refresh the current buffer alone for every operation.  A
destination window would stay stale until its notification, which
is the problem that the all-buffer refresh solved.  Rejected as
well: refresh every buffer on an idle timer.  That hides the pause
but keeps the work, and a user who acts in the destination window
immediately would still see the old rows.