;;; tired-elf.el --- Read the section table of an ELF file  -*- lexical-binding: t -*-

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

;; An ELF file names its sections in a table at the offset of
;; `e_shoff'.  The table is a fixed-width record per section, and a
;; separate string table holds the section names, so this library reads
;; the header, the section table and the name table alone.  The section
;; data and program headers stay out of the read, and a listing shows
;; the sections of a large binary without copying it.
;;
;; Design notes for a change in this file:
;;
;; - The ELF header comes in two widths and two byte orders.  `EI_CLASS'
;;   selects the 32-bit or 64-bit layout, and `EI_DATA' selects the
;;   little-endian or big-endian reads of every field.
;; - Extended numbering keeps a count above 65535 or a name table index
;;   above 65535.  A zero `e_shnum' takes the count from `sh_size' of
;;   section zero, and `SHN_XINDEX' takes the name table index from its
;;   `sh_link'.  Read section zero first when either applies.
;; - `tired-elf-table-limit' bounds the section table and the name
;;   table, and a range read that returns fewer bytes than its range
;;   rejects a truncated file.  `tired-elf-name-limit' bounds one
;;   section name, and the name scan walks the sorted offsets once so a
;;   crafted table cannot make a quadratic scan.
;; - The reader returns every section, including the null section at
;;   index zero, so a caller can name the table alone.  The section
;;   handler drops the null section and gives each row a synthetic
;;   ordinal line, because an ELF file has no lines.

;;; Code:

