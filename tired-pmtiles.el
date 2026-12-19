;;; tired-pmtiles.el --- Read the metadata of a PMTiles archive  -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is free software: you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;; This file is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU Affero General Public License for more details.

;; You should have received a copy of the GNU Affero General Public
;; License along with this file.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; A PMTiles archive begins with a fixed 127-byte header that names
;; the byte range of its JSON metadata.  The metadata carries the
;; vector layers that a listing shows, so this library reads the
;; header and metadata alone and touches no directory or tile data.
;;
;; Design notes for a change in this file:
;;
;; - The header is a fixed layout of little-endian integers.  The
;;   metadata offset and length sit at byte 24 and byte 32, and the
;;   internal compression code sits at byte 97.  A writer may place the
;;   sections in any order, so the metadata can sit at the end of the
;;   archive and no reader may assume that it follows the header.
;; - The metadata is UTF-8 JSON compressed by the internal compression
;;   field.  This reader accepts none and gzip.  Brotli and zstd return
;;   nil.  The header rejects an unsupported compression before the
;;   metadata read, so a zstd archive pays no range read and no memory.
;; - Gzip can inflate a small stream without bound.  DEFLATE expands a
;;   byte by at most 1032 bytes, so a range whose length times that
;;   ceiling stays under `tired-pmtiles-metadata-limit' uses
;;   `zlib-decompress-region', with a fallback to `gzip -dc' when the
;;   built-in decompressor refuses the stream.  A larger range runs
;;   `gzip -dc' with an output cap, kills the process when the cap
;;   passes, and gives up after `tired--pmtiles-gzip-timeout' seconds.
;; - A `vector_layers' entry carries its name in `id'.  An entry
;;   without a string `id' stays out, and a metadata object without
;;   that array yields no layers.
;; - Both the metadata range and its decompressed bytes stay under
;;   `tired-pmtiles-metadata-limit', which bounds the memory and time
;;   that one listing row costs.

;;; Code:

