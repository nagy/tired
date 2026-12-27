;;; tired-wasm.el --- Read the sections of a WebAssembly file  -*- lexical-binding: t -*-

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

;; A core WebAssembly module is a header followed by a sequence of
;; sections.  Each section has a one-byte id, an unsigned LEB128 byte
;; length and its payload.  This library reads the header and walks the
;; section headers alone, so the code and data payloads never enter
;; memory.
;;
;; Design notes for a change in this file:
;;
;; - The magic `\0asm' is shared by core modules and components, and
;;   the version bytes separate them.  Only the core version 1 is
;;   accepted; a component returns nil.
;; - The section header is at most one id byte and five LEB128 bytes.
;;   A range read returns the header, and a short range or a malformed
;;   LEB128 rejects the module.  Every payload must fit in the file.
;;   The file attributes follow a symbolic link, so a symlinked module
;;   takes the target size for the walk.
;; - `tired-wasm-section-limit' bounds the number of sections that a
;;   crafted file can make the walk read, and `tired-wasm-name-limit'
;;   bounds the name of one custom section.
;; - A custom section begins with its name as a length-prefixed UTF-8
;;   string.  A custom section without a name, or with a name that runs
;;   past its payload, rejects the module.
;; - A section whose payload is a vector begins with its element count.
;;   The count comes from the first LEB128 of the payload, so a code
;;   section names its function count without reading any code.  The
;;   start and custom sections carry no count.
;; - The section id selects a fixed printable name.  An unknown id gets
;;   a numeric label instead of rejecting a future format.
;; - The reader returns one plist per section in file order.  The
;;   section handler gives each row a synthetic ordinal line, because a
;;   WebAssembly file has no lines.  Function bodies and data segments
;;   stay out of the reader; a later change can add rows below the code
;;   and data sections without changing this header walk.

;;; Code:

(defconst tired-wasm-section-limit 4096
  "Largest number of sections that a WebAssembly reader accepts.")

(defconst tired-wasm-name-limit 1024
  "Largest custom section name, in bytes, that the reader accepts.")

(defconst tired--wasm-header
  (unibyte-string 0 ?a ?s ?m 1 0 0 0)
  "Magic bytes and version of a core WebAssembly module.")

(defconst tired--wasm-section-names
  '((0 . "custom")
    (1 . "type")
    (2 . "import")
    (3 . "function")
    (4 . "table")
    (5 . "memory")
    (6 . "global")
    (7 . "export")
    (8 . "start")
    (9 . "element")
    (10 . "code")
    (11 . "data")
    (12 . "data_count")
    (13 . "tag"))
  "Names of the WebAssembly section ids, by value.")

(defconst tired--wasm-counted-sections '(1 2 3 4 5 6 7 9 10 11 12 13)
  "Section ids whose payload begins with a vector count.")

(defun tired--wasm-attributes (path)
  "Return the file attributes of PATH, following a symbolic link."
  (declare (side-effect-free t))
  (let ((attributes (file-attributes path)))
    (when (and attributes
               (stringp (file-attribute-type attributes)))
      (setq attributes (ignore-errors
                         (file-attributes (file-truename path)))))
    attributes))

(defun tired--wasm-range (path start end)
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

(defun tired--wasm-uleb (string offset end)
  "Return (VALUE . NEXT) for the unsigned LEB128 in STRING at OFFSET before END."
  (declare (pure t) (side-effect-free t))
  (let ((value 0)
        (shift 0)
        (index offset)
        (count 0)
        (done nil)
        (valid t))
    (while (and (not done) valid (< count 5))
      (if (>= index end)
          (setq valid nil)
        (let ((byte (aref string index)))
          (setq index (1+ index)
                count (1+ count))
          (if (and (= count 5) (> byte 15))
              (setq valid nil)
            (setq value (+ value (ash (logand byte 127) shift)))
            (when (zerop (logand byte 128))
              (setq done t))
            (setq shift (+ shift 7))))))
    (and valid done (cons value index))))

(defun tired--wasm-custom-name (path start size)
  "Return the custom section name of PATH from START with SIZE, or nil."
  (declare (side-effect-free t))
  (when (> size 0)
    (let* ((limit (min size (+ 5 tired-wasm-name-limit)))
           (bytes (tired--wasm-range path start (+ start limit))))
      (when (and bytes (= (length bytes) limit))
        (let ((parsed (tired--wasm-uleb bytes 0 (length bytes))))
          (when parsed
            (let ((name-length (car parsed))
                  (name-start (cdr parsed)))
              (when (and (<= name-length tired-wasm-name-limit)
                         (<= (+ name-start name-length) size))
                (decode-coding-string
                 (substring bytes name-start (+ name-start name-length))
                 'utf-8)))))))))

(defun tired--wasm-count (path start size)
  "Return the vector count of PATH from START with SIZE, or nil."
  (declare (side-effect-free t))
  (when (> size 0)
    (let ((length (min size 5)))
      (let ((bytes (tired--wasm-range path start (+ start length))))
        (when (and bytes (= (length bytes) length))
          (let ((parsed (tired--wasm-uleb bytes 0 length)))
            (and parsed (car parsed))))))))

(defun tired-wasm-sections (path)
  "Return the sections of the WebAssembly file at PATH as plists, or nil."
  (declare (side-effect-free t))
  (when-let* ((attributes (tired--wasm-attributes path))
              (size (file-attribute-size attributes))
              ((integerp size))
              ((>= size 8))
              (header (tired--wasm-range path 0 8))
              ((equal header tired--wasm-header)))
    (let ((offset 8)
          (index 0)
          (failed nil)
          sections)
      (while (and (not failed) (< offset size))
        (if (>= index tired-wasm-section-limit)
            (setq failed t)
          (let* ((end (min size (+ offset 11)))
                 (head (tired--wasm-range path offset end)))
            (if (or (null head) (< (length head) 2))
                (setq failed t)
              (let ((id (aref head 0))
                    (parsed (tired--wasm-uleb head 1 (length head))))
                (if (null parsed)
                    (setq failed t)
                  (let* ((payload-size (car parsed))
                         (payload-start (+ offset (cdr parsed)))
                         (known (cdr (assq id tired--wasm-section-names))))
                    (if (or (> payload-start size)
                            (> payload-size (- size payload-start)))
                        (setq failed t)
                      (let ((name (if (= id 0)
                                      (tired--wasm-custom-name
                                       path payload-start payload-size)
                                    (or known
                                        (format "section-%d" id)))))
                        (if (null name)
                            (setq failed t)
                          (push (list :index index
                                      :id id
                                      :name name
                                      :offset payload-start
                                      :size payload-size
                                      :count (and (memq id
                                                        tired--wasm-counted-sections)
                                                  (tired--wasm-count
                                                   path payload-start
                                                   payload-size)))
                                sections)
                          (setq offset (+ payload-start payload-size)
                                index (1+ index))))))))))))
      (and (not failed) (nreverse sections)))))

(provide 'tired-wasm)

;;; tired-wasm.el ends here
