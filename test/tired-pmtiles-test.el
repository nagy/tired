;;; tired-pmtiles-test.el --- Tests for tired-pmtiles  -*- lexical-binding: t; -*-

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

;; The header of a PMTiles archive is a fixed 127-byte layout, so a
;; fixture is the header bytes plus a metadata section.  Write a
;; fixture, read it back and compare the vector layer ids against what
;; the builder put in.

;;; Code:

(require 'ert)
(require 'tired-pmtiles)

(require 'tired-test-helper)

(defconst tired-test--pmtiles-gzip-metadata
  (unibyte-string
   31 139 8 0 0 0 0 0 2 255 171 86 42 75 77 46 201 47 138 207 73 172
   76 45 42 86 178 138 174 86 202 76 81 178 82 42 202 79 76 41 86 170
   213 129 114 203 19 75 82 139 148 106 99 107 1 79 172 212 96 49 0 0
   0)
  "Gzip metadata for a fixture that names roads and water.")

(defconst tired-test--pmtiles-gzip-padded
  (unibyte-string
   31 139 8 0 0 0 0 0 2 255 171 86 42 75 77 46 201 47 138 207 73 172
   76 45 42 86 178 138 174 86 202 76 81 178 82 42 202 79 76 41 86 170
   141 85 24 5 163 96 20 140 130 81 48 10 70 193 144 7 181 0 70 116
   131 36 242 7 0 0)
  "Gzip metadata that expands past the ratio guard to 2034 bytes.")

(ert-deftest tired-pmtiles-vector-layers-read-the-metadata ()
  "The vector layer ids follow metadata order, wherever it sits."
  (tired-test--with-fixture
    (tired-test--pmtiles-write
     "a.pmtiles"
     (concat "{\"vector_layers\":[{\"id\":\"roads\"},"
             "{\"fields\":{}},{\"id\":\"water\"}]}")
     nil 256)
    (should (equal '("roads" "water")
                   (tired-pmtiles-vector-layers
                    (expand-file-name "a.pmtiles" root))))))

(ert-deftest tired-pmtiles-vector-layers-read-gzip-metadata ()
  "A gzip metadata section decompresses without an external program."
  (tired-test--with-fixture
    (tired-test--write-bytes
      "a.pmtiles"
      (tired-test--pmtiles-content
       tired-test--pmtiles-gzip-metadata 2))
    (should (equal '("roads" "water")
                   (tired-pmtiles-vector-layers
                    (expand-file-name "a.pmtiles" root))))))

(ert-deftest tired-pmtiles-vector-layers-bound-gzip-output ()
  "A large gzip range uses the capped child process."
  (skip-unless (executable-find "gzip"))
  (tired-test--with-fixture
    (tired-test--write-bytes
      "a.pmtiles"
      (tired-test--pmtiles-content tired-test--pmtiles-gzip-padded 2))
    (let ((tired-pmtiles-metadata-limit 4096))
      (should (equal '("roads")
                     (tired-pmtiles-vector-layers
                      (expand-file-name "a.pmtiles" root)))))
    (let ((tired-pmtiles-metadata-limit 1000))
      (should-not (tired-pmtiles-vector-layers
                   (expand-file-name "a.pmtiles" root))))))

(ert-deftest tired-pmtiles-vector-layers-refuse-a-bad-archive ()
  "A foreign magic, version, compression or JSON yields no layers."
  (tired-test--with-fixture
    (tired-test--write-bytes "short.pmtiles" "PMTiles")
    (tired-test--write-bytes
      "magic.pmtiles"
      (let ((bytes (string-to-list
                    (tired-test--pmtiles-content "{}"))))
        (setcar bytes ?X)
        (apply #'unibyte-string bytes)))
    (tired-test--write-bytes
      "version.pmtiles"
      (let ((bytes (string-to-list
                    (tired-test--pmtiles-content "{}"))))
        (setcar (nthcdr 7 bytes) 2)
        (apply #'unibyte-string bytes)))
    (tired-test--write-bytes
      "zstd.pmtiles"
      (tired-test--pmtiles-content "{}" 4))
    (tired-test--write-bytes
      "json.pmtiles"
      (tired-test--pmtiles-content "not json"))
    (dolist (name '("short.pmtiles" "magic.pmtiles" "version.pmtiles"
                    "zstd.pmtiles" "json.pmtiles"))
      (ert-info ((format "%s" name))
        (should-not (tired-pmtiles-vector-layers
                     (expand-file-name name root)))))))

(ert-deftest tired-pmtiles-vector-layers-skip-a-bad-layer ()
  "An entry without a string id stays out, and a missing key is nil."
  (tired-test--with-fixture
    (tired-test--pmtiles-write
     "a.pmtiles"
     (concat "{\"vector_layers\":[{\"id\":7},{\"id\":\"roads\"},"
             "{\"id\":\"\"},{}]}"))
    (tired-test--pmtiles-write "b.pmtiles" "{\"name\":\"raster\"}")
    (tired-test--pmtiles-write "c.pmtiles" "{\"vector_layers\":[]}")
    (should (equal '("roads" "")
                   (tired-pmtiles-vector-layers
                    (expand-file-name "a.pmtiles" root))))
    (should-not (tired-pmtiles-vector-layers
                 (expand-file-name "b.pmtiles" root)))
    (should-not (tired-pmtiles-vector-layers
                 (expand-file-name "c.pmtiles" root)))))

(ert-deftest tired-pmtiles-vector-layers-refuse-a-large-metadata-range ()
  "A metadata range past the limit yields no layers."
  (tired-test--with-fixture
    (tired-test--pmtiles-write
     "a.pmtiles"
     "{\"vector_layers\":[{\"id\":\"roads\"}]}")
    (let ((tired-pmtiles-metadata-limit 4))
      (should-not (tired-pmtiles-vector-layers
                   (expand-file-name "a.pmtiles" root))))))

(provide 'tired-pmtiles-test)

;;; tired-pmtiles-test.el ends here