(require 'json)

(defconst tired--pmtiles-header-length 127
  "Length in bytes of a PMTiles version 3 header.")

(defconst tired-pmtiles-metadata-limit (* 4 1024 1024)
  "Largest metadata range, in bytes, that a PMTiles reader accepts.
A metadata object holds the names and fields of the vector layers,
so a file of a few thousand layers keeps one well below a megabyte.
A larger range returns nil, which bounds the memory that one listing
row costs.  The same limit bounds the decompressed bytes of a gzip
metadata section.")

(defconst tired--pmtiles-deflate-ratio 1032
  "Largest expansion ratio of a DEFLATE stream, in bytes per byte.
A length-distance pair of 258 bytes takes at least two bits, so a
compressed byte expands to at most 1032 bytes.")

(defconst tired--pmtiles-gzip-timeout 5
  "Seconds a gzip child may run before the reader stops it.
The metadata cap already bounds its output; the deadline bounds a
stuck child.")

(defun tired--pmtiles-le32 (string start)
  "Return the little-endian 32-bit integer of STRING at START.
STRING is a unibyte string."
  (declare (pure t) (side-effect-free t))
  (+ (aref string start)
     (ash (aref string (+ start 1)) 8)
     (ash (aref string (+ start 2)) 16)
     (ash (aref string (+ start 3)) 24)))

(defun tired--pmtiles-le64 (string start)
  "Return the little-endian 64-bit integer of STRING at START.
STRING is a unibyte string."
  (declare (pure t) (side-effect-free t))
  (+ (tired--pmtiles-le32 string start)
     (ash (tired--pmtiles-le32 string (+ start 4)) 32)))

(defun tired--pmtiles-range (path start end)
  "Return the bytes of PATH from START to END as a unibyte string.
Return nil when START is not below END.
`insert-file-contents-literally' seeks on a local file, so a range
read costs the bytes that the caller asks for and never the whole
archive."
  (declare (side-effect-free t))
  (when (< start end)
    (condition-case nil
        (with-temp-buffer
          (set-buffer-multibyte nil)
          (insert-file-contents-literally path nil start end)
          (buffer-string))
      (error nil))))

(defun tired--pmtiles-header (path)
  "Return the metadata range and compression of PATH as a plist.
The keys are `:offset', `:length' and `:compression'.  Return nil
when PATH is too short, carries no PMTiles version 3 magic, or names
a metadata range past `tired-pmtiles-metadata-limit'."
  (declare (side-effect-free t))
  (let ((header (tired--pmtiles-range path 0 tired--pmtiles-header-length)))
    (when (and header
               (= (length header) tired--pmtiles-header-length)
               (string= (substring header 0 7) "PMTiles")
               (= (aref header 7) 3))
      (let ((offset (tired--pmtiles-le64 header 24))
            (length (tired--pmtiles-le64 header 32))
            (compression (aref header 97)))
        (when (and (> length 0)
                   (<= length tired-pmtiles-metadata-limit)
                   (memq compression '(1 2)))
          (list :offset offset
                :length length
                :compression compression))))))

(defun tired--pmtiles-gunzip (string limit)
  "Return the gunzipped bytes of STRING, or nil when they pass LIMIT.
Run gzip through a pipe and stop the process as soon as its output
exceeds LIMIT or `tired--pmtiles-gzip-timeout' seconds pass, so a
compressed stream cannot expand without bound.  Return nil when gzip
is absent, exits with an error, or the process fails."
  (when-let* ((program (executable-find "gzip")))
    (condition-case nil
        (let* ((chunks nil)
               (total 0)
               (overflow nil)
               (deadline (+ (float-time) tired--pmtiles-gzip-timeout))
               (stderr (generate-new-buffer " *tired-pmtiles-gzip-stderr*"))
               (process nil))
          (unwind-protect
              (progn
                (setq process
                      (make-process
                       :name "tired-pmtiles-gzip"
                       :command (list program "-dc")
                       :connection-type 'pipe
                       :noquery t
                       :coding 'no-conversion
                       :stderr stderr
                       :filter (lambda (process output)
                                 (let ((next (+ total (length output))))
                                   (if (> next limit)
                                       (progn
                                         (setq overflow t)
                                         (delete-process process))
                                     (push output chunks)
                                     (setq total next))))))
                (let ((sent 0)
                      (length (length string)))
                  (while (and (< sent length)
                              (process-live-p process)
                              (not overflow)
                              (< (float-time) deadline))
                    (let ((end (min length (+ sent 4096))))
                      (process-send-string process
                                           (substring string sent end))
                      (setq sent end)
                      ;; Drain the output of this small piece, so gzip never
                      ;; blocks on a full output pipe while we send the next.
                      (while (and (process-live-p process)
                                  (not overflow)
                                  (< (float-time) deadline)
                                  (accept-process-output process 0.001))))))
                (when (and (process-live-p process)
                           (not overflow)
                           (< (float-time) deadline))
                  (process-send-eof process))
                (while (and (process-live-p process)
                            (not overflow)
                            (< (float-time) deadline))
                  (accept-process-output process 0.05))
                (when (and (not overflow)
                           (not (process-live-p process))
                           (eql (process-exit-status process) 0))
                  (apply #'concat (nreverse chunks))))
            (when (process-live-p process)
              (delete-process process))
            (when (buffer-live-p stderr)
              (kill-buffer stderr))))
      (error nil))))

(defun tired--pmtiles-inflate (string)
  "Return the zlib-decompressed bytes of gzip STRING, or nil.
Return nil when decompression fails or the output passes
`tired-pmtiles-metadata-limit'."
  (when (fboundp 'zlib-decompress-region)
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert string)
      (when (and (condition-case nil
                     (eq t (zlib-decompress-region (point-min) (point-max)))
                   (error nil))
                 (<= (buffer-size) tired-pmtiles-metadata-limit))
        (buffer-string)))))

(defun tired--pmtiles-decompress (string compression)
  "Return the JSON text of STRING under COMPRESSION, or nil.
A gzip stream goes through `zlib-decompress-region' when its
compressed length times `tired--pmtiles-deflate-ratio' stays under
the metadata limit, and otherwise through `tired--pmtiles-gunzip',
which caps its output.  A failed zlib stream tries the capped path.
Brotli and zstd return nil."
  (cond
   ((= compression 1)
    (decode-coding-string string 'utf-8))
   ((= compression 2)
    (let ((safe (<= (* (length string) tired--pmtiles-deflate-ratio)
                    tired-pmtiles-metadata-limit)))
      (when-let* ((bytes (or (and safe (tired--pmtiles-inflate string))
                             (tired--pmtiles-gunzip
                              string tired-pmtiles-metadata-limit))))
        (decode-coding-string bytes 'utf-8))))
   (t nil)))

(defun tired--pmtiles-metadata (path)
  "Return the JSON metadata of the PMTiles archive at PATH.
The value is a hash table, or nil when the header is unreadable, the
metadata range is short, the compression is unsupported or the JSON
does not parse."
  (when-let* ((header (tired--pmtiles-header path))
              (offset (plist-get header :offset))
              (length (plist-get header :length))
              (compression (plist-get header :compression))
              (bytes (tired--pmtiles-range path offset (+ offset length))))
    (when (= (length bytes) length)
      (when-let* ((text (tired--pmtiles-decompress bytes compression)))
        (condition-case nil
            (with-temp-buffer
              (insert text)
              (goto-char (point-min))
              (json-parse-buffer :object-type 'hash-table
                                 :array-type 'array))
          (error nil))))))

(defun tired-pmtiles-vector-layers (path)
  "Return the vector layer ids of the PMTiles archive at PATH as a list.
Each id is a string in metadata order.  Return nil when PATH has no
readable PMTiles metadata or when its `vector_layers' array is
missing."
  (let ((metadata (tired--pmtiles-metadata path)))
    (when (hash-table-p metadata)
      (let ((layers (gethash "vector_layers" metadata)))
        (when (vectorp layers)
          (let (ids)
            (dotimes (index (length layers))
              (let ((layer (aref layers index)))
                (when (hash-table-p layer)
                  (let ((id (gethash "id" layer)))
                    (when (stringp id)
                      (push id ids))))))
            (nreverse ids)))))))

(provide 'tired-pmtiles)

;;; tired-pmtiles.el ends here