(require 'cl-lib)

(defconst tired-elf-table-limit (* 4 1024 1024)
  "Largest section table or section name table, in bytes, to read.")

(defconst tired-elf-name-limit 1024
  "Largest section name, in bytes, that the reader accepts.")

(defun tired--elf-range (path start end)
  "Return the bytes of PATH from START to END as a unibyte string."
  (declare (side-effect-free t))
  (when (and (integerp start) (integerp end)
             (>= start 0) (< start end))
    (condition-case nil
        (with-temp-buffer
          (set-buffer-multibyte nil)
          (insert-file-contents-literally path nil start end)
          (buffer-string))
      (error nil))))

(defun tired--elf-u16 (string offset little)
  "Return the 16-bit integer of STRING at OFFSET in byte order LITTLE."
  (declare (pure t) (side-effect-free t))
  (let ((first (aref string offset))
        (second (aref string (+ offset 1))))
    (if little
        (+ first (ash second 8))
      (+ (ash first 8) second))))

(defun tired--elf-u32 (string offset little)
  "Return the 32-bit integer of STRING at OFFSET in byte order LITTLE."
  (declare (pure t) (side-effect-free t))
  (let ((a (aref string offset))
        (b (aref string (+ offset 1)))
        (c (aref string (+ offset 2)))
        (d (aref string (+ offset 3))))
    (if little
        (+ a (ash b 8) (ash c 16) (ash d 24))
      (+ (ash a 24) (ash b 16) (ash c 8) d))))

(defun tired--elf-u64 (string offset little)
  "Return the 64-bit integer of STRING at OFFSET in byte order LITTLE."
  (declare (pure t) (side-effect-free t))
  (if little
      (+ (tired--elf-u32 string offset little)
         (ash (tired--elf-u32 string (+ offset 4) little) 32))
    (+ (ash (tired--elf-u32 string offset little) 32)
       (tired--elf-u32 string (+ offset 4) little))))

(defconst tired--elf-types
  '((0 . "NULL")
    (1 . "PROGBITS")
    (2 . "SYMTAB")
    (3 . "STRTAB")
    (4 . "RELA")
    (5 . "HASH")
    (6 . "DYNAMIC")
    (7 . "NOTE")
    (8 . "NOBITS")
    (9 . "REL")
    (10 . "SHLIB")
    (11 . "DYNSYM")
    (14 . "INIT_ARRAY")
    (15 . "FINI_ARRAY")
    (16 . "PREINIT_ARRAY")
    (17 . "GROUP")
    (18 . "SYMTAB_SHNDX")
    (19 . "RELR")
    (#x6ffffff5 . "GNU_ATTRIBUTES")
    (#x6ffffff6 . "GNU_HASH")
    (#x6ffffff7 . "GNU_LIBLIST")
    (#x6ffffffd . "GNU_verdef")
    (#x6ffffffe . "GNU_verneed")
    (#x6fffffff . "GNU_versym"))
  "Names of the ELF section types, by value.")

(defconst tired--elf-flag-characters
  '((1 . ?W)
    (2 . ?A)
    (4 . ?X)
    (16 . ?M)
    (32 . ?S)
    (64 . ?I)
    (128 . ?L)
    (256 . ?O)
    (512 . ?G)
    (1024 . ?T)
    (2048 . ?C))
  "Flag bits of an ELF section and their printed letters.")

(defun tired--elf-type-text (value)
  "Return the name of the ELF section type VALUE."
  (declare (pure t) (side-effect-free t))
  (or (cdr (assq value tired--elf-types))
      (format "0x%x" value)))

(defun tired--elf-flags-text (flags)
  "Return the printed flag letters of the ELF section FLAGS."
  (declare (pure t) (side-effect-free t))
  (let (chars)
    (dolist (entry tired--elf-flag-characters)
      (unless (zerop (logand flags (car entry)))
        (push (cdr entry) chars)))
    (apply #'string (nreverse chars))))

(defun tired--elf-section (table offset index class little)
  "Return the section of TABLE at OFFSET, numbered INDEX, for CLASS and LITTLE."
  (declare (pure t) (side-effect-free t))
  (if (= class 2)
      (list :index index
            :name-index (tired--elf-u32 table offset little)
            :type (tired--elf-type-text
                   (tired--elf-u32 table (+ offset 4) little))
            :flags (tired--elf-flags-text
                    (tired--elf-u64 table (+ offset 8) little))
            :address (tired--elf-u64 table (+ offset 16) little)
            :offset (tired--elf-u64 table (+ offset 24) little)
            :size (tired--elf-u64 table (+ offset 32) little)
            :link (tired--elf-u32 table (+ offset 40) little)
            :info (tired--elf-u32 table (+ offset 44) little)
            :align (tired--elf-u64 table (+ offset 48) little)
            :entsize (tired--elf-u64 table (+ offset 56) little))
    (list :index index
          :name-index (tired--elf-u32 table offset little)
          :type (tired--elf-type-text
                 (tired--elf-u32 table (+ offset 4) little))
          :flags (tired--elf-flags-text
                  (tired--elf-u32 table (+ offset 8) little))
          :address (tired--elf-u32 table (+ offset 12) little)
          :offset (tired--elf-u32 table (+ offset 16) little)
          :size (tired--elf-u32 table (+ offset 20) little)
          :link (tired--elf-u32 table (+ offset 24) little)
          :info (tired--elf-u32 table (+ offset 28) little)
          :align (tired--elf-u32 table (+ offset 32) little)
          :entsize (tired--elf-u32 table (+ offset 36) little))))

(defun tired--elf-name-map (names starts)
  "Return a table of names in NAMES at the offsets STARTS, or nil."
  (declare (side-effect-free t))
  (let ((sorted (sort (delete-dups (copy-sequence starts)) #'<))
        (end -1)
        (table (make-hash-table :test #'eql))
        (valid t))
    (while (and valid sorted)
      (let ((start (car sorted)))
        (setq sorted (cdr sorted))
        (cond
         ((or (not (integerp start)) (< start 0)
              (>= start (length names)))
          (setq valid nil))
         (t
          (when (< end start)
            (setq end (cl-position 0 names :start start)))
          (cond
           ((null end) (setq valid nil))
           ((> (- end start) tired-elf-name-limit) (setq valid nil))
           (t (puthash start (substring names start end) table)))))))
    (and valid table)))

(defun tired-elf-sections (path)
  "Return the sections of the ELF file at PATH as plists, or nil."
  (declare (side-effect-free t))
  (when-let* ((header (tired--elf-range path 0 64))
              ((>= (length header) 52))
              ((string= (substring header 0 4) "\177ELF")))
    (let ((class (aref header 4))
          (data (aref header 5)))
      (when (and (memq class '(1 2))
                 (memq data '(1 2)))
        (let* ((wide (= class 2))
               (little (= data 1))
               (header-length (if wide 64 52))
               (entry-length (if wide 64 40)))
          (when (>= (length header) header-length)
            (let* ((shoff (if wide
                              (tired--elf-u64 header #x28 little)
                            (tired--elf-u32 header #x20 little)))
                   (shentsize (if wide
                                  (tired--elf-u16 header #x3a little)
                                (tired--elf-u16 header #x2e little)))
                   (shnum (if wide
                              (tired--elf-u16 header #x3c little)
                            (tired--elf-u16 header #x30 little)))
                   (shstrndx (if wide
                                 (tired--elf-u16 header #x3e little)
                               (tired--elf-u16 header #x32 little))))
              (when (and (> shoff 0)
                         (>= shentsize entry-length))
                (let* ((extended (or (zerop shnum) (= shstrndx #xffff)))
                       (first (when extended
                                (let ((bytes (tired--elf-range
                                              path shoff
                                              (+ shoff shentsize))))
                                  (when (and bytes
                                             (>= (length bytes) entry-length))
                                    (tired--elf-section
                                     bytes 0 0 class little))))))
                  (when (or (not extended) first)
                    (when (zerop shnum)
                      (setq shnum (plist-get first :size)))
                    (when (= shstrndx #xffff)
                      (setq shstrndx (plist-get first :link)))
                    (when (and (integerp shnum)
                               (integerp shstrndx)
                               (> shnum 0)
                               (> shstrndx 0)
                               (< shstrndx shnum))
                      (let ((table-length (* shnum shentsize)))
                        (when (<= table-length tired-elf-table-limit)
                          (let ((table (tired--elf-range
                                        path shoff (+ shoff table-length))))
                            (when (and table (= (length table) table-length))
                              (let (sections)
                                (dotimes (index shnum)
                                  (push (tired--elf-section
                                         table (* index shentsize) index
                                         class little)
                                        sections))
                                (setq sections (nreverse sections))
                                (let* ((name-section (nth shstrndx sections))
                                       (name-offset
                                        (plist-get name-section :offset))
                                       (name-size (plist-get name-section :size)))
                                  (when (and (integerp name-offset)
                                             (integerp name-size)
                                             (> name-size 0)
                                             (<= name-size
                                                 tired-elf-table-limit))
                                    (let ((names (tired--elf-range
                                                  path name-offset
                                                  (+ name-offset name-size))))
                                      (when (and names
                                                 (= (length names) name-size))
                                        (let ((name-map
                                               (tired--elf-name-map
                                                names
                                                (mapcar
                                                 (lambda (section)
                                                   (plist-get section
                                                              :name-index))
                                                 sections))))
                                          (when name-map
                                            (dolist (section sections)
                                              (plist-put section :name
                                                         (gethash
                                                          (plist-get section
                                                                     :name-index)
                                                          name-map "")))
                                            sections))))))))))))))))))))))

(provide 'tired-elf)

;;; tired-elf.el ends here
