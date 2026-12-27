;;; tired-elements-test.el --- ERT tests for the Elements column  -*- lexical-binding: t -*-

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

;; Tests for the Elements column: the column itself, the dissectors,
;; the cache, the queue, the sort and the clear command.  The suite
;; flushes the queue by hand, because batch Emacs runs no timer.

;;; Code:

(require 'ert)

(require 'cl-lib)

(require 'seq)

(require 'tired-test-helper)

(defun tired-test--elements-cell (name)
  "Return the Elements cell of the entry called NAME."
  (aref (tired--row (tired-test--entry name) 0) 2))

;;; The column

(ert-deftest tired-elements-column-sits-between-size-and-modified ()
  "The Elements column follows Size and leads Modified."
  (tired-test--with-fixture
    (tired root)
    (should (string-prefix-p "Size" (car (aref tabulated-list-format 1))))
    (should (string-prefix-p "Elements" (car (aref tabulated-list-format 2))))
    (should (string-prefix-p "Modified" (car (aref tabulated-list-format 3))))
    (should (string-prefix-p "Mode" (car (aref tabulated-list-format 4))))
    (should (= 10 (nth 1 (aref tabulated-list-format 2))))
    (should (nth 3 (aref tabulated-list-format 2)))
    (should (string-match-p "Elements" (tired-test--header-string)))))

(ert-deftest tired-elements-column-click-sorts-the-listing ()
  "A click on the Elements header sorts by the column."
  (tired-test--with-fixture
    (tired root)
    (tired-test--click-header "Elements")
    (should (eq tired--sort-key 'elements))
    (should (eq (tired--sort-state) 'elements-asc))))

(ert-deftest tired-elements-section-row-prints-the-count-of-its-handler ()
  "A section row prints the count that its handler read."
  (tired-test--with-fixture
    (should (equal ""
                   (tired--elements-cell
                    (tired--section-create :label "x" :path "/x" :line 1))))
    (should (equal "7"
                   (tired--elements-cell
                    (tired--section-create :label "x" :path "/x" :line 1
                                           :count 7))))))

;;; Directories

(ert-deftest tired-elements-directory-counts-immediate-children ()
  "A directory counts its immediate children and never a subtree."
  (tired-test--with-fixture
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "sub"))))
    (should (= 5 (tired-elements-directory root)))
    (should (equal "3" (tired-test--elements-cell "sub")))))

(ert-deftest tired-elements-directory-counts-a-dotfile ()
  "Every name on disk counts, dotfiles included."
  (tired-test--with-fixture
    (tired root)
    (tired-test--flush-elements)
    (let ((tired--hide-dotfiles t))
      (tired-refresh)
      (should (= 5 (tired-elements-directory root))))))

(ert-deftest tired-elements-directory-count-ignores-the-filter ()
  "A filter changes the rows, not the count of a directory."
  (tired-test--with-fixture
    (tired root)
    (tired-test--flush-elements)
    (let ((before (tired--elements-value (tired-test--entry "sub"))))
      (tired--apply-filter "inner")
      (should (= before (tired--elements-value (tired-test--entry "sub")))))))

(ert-deftest tired-elements-directory-returns-nil-for-an-unreadable-directory ()
  "An unreadable directory has no element count, not a false zero."
  (tired-test--with-fixture
    (let ((broken (expand-file-name "sub" root))
          (original (symbol-function 'directory-files))
          (tired--child-cache (make-hash-table :test #'equal)))
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (directory &rest arguments)
                   (if (equal (directory-file-name
                               (expand-file-name directory))
                              (directory-file-name broken))
                       (signal 'file-error
                               (list "Opening directory" directory))
                     (apply original directory arguments)))))
        (should-not (tired-elements-directory broken))))))

(ert-deftest tired-elements-directory-returns-nil-for-a-shown-unreadable-one ()
  "A shown directory whose read failed has no element count, not zero."
  (tired-test--with-fixture
    (let ((broken (expand-file-name "sub" root))
          (original-attributes
           (symbol-function 'directory-files-and-attributes))
          (original-files (symbol-function 'directory-files)))
      (tired root)
      (tired-test--goto "sub")
      (tired-insert-subdir)
      (cl-letf (((symbol-function 'directory-files-and-attributes)
                 (lambda (directory &rest arguments)
                   (if (equal (directory-file-name
                               (expand-file-name directory))
                              (directory-file-name broken))
                       (signal 'file-error
                               (list "Reading directory" directory))
                     (apply original-attributes directory arguments)))))
        (tired-refresh))
      (should-not (tired--table broken))
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (directory &rest arguments)
                   (if (equal (directory-file-name
                               (expand-file-name directory))
                              (directory-file-name broken))
                       (signal 'file-error
                               (list "Opening directory" directory))
                     (apply original-files directory arguments)))))
        (should-not (tired-elements-directory broken))))))

(ert-deftest tired-elements-directory-counts-an-empty-directory-as-zero ()
  "An empty readable directory counts zero children."
  (tired-test--with-fixture
    (make-directory (expand-file-name "empty" root))
    (let ((tired--child-cache (make-hash-table :test #'equal)))
      (should (= 0 (tired-elements-directory
                    (expand-file-name "empty" root)))))))

(ert-deftest tired-elements-directory-returns-nil-for-a-file ()
  "A file row reaches the file dissectors, not the directory count."
  (tired-test--with-fixture
    (should-not (tired-elements-directory (expand-file-name "alpha.txt" root)))))

;;; JSON

(ert-deftest tired-elements-json-counts-an-array-and-an-object ()
  "A top-level array counts its items and an object counts its keys."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired-test--write "b.json" "{\"a\":1,\"b\":2}")
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "a.json"))))
    (should (= 2 (tired--elements-value (tired-test--entry "b.json"))))
    (should (equal "3" (tired-test--elements-cell "a.json")))))

(ert-deftest tired-elements-json-keeps-an-empty-array-at-zero ()
  "An empty container counts zero, and zero is a count."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[]")
    (tired-test--write "b.json" "{}")
    (tired root)
    (tired-test--flush-elements)
    (should (= 0 (tired--elements-value (tired-test--entry "a.json"))))
    (should (= 0 (tired--elements-value (tired-test--entry "b.json"))))
    (should (equal "0" (tired-test--elements-cell "a.json")))))

(ert-deftest tired-elements-json-ignores-another-root ()
  "A scalar or a truncated file keeps an empty cell."
  (tired-test--with-fixture
    (tired-test--write "a.json" "42")
    (tired-test--write "b.json" "[1,2")
    (tired-test--write "c.json" "")
    (tired root)
    (tired-test--flush-elements)
    (should-not (tired--elements-value (tired-test--entry "a.json")))
    (should-not (tired--elements-value (tired-test--entry "b.json")))
    (should-not (tired--elements-value (tired-test--entry "c.json")))))

(ert-deftest tired-elements-json-leaves-a-scalar-root-uncounted ()
  "Only an array or an object produces an element count."
  (tired-test--with-fixture
    (tired-test--write "a.json" "\"abc\"")
    (tired-test--write "b.json" "42")
    (tired-test--write "c.json" "true")
    (tired-test--write "d.json" "false")
    (tired-test--write "e.json" "null")
    (tired-test--write "f.json" "[1,2]")
    (tired root)
    (tired-test--flush-elements)
    (dolist (name '("a.json" "b.json" "c.json" "d.json" "e.json"))
      (should-not (tired--elements-value (tired-test--entry name))))
    (should (= 2 (tired--elements-value (tired-test--entry "f.json"))))))

(ert-deftest tired-elements-json-counts-a-nested-container ()
  "A string, an escape and a nested container stay one top-level item."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[\"a\\\"b\",2,[3,4],{\"k\":5}]")
    (tired root)
    (tired-test--flush-elements)
    (should (= 4 (tired--elements-value (tired-test--entry "a.json"))))))

(ert-deftest tired-elements-json-skips-a-file-above-the-limit ()
  "A file above `tired-elements-sync-limit' keeps an empty cell."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (let ((tired-elements-sync-limit 4))
      (tired root)
      (tired-test--flush-elements))
    (should-not (tired--elements-value (tired-test--entry "a.json")))))

;;; Markdown

(ert-deftest tired-elements-markdown-counts-the-top-level ()
  "Markdown counts the headings that the tree prints at depth zero."
  (tired-test--with-fixture
    (tired-test--write "a.md" "## A\n# B\n## C\n")
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "a.md"))))))

