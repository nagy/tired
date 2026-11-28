# Print the Modified column as ten digits under one option

`tired-date-format` prints a stamp that a user reads as a date.  Every
row spends the sixteen places of that stamp, and a user who wants the
date to take less room has no way to compress it short of a format
string that also feeds the exports.

`tired-short-date` selects a ten-digit stamp instead, `%y%m%d%H%M`, so
2026-11-28 13:09 reads `2611281309`.  The option wins over
`tired-date-format` rather than composing with it: a user who sets both
would otherwise have to guess which one the column reads, and the option
names one stamp alone.

Rejected: a second format string, `tired-short-date-format`, with the
boolean selecting it.  It costs a user option for a pattern that one
shipped form serves, and a reader who rewrites the short pattern loses
the ten places that the name column earns back.

Rejected: shortening `tired-date-format` itself.  The CSV and text
exports read the same option, and a stamp that a user reads on paper
wants the long form.

The date digits carry `tired-date-day`, which inherits `bold`, over
`tired-date`.  A face rather than a second font-lock keyword keeps the
rule where the cell is built, so a redraw paints it once.

The column width follows the stamp, through `tired--modified-places`.
The default format gives sixteen places and the short form ten, and a
longer user format widens the column instead of sliding the Mode cell
right, which the fixed sixteen did.

## Consequences

A user who wants another short pattern sets `tired-date-format` and
leaves the option off.

The exports keep the long stamp while the column prints ten digits, so
a CSV file does not change under a display option.

The name column gains room for six more places, not six places.  It
still stops at the longest visible name, so a listing of short names
prints the same width.
