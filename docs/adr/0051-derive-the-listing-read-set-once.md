# Derive the listing read set once

Four consumers rebuilt the listing's set of read paths: the stamps
that `tired-refresh` compares, the paths that need a file notification
watch, the directory tables that a refresh reads and the affected
buffer check of a file command.  Each traversal had its own filter and
its own spelling of the root path, so a new read path had to join two
places by hand.  ADR 0045 recorded that consequence, and a missed join
left a listing stale.

`tired--listing-read-set` now derives the read set once: the root key,
the inserted directory keys, the expanded file keys and the directory
keys that collapsed chains read.  `tired--read-set-paths` returns every
key once and sorted, and `tired--read-set-directories` returns the root
and the inserted directories that a table read needs.  Stamps, watches,
table reads and affected-buffer checks consume that answer, and the root
key uses the `tired--path-key` spelling everywhere.  A collapsed chain
that does not collapse stays out of the read set, because its directory
row gets its stamp from the parent table and watching every inspected
directory would cost one watch per row.

`tired--invalidate-listing` owns the side effects that a reload and a
delete refresh share: bump the collapse generation, drop stale size
walks, prune expired totals, force the shown sizes and prune element
counts.  A reload commits its new tables around that call, and a delete
forgets its removed paths around the same call.

The trade-off: the read set names the root key without a trailing slash,
so `tired--read-entries` adds the slash when it asks `file-remote-p` for
the network state of a directory.  A new read path joins one derivation
instead of four traversals.  Rejected: keeping the separate traversals
and testing that they agree, because the test would restate the filters
without concentrating them.
