# Sort a listing level through one key string

The listing sorts in Elisp, because the sorter of `tabulated-list` reads
a flat entry list at print time and a column predicate cannot keep the
tree (ADR 0002).  That sort compared two `tired-sort-row` structs with
one Elisp predicate per comparison, and a level of 86 956 names makes
1.31 million of them.  Measured with Emacs 31.1, both versions
byte-compiled, best of six runs of that level: 0.10 to 0.14 s.

The rule itself is small and the predicate paid for it on every
comparison: a directory leads while `tired-group-directories` holds, a
row without a value lists after every row that has one in both
directions, `tired--sort-flip` reverses the value order, and the name
breaks a tie in ascending order always.

## Decision

`tired--sort-rows` builds one key string per row and sorts with
`string<`, which keeps every comparison inside C:

    group presence rank name

- `group` is `0` for a directory and `1` for a file while
  `tired-group-directories` holds, and empty otherwise.  It is never
  inverted, because the group rule ignores the direction.
- `presence` is `0` for a row with a value and `1` for a row without
  one, so a nil value lists last in both directions.
- `rank` is the position of the row's value in the ascending order of
  the distinct values of that level, printed into a field that is as
  wide as the greatest position.  `tired--sort-ranks` sorts the distinct
  values once per level, so a rank needs no notion of magnitude, no
  sign, no float precision and no string inversion.  With
  `tired--sort-flip` the ranks count down from the greatest value, so
  the flip reverses the values alone and leaves the name order
  ascending, which is what the rule states.
- `name` closes the key, so a tie keeps the name order.

A nil value takes no rank and fills its field with zeros, because the
presence field already separated it.

## Consequences

The sort of that level costs about half what it cost, on every key:

| level | comparator | key string |
|---|---|---|
| name, five extensions | 0.102 s | 0.055 s |
| size, 2 000 distinct | 0.144 s | 0.061 s |
| elements, nil and 50 counts | 0.111 s | 0.047 s |
| modified, all distinct | 0.061 s | 0.055 s |
| mode, twenty values | 0.133 s | 0.057 s |

A level with nearly distinct values gains least, because the rank pass
sorts those values as well, and `sort` with its default `value<` keeps
that pass inside C.  The redraw of a listing gains little from this
change: the sort of a level of 86 956 rows is 0.05 s of a redraw that
costs ten seconds, and the rest of that redraw is the row walk and the
print.  The change earns its place on the sort alone, which a level of
half a million names feels.

A level now pays one extra pass over its values to build the rank table,
which is cheap beside the sort that follows and which a level of one row
skips entirely.

The rule moved from a predicate to a string builder, so a change of the
rule is a change of the field order in `tired--sort-key`.  The suite
carries the rule written out as a predicate and checks that the key
string produces the same order for every combination of the group
option, the flip option and the sort key, over a level with repeated
values, a nil value and both directories and files.
