# Format every timestamp through one function

Tired formats timestamps in the Modified column, the text export, the
RFC 3339 CSV and JSON stamps and the trash filename.  A user who wants
another stamp had to advise `format-time-string` itself or set one
format option, and an advice on the built-in reaches every buffer.

Decision: `tired--format-time` in `tired-core.el` wraps
`format-time-string`.  Every Tired call formats through it, including
the width measurement of the Modified column.  A user can advise this
one function to change the stamps without a `major-mode` check or an
Emacs-wide `format-time-string` advice.  Default behavior is unchanged.

Rejected: advising `format-time-string` with an
`(eq major-mode 'tired-mode)` guard.  The advice remains global and adds
dispatch to every call in Emacs; it also reaches any formatter that runs
while a Tired buffer is current.

Rejected: one display printer that keeps canonical text under a
`display` property.  It complicates faces and point mapping, and a
`display` replacement still changes rendered width.  The direct seam is
enough for fixed-width advice, which is the supported case.

The seam also formats RFC 3339 exports and trash names, so advice that
rewrites every result must keep those formats.  `tired--modified-places`
measures the stamp with sample time zero, so a fixed-width replacement
sets the column width; a width that varies by time is outside the
contract.

## Consequences

A user changes all Tired stamps by advising `tired--format-time` or
sets `tired-date-format` for the displayed form.  A stamp that already
carries a face keeps its properties in the Modified cell, which paints
only a plain stamp.  The listing and the width calculation follow a
constant shorter or longer result.  An
advice that changes the ten-digit short stamp breaks its
`tired-date-day` face offsets, and machine exports stay valid only when
advice leaves their formats alone.
