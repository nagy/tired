# Size SQLite tables through dbstat

## Context

A SQLite section row already shows the row count of its table.  The
Size column stays empty because SQLite stores a database as one file of
btree pages, and `sqlite_master` names no byte count per table.  Emacs
built-in SQLite compiles `SQLITE_ENABLE_DBSTAT_VTAB` here, but another
build may omit the virtual table.

The section handler also ran in a temporary buffer filled with the
whole database, because it had not joined
`tired-section-path-handlers`, although it opens the database from its
path and never reads the buffer.

## Decision

`tired-file-sections-sqlite` joins
`tired-section-path-handlers`, so the framework hands it an empty
buffer and SQLite reads the database pages itself.

`tired--sqlite-table-sizes` runs one statement against `dbstat` and
`sqlite_master`.  The left join maps an index name to its table through
`sqlite_master`, and `coalesce` keeps the table name alone for a table
btree or an index without a parent.  The sum groups the pages of each
table together with the pages of its indexes, including automatic
indexes.  A table row takes the result in its `:size` slot, and the
existing Size column prints it.  A view has no pages, so its cell stays
empty.

The query sits in `condition-case`.  A SQLite build without `dbstat`
raises an error there, the helper returns nil, and the table and column
rows still list with empty Size cells.

## Consequences

A table Size cell shows the on-disk pages of the table btree and its
indexes.  It excludes the schema table, free pages and a write-ahead log,
so the sizes of all tables do not add up to the file size.

The `dbstat` scan visits every allocated page, so one section parse
costs time linear in the database size, in the same order as the
existing `count(*)` query per table.  The section cache bounds repeats
on an unchanged file.  SQLite owns the file I/O through its pager, so no
whole database enters Emacs memory.
