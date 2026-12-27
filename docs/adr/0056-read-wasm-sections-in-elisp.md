# Read WebAssembly sections in Elisp

A core WebAssembly module is a binary container, and its sections name
the parts that a compiler laid out, such as `type`, `code` and
`data`.  A listing can show those parts under the module row.  The
two candidates were a pure Elisp reader of the section headers and an
external `wasm-objdump` driven by `call-process`.

The format keeps the facts near the surface.  After an eight-byte
magic and version header, a section is a one-byte id, an unsigned
LEB128 payload length and its payload.  A custom section names itself
first, and a section whose payload is a vector begins with its element
count.  Every section header costs a short range read, so the code and
data payloads stay out of the read even for a large module.

Decision: a new bottom-layer library, `tired-wasm.el`, reads the
header and walks the section headers, returning one plist per section
in file order.  The reader rejects the component version, bounds the
number of sections with `tired-wasm-section-limit`, bounds a custom
name with `tired-wasm-name-limit`, and rejects a short range, a
malformed LEB128 or a payload past the end of the file.  A section row
shows its name and element count where the section carries one, with
its payload size in the Size column; a custom section shows its own
name with a `custom:` prefix.  `tired-sections.el` turns each section
into a row with a synthetic ordinal line, because a WebAssembly file
has no lines.  The
handler joins `tired-section-path-handlers`, so `tired--call-handler`
never copies a large module into a temporary buffer.

`tired-file-handlers` maps the `.wasm` suffix to the handler, and
`tired-file-magic-handlers` maps the `\0asm` prefix to it, so an
extensionless module expands too.  Redraw and row help check filename
rules alone, so a listing opens no unclaimed file.  The magic lookup
runs on expansion, toggle and the Elements fallback, skips non-regular
files and caches by path key.

Rejected: `call-process "wasm-objdump"` adds a runtime program to a
package with no required dependencies, needs one subprocess per binary
row and produces text that the code would parse again.  Reading the
whole file under `tired-section-file-size-limit` copies the code and
data sections, which the header walk avoids.  Decoding function bodies
or data segments below their sections is a later change: the natural
next rows are function bodies under `code`, with their names from the
custom `name` section when it exists, and data segments under `data`.
The header walk stays the same when those rows arrive.

Consequences: a WebAssembly row shows the section name and vector
count, its payload size in the Size column, and the Elements fallback
counts its top-level sections.  Section rows visit the binary at line one, like Parquet,
PMTiles and ELF rows, because a section offset has no line.  A machine
with no WebAssembly file pays nothing, because the library loads with
`tired-sections` and reads no bytes until a file matches.  A `.cwasm`
file from an AOT compiler carries the ELF magic in the tested compiler,
so the ELF handler claims it by magic and the WebAssembly handler does
not.
