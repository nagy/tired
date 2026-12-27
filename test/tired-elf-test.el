;;; tired-elf-test.el --- Tests for tired-elf  -*- lexical-binding: t -*-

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

;; The section table of an ELF file is a fixed-width record per section
;; behind a fixed-width header, so a fixture is the header, the table
;; and a name table.  Write a fixture, read it back and compare the
;; plists against what the builder put in.

;;; Code:

(require 'ert)
(require 'tired-elf)

(require 'tired-test-helper)

(ert-deftest tired-elf-sections-read-the-64-bit-table ()
  "A 64-bit little-endian ELF file yields its sections in order."
  (tired-test--with-fixture
    (tired-test--elf-write
     "a.elf"
     :sections (list (list :name ".text" :type 1 :flags 6
                           :address #x1000 :offset #x200 :size 4
                           :align 16)
                     (list :name ".data" :type 1 :flags 3
                           :address #x2000 :offset #x300 :size 8)))
    (let ((sections (tired-elf-sections
                     (expand-file-name "a.elf" root))))
      (should (equal '("" ".text" ".data" ".shstrtab")
                     (mapcar (lambda (section) (plist-get section :name))
                             sections)))
      (should (equal '(0 1 2 3)
                     (mapcar (lambda (section) (plist-get section :index))
                             sections)))
      (let ((text (nth 1 sections)))
        (should (equal "PROGBITS" (plist-get text :type)))
        (should (equal "AX" (plist-get text :flags)))
        (should (= #x1000 (plist-get text :address)))
        (should (= #x200 (plist-get text :offset)))
        (should (= 4 (plist-get text :size)))
        (should (= 16 (plist-get text :align))))
      (should (equal "WA" (plist-get (nth 2 sections) :flags)))
      (should (equal "STRTAB" (plist-get (nth 3 sections) :type))))))

(ert-deftest tired-elf-sections-read-the-32-bit-big-endian-table ()
  "A 32-bit big-endian ELF file yields the same fields."
  (tired-test--with-fixture
    (tired-test--elf-write
     "a.elf"
     :class 32 :endian 'big
     :sections (list (list :name ".rodata" :type 1 :flags 2
                           :address #x10 :offset #x20 :size 3)))
    (let ((section (nth 1 (tired-elf-sections
                           (expand-file-name "a.elf" root)))))
      (should (equal ".rodata" (plist-get section :name)))
      (should (equal "PROGBITS" (plist-get section :type)))
      (should (equal "A" (plist-get section :flags)))
      (should (= #x10 (plist-get section :address)))
      (should (= #x20 (plist-get section :offset)))
      (should (= 3 (plist-get section :size))))))

(ert-deftest tired-elf-sections-read-extended-numbering ()
  "The count and name index can sit in section zero."
  (tired-test--with-fixture
    (tired-test--elf-write
     "a.elf"
     :extended t
     :sections (list (list :name ".text" :type 1 :flags 6 :size 4)))
    (let ((sections (tired-elf-sections
                     (expand-file-name "a.elf" root))))
      (should (equal '("" ".text" ".shstrtab")
                     (mapcar (lambda (section) (plist-get section :name))
                             sections)))
      (should (= 2 (length (cdr sections)))))))

(ert-deftest tired-elf-sections-reject-a-bad-file ()
  "A foreign, short or broken ELF file yields no sections."
  (tired-test--with-fixture
    (tired-test--write-bytes "foreign.elf" "not an ELF")
    (tired-test--write-bytes "short.elf" "\177ELF")
    (tired-test--write-bytes
     "bad-class.elf"
     (let ((bytes (copy-sequence (tired-test--elf-content))))
       (aset bytes 4 3)
       bytes))
    (tired-test--write-bytes
     "unterminated.elf"
     (let* ((bytes (copy-sequence (tired-test--elf-content)))
            (last (1- (length bytes))))
       (aset bytes last ?x)
       bytes))
    (dolist (name '("foreign.elf" "short.elf" "bad-class.elf"
                    "unterminated.elf"))
      (ert-info ((format "%s" name))
        (should-not (tired-elf-sections
                     (expand-file-name name root)))))))

(provide 'tired-elf-test)

;;; tired-elf-test.el ends here
