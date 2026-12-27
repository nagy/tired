# Read ELF sections in Elisp

An ELF file is a binary container, and its section table names the
parts that a linker or loader laid out, such as `.text`, `.rodata` and
`.dynsym`.  A listing can show those parts under the binary row.  The
two candidates were a pure Elisp reader of the section headers and an
external `readelf -S` driven by `call-process`.

The format keeps the facts near the surface.  The header gives the
offset and entry size of a fixed-width section table, and one section
in the table names the string table that holds the section names.  The
table comes in a 32-bit and a 64-bit layout, in either byte order, and
extended numbering puts a large count or name index in section zero.
The section payloads and program headers stay out of the read, so a
large executable costs a header, one table and one name table.

Decision: a new bottom-layer library, `tired-elf.el`, reads the ELF
header, the section header table and the section name table.  The
reader checks the magic, the class and the data byte order, bounds the
section table and name table with `tired-elf-table-limit`, and returns
one plist per section, including the null section.  `tired-sections.el`
turns every section except the null one into a row, gives each row a
synthetic ordinal line, because an ELF file has no lines, and fills the
section size slot from the header, so the Size column shows the byte
size.  The handler
joins `tired-section-path-handlers`, so `tired--call-handler` never
copies a large binary into a temporary buffer.

A new option, `tired-file-magic-handlers`, maps a magic byte prefix to
a handler after the filename regexps of `tired-file-handlers` fail.
The default maps the `\177ELF` prefix to the ELF handler, so an
extensionless executable such as `jpeg_info` expands without a filename
rule.  Redraw and row help check filename rules alone, so a listing
opens no unclaimed file.  The magic lookup runs on expansion, toggle
and the Elements fallback, skips non-regular files so a FIFO or device
never blocks, and caches by path key.  A cache clear, refresh or
changed option list empties it.  The lookup fills the cache, so callers
that reach it carry no `side-effect-free` declaration.

Rejected: `call-process "readelf" "-S"` adds a runtime program to a
package with no required dependencies, needs one subprocess per binary
row and produces text that the code would parse again.  A filename rule
for extensionless binaries cannot tell an executable from a plain text
file without a rule per path.  A catch-all handler would make every
unclaimed file look expandable and read the first bytes of every row in
a listing.  A Bindat layout fits one fixed-width header, but extended
numbering and the two classes choose the offsets at run time, so a
manual reader is the shorter fit; the byte reader mirrors the PMTiles
header reader.

Consequences: an ELF row shows the section name, type and flags, its
byte size in the Size column, and the Elements fallback counts the
sections with no dedicated dissector.  The name reader walks the sorted section name offsets once
and bounds each name, so a crafted name table cannot force a quadratic
scan or an unbounded label.  ELF section rows visit the binary at line one, like Parquet
and PMTiles rows, because a section offset has no line.  The reader
does not decode symbol tables, relocations or dynamic entries; a later
change can add rows below a section without changing the header table
reader.  A machine with no ELF file pays nothing, because the library
loads with `tired-sections` and reads no bytes until a file matches.