(ert-deftest tired-elements-markdown-keeps-a-fenced-block-out ()
  "A heading inside a fence never counts."
  (tired-test--with-fixture
    (tired-test--write "a.md" "# A\n\n```\n# hidden\n```\n\n# B\n")
    (tired-test--write "b.md" "~~~\n# hidden\n~~~\n# real\n")
    (tired root)
    (tired-test--flush-elements)
    (should (= 2 (tired--elements-value (tired-test--entry "a.md"))))
    (should (= 1 (tired--elements-value (tired-test--entry "b.md"))))))

(ert-deftest tired-elements-markdown-counts-a-setext-heading ()
  "A setext underline counts under a paragraph line alone."
  (tired-test--with-fixture
    (tired-test--write "a.md" "Title\n=====\n\nSub\n---\n")
    (tired-test--write "b.md" "---\n# A\n")
    (tired root)
    (tired-test--flush-elements)
    (should (= 1 (tired--elements-value (tired-test--entry "a.md"))))
    (should (= 1 (tired--elements-value (tired-test--entry "b.md"))))))

(ert-deftest tired-elements-markdown-returns-nil-for-a-plain-file ()
  "A file without a heading has no count."
  (tired-test--with-fixture
    (tired-test--write "a.md" "text only\n")
    (tired root)
    (tired-test--flush-elements)
    (should-not (tired--elements-value (tired-test--entry "a.md")))))

