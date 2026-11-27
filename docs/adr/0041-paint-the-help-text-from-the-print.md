# Paint the help text from the print

`tabulated-list-print` erases the buffer and inserts every row again, so
the `help-echo` and `mouse-face` properties of a line die with it.
`tired--paint-row-help` therefore ran a second pass after every print:
it walked the printed buffer line by line, asked `tabulated-list-get-id`
for the row of each line, computed the help text and the name region,
and added both properties.  On a listing of 50 000 names that pass cost
1.19 s, and on `/nix/store` with its 86 954 names it cost 1.53 s.

`tabulated-list-print` inserts one row through `tabulated-list-printer`,
a variable that holds `tabulated-list-print-entry` by default.

## Decision

`tired--print-row` is the `tabulated-list-printer` of `tired-mode`.  It
calls `tabulated-list-print-entry` and then paints the line that the
call just inserted: `help-echo` over the whole line, and `mouse-face`
over the name.  It knows the line bounds from `(point)` before and after
the call, so it needs no `forward-line` walk, no buffer search and no
`tabulated-list-get-id`.

`tired--name-region-at` holds the region computation that the mouse, the
in-tab name edit and `thing-at-point` already read, so the print and
`tired--name-region` share one implementation.

## Consequences

The property pass folds into the print: the print of those 50 000 rows
costs 0.1 s more and the separate 1.19 s pass is gone.  On `/nix/store`
with its 86 954 names the pass that the print replaces cost 1.53 s of
the redraw, and the redraw of that listing measures 11.1 to 11.5 s
before the four changes of this series and 9.3 to 9.9 s after them.

A row that the printer does not insert takes no property work, so an
`UPDATE` print of an unchanged listing costs nothing for its rows — and
keeps their old help text and their old mouse face, because nothing
repaints them.  `tired--redraw` prints with REMEMBER-POS and no UPDATE,
so it repaints every row; a caller that reaches for UPDATE has to keep
its help text independent of the row.

The properties land on the line that the print inserted and not on the
buffer beside it, so a print that another package runs in a Tired buffer
keeps the help text as well.

The paint needs `inhibit-read-only` around its two calls, because
`tabulated-list-print` binds that flag only for the insertion that it
performs itself.
