;;; tired-wasm-test.el --- Tests for tired-wasm  -*- lexical-binding: t -*-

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

;; A WebAssembly module is a header followed by length-prefixed
;; sections, so a fixture is a header and a list of section bodies.
;; Write a fixture, read it back and compare the plists against what
;; the builder put in.

;;; Code:

(require 'ert)
(require 'tired-wasm)

(require 'tired-test-helper)

(ert-deftest tired-wasm-sections-read-the-section-headers ()
  "A core WebAssembly module yields its sections in file order."
  (tired-test--with-fixture
    (tired-test--wasm-write
     "a.wasm"
     (list :id 1 :count 2 :payload "xx")
     (list :id 2 :count 3)
     (list :id 0 :name "name" :payload (unibyte-string 1 2 3))
     (list :id 10 :count 141 :payload "x"))
    (let ((sections (tired-wasm-sections
                     (expand-file-name "a.wasm" root))))
      (should (equal '("type" "import" "name" "code")
                     (mapcar (lambda (section) (plist-get section :name))
                             sections)))
      (should (equal '(1 2 0 10)
                     (mapcar (lambda (section) (plist-get section :id))
                             sections)))
      (should (equal '(0 1 2 3)
                     (mapcar (lambda (section) (plist-get section :index))
                             sections)))
      (should (equal '(10 15 18 28)
                     (mapcar (lambda (section) (plist-get section :offset))
                             sections)))
      (should (equal '(3 1 8 3)
                     (mapcar (lambda (section) (plist-get section :size))
                             sections)))
      (should (equal '(2 3 nil 141)
                     (mapcar (lambda (section) (plist-get section :count))
                             sections))))))

(ert-deftest tired-wasm-sections-keep-an-empty-custom-name ()
  "A custom section with an empty name keeps the empty string."
  (tired-test--with-fixture
    (tired-test--wasm-write
     "a.wasm"
     (list :id 0 :name "" :payload (unibyte-string 7)))
    (let ((section (car (tired-wasm-sections
                         (expand-file-name "a.wasm" root)))))
      (should (equal "" (plist-get section :name)))
      (should (= 0 (plist-get section :id)))
      (should (= 2 (plist-get section :size))))))

(ert-deftest tired-wasm-sections-follow-a-symbolic-link ()
  "A symlink to a wasm file reads the target's sections."
  (tired-test--with-fixture
    (tired-test--wasm-write
     "real.wasm"
     (list :id 1 :count 1)
     (list :id 10 :count 1))
    (make-symbolic-link "real.wasm" (expand-file-name "link.wasm" root))
    (let ((sections (tired-wasm-sections
                     (expand-file-name "link.wasm" root))))
      (should (equal '("type" "code")
                     (mapcar (lambda (section) (plist-get section :name))
                             sections))))))

(ert-deftest tired-wasm-sections-reject-a-bad-file ()
  "A foreign, short, broken or truncated module yields no sections."
  (tired-test--with-fixture
    (tired-test--write-bytes "foreign.wasm" "not a wasm file")
    (tired-test--write-bytes "short.wasm" (unibyte-string 0 ?a ?s ?m))
    (tired-test--write-bytes
     "version.wasm"
     (let ((bytes (copy-sequence (tired-test--wasm-content
                                  (list :id 1 :count 1)))))
       (aset bytes 4 2)
       bytes))
    (tired-test--write-bytes
     "truncated.wasm"
     (concat (unibyte-string 0 ?a ?s ?m 1 0 0 0)
             (unibyte-string 1 5)
             "xx"))
    (tired-test--write-bytes
     "unnamed.wasm"
     (concat (unibyte-string 0 ?a ?s ?m 1 0 0 0)
             (unibyte-string 0 0)))
    (tired-test--write-bytes
     "long-leb.wasm"
     (concat (unibyte-string 0 ?a ?s ?m 1 0 0 0)
             (unibyte-string 1 #x80 #x80 #x80 #x80 #x80 #x00)))
    (dolist (name '("foreign.wasm" "short.wasm" "version.wasm"
                    "truncated.wasm" "unnamed.wasm" "long-leb.wasm"))
      (ert-info ((format "%s" name))
        (should-not (tired-wasm-sections
                     (expand-file-name name root)))))))

(ert-deftest tired-wasm-sections-bound-a-custom-name ()
  "A custom name past the name limit yields no sections."
  (tired-test--with-fixture
    (tired-test--wasm-write
     "long.wasm"
     (list :id 0 :name (make-string (1+ tired-wasm-name-limit) ?a)))
    (should-not (tired-wasm-sections
                 (expand-file-name "long.wasm" root)))))

(provide 'tired-wasm-test)

;;; tired-wasm-test.el ends here