;;; CSV

(ert-deftest tired-elements-csv-counts-uncommented-rows ()
  "A CSV file counts its rows and leaves a `#' row out."
  (tired-test--with-fixture
    (tired-test--write "a.csv" "name,qty\n# c\napple,2\n\n")
    (tired root)
    (tired-test--flush-elements)
    (should (= 2 (tired--elements-value (tired-test--entry "a.csv"))))
    (should (equal "2" (tired-test--elements-cell "a.csv")))))

(ert-deftest tired-elements-csv-keeps-a-quoted-newline-in-one-row ()
  "A quoted field holds a comma and a newline, so it never splits."
  (tired-test--with-fixture
    (tired-test--write "a.csv" "id,note\n1,\"a\n# not a comment\"\n")
    (tired-test--write "b.csv" "\"a,b\",c\n")
    (tired-test--write "c.csv" "\"a\"\"b\",c\n")
    (tired root)
    (tired-test--flush-elements)
    (should (= 2 (tired--elements-value (tired-test--entry "a.csv"))))
    (should (= 1 (tired--elements-value (tired-test--entry "b.csv"))))
    (should (= 1 (tired--elements-value (tired-test--entry "c.csv"))))))

(ert-deftest tired-elements-csv-takes-crlf-and-a-last-row ()
  "A carriage return ends no row on its own, and the last row counts."
  (tired-test--with-fixture
    (tired-test--write "a.csv" "a,b\r\n1,2\r\n3,4\r\n")
    (tired-test--write "b.csv" "a,b\n1,2")
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "a.csv"))))
    (should (= 2 (tired--elements-value (tired-test--entry "b.csv"))))))

(ert-deftest tired-elements-csv-counts-an-empty-file-as-zero ()
  "An empty CSV file holds zero rows, and zero is a count."
  (tired-test--with-fixture
    (tired-test--write "a.csv" "")
    (tired-test--write "b.csv" "# only a comment\n")
    (tired root)
    (tired-test--flush-elements)
    (should (= 0 (tired--elements-value (tired-test--entry "a.csv"))))
    (should (= 0 (tired--elements-value (tired-test--entry "b.csv"))))
    (should (equal "0" (tired-test--elements-cell "a.csv")))))

;;; Parquet

(ert-deftest tired-elements-parquet-counts-the-rows ()
  "A Parquet file counts the rows of its footer."
  (tired-test--with-fixture
    (tired-test--write-bytes "a.parquet"
      (tired-test--parquet-content (tired-test--parquet-footer 42)))
    (tired root)
    (tired-test--flush-elements)
    (should (= 42 (tired--elements-value (tired-test--entry "a.parquet"))))
    (should (equal "42" (tired-test--elements-cell "a.parquet")))))

