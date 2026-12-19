# Read PMTiles metadata in Elisp

A PMTiles archive is a binary container, so the listing needs a way to
show its vector layers.  The two candidates were a pure Elisp reader of
the header and metadata, and the `pmtiles` command driven by
`call-process`.

The format carries its facts near the surface.  A fixed 127-byte header
names the byte range of a JSON metadata object that holds the
`vector_layers` array.  The metadata can use none or gzip compression.
A gzip stream can inflate without bound, so a small stream whose
compressed length times the DEFLATE ceiling of 1032 stays under the
metadata limit goes through Emacs' built-in `zlib-decompress-region`
and falls back to `gzip` when that refuses the stream.  A larger gzip
stream runs `gzip` through a pipe with an output cap, kills the process
when its output passes that cap, and stops a stuck child after a
timeout.  The directory and tile data stay out of the read.

Decision: a new bottom-layer library, `tired-pmtiles.el`, reads the
127-byte header and the metadata range at the offset that the header
names.  `tired-sections.el` turns each vector layer id into one section
row at level zero, and `tired-elements.el` counts those ids with a
dedicated dissector.  The section handler joins
`tired-section-path-handlers`, so `tired--call-handler` never copies a
half-gigabyte archive into a temporary buffer.

The metadata of a brotli or zstd archive returns nil, because Emacs has
no built-in decompressor for either and the header rejects those
compression codes before reading the range.  A common small gzip
archive needs no program on `exec-path`; a larger gzip range needs
`gzip` on it.  A file with a foreign magic, a bad version or invalid
metadata shows no rows and keeps an empty Elements cell.

Rejected: `call-process "pmtiles" "show"`, because it adds a runtime
program to a package with no required dependencies, needs a subprocess
for every listing row, and produces a text format that the code would
parse again.  A hard-coded store path from `substituteInPlace` would
bind a package.el install to Nix.

The dedicated Elements dissector avoids `tired-elements-sync-limit`,
which rejects a 503 MB archive by its whole size even though the read
touches a few hundred bytes.  A raster archive without `vector_layers`
has no rows, and a later change that shows fields or metadata keys can
extend the rows without changing the reader.  A compressed metadata
stream cannot expand past the metadata limit in either decompression
path, so a forged gzip trailer cannot turn a directory listing into an
unbounded allocation.