(ert-deftest tired-elements-parquet-keeps-a-foreign-file-out ()
  "A bad tail magic, a short file and an impossible length count nothing."
  (tired-test--with-fixture
    (tired-test--write-bytes "a.parquet"
      (tired-test--parquet-content (tired-test--parquet-footer 7) "PARE"))
    (tired-test--write-bytes "b.parquet" "PAR1")
    (tired-test--write-bytes "c.parquet"
      (concat "PAR1" "x" (unibyte-string 200 0 0 0) "PAR1"))
    (tired root)
    (tired-test--flush-elements)
    (should-not (tired--elements-value (tired-test--entry "a.parquet")))
    (should-not (tired--elements-value (tired-test--entry "b.parquet")))
    (should-not (tired--elements-value (tired-test--entry "c.parquet")))))

(ert-deftest tired-elements-parquet-skips-every-schema-field ()
  "The skipper walks a schema of every Thrift type."
  (let ((footer (apply #'unibyte-string
                       (append
                        (list #x15 #x02)                  ; version 1
                        (list #x19 #x1C)                  ; schema of 1
                        (list #x18 #x01 ?x)               ; name "x"
                        (list #x15 #x06)                  ; i32 3
                        (list #x16) (tired-test--leb128 600) ; i64 300
                        (list #x17 0 0 0 0 0 0 0 0)       ; double
                        (list #x19 #x25 #x02 #x04)        ; list<i32> 2
                        (list #x1B #x01 #x58 #x0E #x01 ?y) ; map<i32,binary>
                        (list #x1C #x00)                  ; nested struct
                        (list #x11)                       ; bool true
                        (list #x00)                       ; end SchemaElement
                        (list #x16) (tired-test--leb128 200000) ; rows 100000
                        (list #x00)))))
    (should (= 100000 (tired--parquet-count footer))))
  (should (eq 'eof (condition-case nil
                       (tired--parquet-count (unibyte-string #x15))
                     (tired--thrift-eof 'eof))))
  (should (eq 'invalid (condition-case nil
                           (tired--parquet-count (unibyte-string #x1F))
                         (tired--thrift-invalid 'invalid)))))

(ert-deftest tired-elements-parquet-returns-nil-without-a-row-count ()
  "A footer that ends before field 3 has no count."
  (should-not (tired--parquet-count (unibyte-string #x15 #x02 #x00))))

;;; PMTiles

(ert-deftest tired-elements-pmtiles-counts-the-vector-layers ()
  "A PMTiles file counts its vector layers without reading the tiles."
  (tired-test--with-fixture
    (tired-test--pmtiles-write
     "a.pmtiles"
     "{\"vector_layers\":[{\"id\":\"roads\"},{\"id\":\"water\"}]}")
    (let ((tired-elements-sync-limit 0))
      (tired root)
      (tired-test--flush-elements))
    (should (= 2 (tired--elements-value (tired-test--entry "a.pmtiles"))))
    (should (equal "2" (tired-test--elements-cell "a.pmtiles")))))

(ert-deftest tired-elements-pmtiles-keeps-a-foreign-file-out ()
  "A foreign or layerless file keeps an empty cell."
  (tired-test--with-fixture
    (tired-test--write-bytes "a.pmtiles" "PMTiles")
    (tired-test--pmtiles-write "b.pmtiles" "{\"name\":\"raster\"}")
    (tired root)
    (tired-test--flush-elements)
    (should-not (tired--elements-value (tired-test--entry "a.pmtiles")))
    (should-not (tired--elements-value (tired-test--entry "b.pmtiles")))))

(ert-deftest tired-elements-pmtiles-stops-at-its-dissector ()
  "A layerless PMTiles file does not reach the section fallback."
  (tired-test--with-fixture
    (tired-test--write-bytes "a.pmtiles" "PMTiles")
    (let ((calls 0))
      (cl-letf (((symbol-function 'tired-file-sections)
                 (lambda (&rest _)
                   (setq calls (1+ calls))
                   nil)))
        (tired root)
        (tired-test--flush-elements))
      (should (= 0 calls))
      (should-not (tired--elements-value (tired-test--entry "a.pmtiles"))))))

;;; WebAssembly

(ert-deftest tired-elements-wasm-counts-the-sections ()
  "A wasm file counts its section rows."
  (tired-test--with-fixture
    (tired-test--wasm-write
     "module.wasm"
     (list :id 1 :count 1)
     (list :id 10 :count 1))
    (tired root)
    (tired-test--flush-elements)
    (should (= 2 (tired--elements-value (tired-test--entry "module.wasm"))))
    (should (equal "2" (tired-test--elements-cell "module.wasm")))))

;;; ELF

(ert-deftest tired-elements-elf-counts-the-sections ()
  "An extensionless ELF file counts its section rows."
  (tired-test--with-fixture
    (tired-test--elf-write
     "binary"
     :sections (list (list :name ".text" :type 1 :flags 6 :size 4)
                     (list :name ".rodata" :type 1 :flags 2 :size 3)))
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "binary"))))
    (should (equal "3" (tired-test--elements-cell "binary")))))

;;; The chunk size

(ert-deftest tired-elements-dissectors-survive-a-chunk-boundary ()
  "A chunk size that splits the source still counts what it holds."
  (dolist (case (list (list "a.md" "text\n# A\ntext\n# B\n" 5 2)
                      (list "a.csv" "name,qty\n# c\n1,\"a\nb\"\n" 3 2)
                      (list "a.parquet"
                            (tired-test--parquet-content
                             (tired-test--parquet-footer 1234))
                            4 1234)))
    (pcase-let ((`(,name ,content ,size ,count) case))
      (ert-info ((format "%s, chunk size %d" name size))
        (tired-test--with-fixture
          (if (string-suffix-p ".parquet" name)
              (tired-test--write-bytes name content)
            (tired-test--write name content))
          (let ((tired-elements-chunk-size size))
            (tired root)
            (tired-test--flush-elements))
          (should (= count (tired--elements-value
                            (tired-test--entry name)))))))))

;;; The section fallback

(ert-deftest tired-elements-sections-count-the-top-level ()
  "Every other name counts the sections at depth zero."
  (tired-test--with-fixture
    (tired-test--write "a.org" "* A\n** B\n* C\n")
    (tired-test--write "b.el" "(defun a () 1)\n\n(defvar b 2)\n")
    (tired root)
    (tired-test--flush-elements)
    (should (= 2 (tired--elements-value (tired-test--entry "a.org"))))
    (should (= 2 (tired--elements-value (tired-test--entry "b.el"))))))

(ert-deftest tired-elements-sections-stay-out-of-a-large-file ()
  "A file above the sync limit keeps an empty cell."
  (tired-test--with-fixture
    (tired-test--write "a.org" "* A\n* B\n")
    (let ((tired-elements-sync-limit 0))
      (tired root)
      (tired-test--flush-elements))
    (should-not (tired--elements-value (tired-test--entry "a.org")))))

(ert-deftest tired-elements-sections-return-nil-without-a-handler ()
  "A file that no handler claims has no count."
  (tired-test--with-fixture
    (should-not (tired-elements-sections (expand-file-name "alpha.txt" root)))))

;;; The cache

(ert-deftest tired-elements-cache-serves-a-second-redraw ()
  "A fresh count queues no job on the next redraw."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired root)
    (tired-test--flush-elements)
    (tired-refresh)
    (should-not (tired-test--queued-jobs 'elements))))

(ert-deftest tired-elements-cache-follows-the-file ()
  "A changed file reaches the column as a new count."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "a.json"))))
    (tired-test--write "a.json" "[1,2]")
    (tired-refresh)
    (should (= 1 (length (tired-test--queued-jobs 'elements))))
    (tired-test--flush-elements)
    (should (= 2 (tired--elements-value (tired-test--entry "a.json"))))))

(ert-deftest tired-elements-cache-follows-the-hook-value ()
  "An edited hook drops the counts that it produced."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "a.json"))))
    (let ((tired-elements-functions
           (cons (lambda (path)
                   (when (string-suffix-p ".json" path) 9))
                 tired-elements-functions)))
      (tired-refresh)
      (tired-test--flush-elements)
      (should (= 9 (tired--elements-value (tired-test--entry "a.json")))))))

(ert-deftest tired-elements-clear-cache-drops-every-count ()
  "The command empties the cache and queues the shown rows again."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired root)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "a.json"))))
    (tired-elements-clear-cache)
    (should-not (tired--elements-value (tired-test--entry "a.json")))
    (should tired--queue-jobs)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "a.json"))))))

(ert-deftest tired-elements-cache-keeps-a-persistent-count ()
  "A count under a rule lands in the permanent table and stays."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (let ((tired-persistent-directories
           (list (concat "\\`" (regexp-quote root)))))
      (tired root)
      (tired-test--flush-elements)
      (let ((key (tired--path-key (expand-file-name "a.json" root))))
        (should (gethash key tired--elements-cache-permanent))
        (should-not (gethash key tired--elements-cache))
        ;; Age the entry beyond the window, so the window alone would
        ;; drop it.
        (setf (tired--elements-record-accessed
               (gethash key tired--elements-cache-permanent))
              (- (float-time) 3600))
        (tired--elements-prune)
        (should (gethash key tired--elements-cache-permanent))
        (should (= 3 (tired--elements-value
                      (tired-test--entry "a.json"))))))))

(ert-deftest tired-elements-clear-cache-has-no-listing-binding ()
  "No key and no menu entry runs `tired-elements-clear-cache'."
  (tired-test--with-fixture
    (tired root)
    (should-not (where-is-internal #'tired-elements-clear-cache
                                  tired-mode-map))
    (should (commandp #'tired-elements-clear-cache))))

(ert-deftest tired-elements-remote-path-keeps-the-cell-empty ()
  "A remote row costs no network round trip."
  (tired-test--with-fixture
    (tired root)
    (cl-letf (((symbol-function 'file-remote-p)
               (lambda (_name &rest _) "/ssh:host:")))
      (should-not (tired--elements-stamp (tired-test--entry "sub")))
      (should-not (tired--elements-value (tired-test--entry "sub")))
      (should-not (tired--elements-value (tired-test--entry "alpha.txt"))))))

;;; The queue

(ert-deftest tired-elements-budget-stops-a-pass ()
  "A spent budget leaves the job in the queue."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (let ((tired-elements-budget 0)
          (tired-directory-size-budget 0))
      (tired root)
      (should tired--queue-jobs)
      (tired--queue-run)
      (should tired--queue-jobs)
      (dolist (job tired--queue-jobs)
        (setf (tired--job-budget job) nil))
      (tired--queue-run)
      (should-not tired--queue-jobs))))

(ert-deftest tired-elements-queue-gives-way-after-a-step ()
  "Two jobs that need more than one step interleave."
  (tired-test--with-fixture
    (let* ((calls nil)
           (step (lambda (job)
                   (push (tired--elements-job-path job) calls)
                   (if (eq (tired--elements-job-state job) 'second)
                       (progn
                         (setf (tired--elements-job-count job) 0)
                         :done)
                     (setf (tired--elements-job-state job) 'second)
                     :more)))
           (jobs (mapcar (lambda (path)
                           (tired--job-create
                            :key path
                            :step #'tired--elements-advance
                            :finish #'tired--elements-finish
                            :owners (list (current-buffer))
                            :data (tired--elements-job-create
                                   :path path :step step)))
                         '("/one" "/two"))))
      (mapc #'tired--queue-enqueue (reverse jobs))
      (tired--queue-run)
      (should (equal (nreverse calls) '("/one" "/two" "/one" "/two")))
      (should-not tired--queue-jobs))))

(ert-deftest tired-elements-queue-covers-the-window-alone ()
  "A redraw queues the rows of the window, not the whole listing."
  (tired-test--with-fixture
    (dotimes (i 20) (tired-test--write (format "f%02d.txt" i) "x"))
    (let ((buffer (tired root))
          (tired-elements-lookahead 0))
      (with-current-buffer buffer
        (setq tired--queue-jobs nil)
        (clrhash tired--queue-index)
        (goto-char (point-min))
        (forward-line 3)
        (let ((end (point)))
          (cl-letf (((symbol-function 'window-end) (lambda (&rest _) end))
                    ((symbol-function 'window-start)
                     (lambda (&rest _) (point-min))))
            (tired--elements-queue)))
        (should (= 3 (length (tired-test--queued-jobs 'elements))))
        (should (< 3 (length (tired--visible-rows))))))))

(ert-deftest tired-elements-directory-uses-the-size-walk-count ()
  "The size walk answers the child count, so no directory read follows."
  (tired-test--with-fixture
    (let ((tired-directory-size t))
      (tired root)
      (tired-test--flush-sizes))
    (should (= 3 (tired--child-count (expand-file-name "sub" root))))
    (let ((reads 0)
          (original (symbol-function 'directory-files)))
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (&rest args)
                   (setq reads (1+ reads))
                   (apply original args))))
        (should (= 3 (tired-elements-directory
                      (expand-file-name "sub" root)))))
      (should (= 0 reads)))))

(ert-deftest tired-elements-scroll-queues-a-revealed-row ()
  "A scroll queues the counts of the rows that it reveals."
  (tired-test--with-fixture
    (dotimes (i 5) (tired-test--write (format "f%d.txt" i) "x"))
    (let ((buffer (tired root)))
      (with-current-buffer buffer
        (tired-test--flush-elements)
        (should-not (tired-test--queued-jobs 'elements))
        (clrhash tired--elements-cache)
        (tired--elements-queue-shown)
        (should (tired-test--queued-jobs 'elements))))))

(ert-deftest tired-elements-queue-holds-one-job-per-path ()
  "A second queue pass adds no second job for the same path."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired root)
    (let ((count (length (tired-test--queued-jobs 'elements))))
      (tired-refresh)
      (should (= count (length (tired-test--queued-jobs 'elements)))))
    (tired-test--flush-elements)
    (tired-refresh)
    (should-not (tired-test--queued-jobs 'elements))))

(ert-deftest tired-elements-dissector-error-finishes-the-job ()
  "A dissector that signals leaves no count and stops no queue."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (let ((tired-elements-functions
           (list (lambda (_path) (error "Boom"))
                 #'tired-elements-json)))
      (tired root)
      (tired-test--flush-elements))
    (should-not (tired--elements-value (tired-test--entry "a.json")))
    (should-not tired--queue-jobs)))

(ert-deftest tired-elements-reprint-repaints-a-shown-buffer ()
  "One finished count repaints its buffer once."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired root)
    (let ((count 0))
      (cl-letf (((symbol-function 'tired--redraw)
                 (lambda (&rest _) (setq count (1+ count)))))
        (tired--queue-run)
        (should (= 0 count))
        (tired--queue-reprint)
        (should (= 1 count))
        (tired--queue-reprint)
        (should (= 1 count))))))

(ert-deftest tired-elements-directory-counts-an-inserted-directory ()
  "A shown directory counts from its entry table and reads nothing."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "sub")
    (tired-insert-subdir)
    (tired-test--flush-elements)
    (should (= 3 (tired--elements-value (tired-test--entry "sub"))))
    (cl-letf (((symbol-function 'tired--directory-names)
               (lambda (&rest _) (error "Unexpected directory read"))))
      (should (= 3 (tired-elements-directory
                    (expand-file-name "sub" root)))))))

(ert-deftest tired-elements-schedule-keeps-one-timer ()
  "A pass that already waits takes no second timer."
  (let* ((original (symbol-function 'run-at-time))
         (timers 0)
         (tired--queue-timer nil))
    (cl-letf (((symbol-function 'run-at-time)
               (lambda (&rest args)
                 (setq timers (1+ timers))
                 (apply original args))))
      (unwind-protect
          (progn
            (tired--queue-schedule)
            (tired--queue-schedule)
            (should (= 1 timers)))
        (when (timerp tired--queue-timer)
          (cancel-timer tired--queue-timer))))))

(ert-deftest tired-elements-run-arms-its-successor ()
  "A pass that leaves a job arranges its successor."
  (let ((delays nil)
        (tired--queue-jobs
         (list (tired--job-create
                :step (lambda (_job) :more)
                :budget 0)))
        (tired--queue-index (make-hash-table :test #'equal)))
    (cl-letf (((symbol-function 'input-pending-p) (lambda () nil))
              ((symbol-function 'tired--queue-schedule)
               (lambda (&optional delay) (push delay delays))))
      (tired--queue-run)
      (should (equal (list nil) delays))
      (should tired--queue-jobs))))

;;; The sort

(ert-deftest tired-elements-sort-puts-an-unknown-count-last ()
  "A row without a count lists after a row with one, both ways."
  (tired-test--with-fixture
    (tired-test--write "a.json" "[1,2,3]")
    (tired root)
    (tired-test--flush-elements)
    (tired--sort-by-column 'elements)
    (let ((names (tired-test--names)))
      (should (< (seq-position names "a.json")
                 (seq-position names "alpha.txt"))))
    (tired--sort-by-column 'elements 'reverse)
    (let ((names (tired-test--names)))
      (should (< (seq-position names "a.json")
                 (seq-position names "alpha.txt"))))))

(provide 'tired-elements-test)

;;; tired-elements-test.el ends here
