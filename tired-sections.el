;;; tired-sections.el --- Section handlers for Tired  -*- lexical-binding: t -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy
;; URL: https://github.com/nagy/tired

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

;; The section handlers that turn one file into `tired-section'
;; structs: Org, Emacs Lisp, Rust, Blood, Python, Go, Markdown, Cargo,
;; SQLite, Parquet, PMTiles, ELF, WebAssembly and tar.  The framework that
;; calls a handler stays in `tired-core', so a new handler costs one rule
;; in `tired-file-handlers'.
;;
;; A handler receives the file name, runs in a temporary buffer, selects
;; its own major mode, calls `font-lock-ensure' and returns plists.  It
;; takes no hard dependency: a grammar loads at run time and the handler
;; returns nil without it.  `tired-section-file-size-limit' guards every
;; handler, because a handler reads the whole file, and a skipped file
;; writes no cache entry.
;;
;; Design notes for a change in this file:
;;
;; - A label takes its faces from the fontified buffer, so a handler
;;   calls `font-lock-ensure' after it selects its mode.  Without that
;;   call a tree-sitter buffer holds no face and every row falls back to
;;   the section face.  The mode and its library are optional: the walker
;;   requires the library with NOERROR, calls the mode only when it is
;;   bound and creates the parser when the mode leaves none, so a missing
;;   mode package leaves plain names with a keyword prefix.
;; - `treesit-node-text' keeps the buffer text properties unless the
;;   second argument is non-nil.  Leave the argument out for a label and
;;   pass t for a key that a comparison or a column measurement reads.
;; - A source span may carry more than a face: an org link brings a
;;   `keymap', a `mouse-face' and an `invisible' property, and the last
;;   one hides half a row.  `tired--paint-missing-face' rebuilds the
;;   label from a copy with no property at all, so it drops every other
;;   property in the same walk that paints the two face properties.
;; - A fenced Markdown block names another language, and its grammar may
;;   be absent, so the parse binds `treesit-auto-install-grammar' to nil.
;; - Section depth subtracts the level of the first section, or an Org
;;   file whose first heading is `**' indents from a phantom parent.  A
;;   fold hides descendants until a section of equal or lower level
;;   appears.
;; - The Org label span comes from the title text, not from the stars.
;;   Org 31 gives `:title' as a string and an older Org gives a list, so
;;   only a string reaches `search-forward' and a miss falls back to
;;   `:raw-value'.
;; - The org narrow option stays out of the parsed section, so
;;   `tired--org-open-heading' reads it at open time and a change needs no
;;   re-parse.
;; - A handler with no real line gives each section a distinct synthetic
;;   `:line' and an `:action', because fold state and the point restore
;;   key on (PATH . LINE).
;; - A Rust, Blood, Go or Python row repeats the prefix of its source
;;   line.  `tired--treesit-keyword-text' copies that prefix and paints
;;   each part that the major mode left plain, so a buffer that fontifies
;;   nothing still shows a keyword.  `tired--rust-prefix-start' skips a
;;   visibility modifier, so `pub' never widens a row.  A Blood row joins
;;   every `name' child, so a dotted name stays whole and a comment
;;   between parts stays out, and `tired--blood-kept-text' drops
;;   attributes, pins and comments from the source span but keeps a
;;   `pub' or `priv' visibility.  A Blood impl label ends at its type
;;   field, because the grammar gives an impl no body field; a
;;   namespace label joins its keyword and name children, so a comment
;;   and the optional semicolon stay out.
;; - A decorated Python definition starts at its first decorator, both
;;   in the label and in the line that RET visits, through the `:line'
;;   key of a tree-sitter spec.  A Python walk caps at
;;   `tired-python-section-depth' through the `:max-depth' key, which
;;   drops a deeper subtree instead of a single row.  A module-level
;;   assignment is the only Python row that is not a definition, so a
;;   local variable and a class attribute stay out.
;; - The Go handler keeps a declaration that sits at the top level
;;   alone.  A method indents under the type that the file declares above
;;   it, through `tired--go-type-starts', which fills on first use.  The
;;   method also names the line of that type row as its parent, so the
;;   listing keeps source order and a function between the two rows still
;;   leaves the fold on the type.  A method declared before its type takes
;;   no parent and stays at level zero.
;; - The Emacs Lisp handler skips whitespace and comments with
;;   `forward-comment' and drops a form that
;;   `tired--elisp-hidden-heads' names.  The dropped form keeps its
;;   lines, so the rows around it keep their own lines.
;; - The tar handler reads raw bytes, so it sets the buffer unibyte before
;;   the walk, or a NUL byte in a header moves every block offset.
;;   `jka-compr' decompresses the archive during that read, so one parser
;;   serves every suffix.  A pax record and a GNU long-name record change
;;   the name and the size of the member that follows them, so the walk
;;   clears both after it emits a member.
;; - A Parquet handler names itself in `tired-section-path-handlers',
;;   because the footer that it reads sits at the end of the file and the
;;   framework copies a whole file into a buffer first.  The reader stays
;;   in `tired-parquet', so this file holds the labels alone.  A LIST or
;;   MAP field inserts a `REPEATED' group named `list' or `key_value',
;;   and that row carries no fact of its own, so it stays out and its
;;   child moves up one level.  A group without a logical type prints
;;   `STRUCT', which the format names nowhere.
;; - The KiCad schematic handler scans one token at a time and never reads
;;   a whole form, so the library symbol block passes in linear time.  The
;;   tokenizer honours a quoted string with its backslash escapes and a
;;   bar-delimited atom, so a parenthesis inside a value or an embedded
;;   file never moves the depth count.  A placed unit takes its own row,
;;   because KiCad writes one symbol node per unit, and a virtual symbol
;;   whose reference starts with `#' stands for a net and stays out.
;; - The PMTiles handler names itself in `tired-section-path-handlers',
;;   because the metadata range sits wherever the header names it and a
;;   whole-archive copy would cost one buffer per byte of tile data.
;;   The reader stays in `tired-pmtiles', so this file holds the labels
;;   alone.  A vector layer has no line in the archive, so each row takes
;;   a synthetic ordinal.
;; - The ELF handler names itself in `tired-section-path-handlers',
;;   because a binary can be large and the reader touches the header,
;;   section table and name table alone.  The reader stays in
;;   `tired-elf', so this file holds the labels alone.  The null section
;;   at index zero stays out, and each row takes a synthetic ordinal
;;   because an ELF file has no lines.  The section size fills the Size
;;   column.  The magic handler map selects it by the `\177ELF' prefix,
;;   so an extensionless executable expands.
;; - The WebAssembly handler names itself in `tired-section-path-handlers',
;;   because a module can be large and the reader walks the section headers
;;   alone.  The reader stays in `tired-wasm', so this file holds the labels
;;   alone.  A custom section prints its own name with a `custom:' prefix,
;;   and each row takes a synthetic ordinal because a module has no lines.
;;   The payload size fills the Size column.  The filename rule and the
;;   `\0asm' magic prefix select it.
;; - The SQLite handler names itself in `tired-section-path-handlers',
;;   because SQLite reads the database pages itself and a whole-file copy
;;   would cost one buffer per byte of the database.  The table size reads
;;   `dbstat' in one statement, with index pages mapped to their table
;;   through `sqlite_master', because `dbstat' names each index alone.
;;   Tables include their indexes; a view has no pages and keeps an empty
;;   Size cell.  A build without `dbstat' leaves every size empty rather
;;   than failing the section list.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'tired-core)
(require 'tired-parquet)
(require 'tired-pmtiles)
(require 'tired-elf)
(require 'tired-wasm)

;; This user option lives in `treesit', which loads at run time.  A plain
;; `defvar' marks the variable special, so a binding stays dynamic and
;; byte compilation stays quiet.
(defvar treesit-auto-install-grammar)

(declare-function org-element-map "org-element"
                  (data types fun &optional info first-match no-recursion
                        with-affiliated no-footnotes))
(declare-function org-element-parse-buffer "org-element"
                  (&optional granularity visible-only))
(declare-function org-element-property "org-element" (property element))
(declare-function org-narrow-to-subtree "org" (&optional arg))
(declare-function treesit-available-p "treesit" nil)
(declare-function treesit-buffer-root-node "treesit" (&optional language))
(declare-function treesit-node-child-by-field-name "treesit"
                  (node field-name))
(declare-function treesit-node-child "treesit" (node n &optional named))
(declare-function treesit-node-child-count "treesit" (node &optional named))
(declare-function treesit-node-children "treesit" (node &optional named))
(declare-function treesit-node-end "treesit" (node))
(declare-function treesit-node-field-name "treesit" (node))
(declare-function treesit-node-start "treesit" (node))
(declare-function treesit-node-parent "treesit" (node))
(declare-function treesit-node-text "treesit" (node &optional no-propertize))
(declare-function treesit-node-type "treesit" (node))
(declare-function treesit-parser-create "treesit"
                  (language &optional buffer no-reuse tag))
(declare-function treesit-ready-p "treesit" (language &optional quiet))
(declare-function sqlite-available-p "sqlite.c" nil)
(declare-function sqlite-close "sqlite.c" (db))
(declare-function sqlite-open "sqlite.c" (file &optional readonly disable-uri))
(declare-function sqlite-select "sqlite.c"
                  (db query &optional values return-type))

(defun tired--org-open-heading (section &optional other-window)
  "Visit SECTION's org heading and narrow, in another window with OTHER-WINDOW."
  (let ((buffer (tired--visit-section section other-window)))
    (when (and tired-org-narrow-on-open
               (buffer-live-p buffer))
      (with-current-buffer buffer
        (when (derived-mode-p 'org-mode)
          (require 'org)
          (ignore-errors (org-narrow-to-subtree)))))))

(defun tired--org-heading-span (headline)
  "Return the (BEG . END) buffer span of the title of HEADLINE."
  (save-excursion
    (goto-char (org-element-property :begin headline))
    (when (re-search-forward "^\\*+[ \t]+" (line-end-position) t)
      (let ((title (org-element-property :title headline)))
        (when (and (stringp title)
                   (not (string-empty-p title))
                   (search-forward title (line-end-position) t))
          (cons (match-beginning 0) (match-end 0)))))))

(defun tired--org-section-label (headline)
  "Return the title of HEADLINE with the faces of its source text."
  (let* ((span (tired--org-heading-span headline))
         (text (and span (buffer-substring (car span) (cdr span)))))
    (if (and text (text-property-not-all 0 (length text) 'face nil text))
        text
      (or (org-element-property :raw-value headline) ""))))

(defun tired-file-sections-org (_path)
  "Return the headings of the current org buffer as section plists."
  (require 'org)
  (require 'org-element)
  (delay-mode-hooks (org-mode))
  (font-lock-ensure)
  (org-element-map (org-element-parse-buffer 'headline) 'headline
    (lambda (headline)
      (list :label (tired--org-section-label headline)
            :line (line-number-at-pos (org-element-property :begin headline))
            :level (org-element-property :level headline)
            :kind 'heading
            :action #'tired--org-open-heading))))

(defconst tired--elisp-read-error (make-symbol "tired--read-error")
  "Sentinel that marks a form which `read' rejected.")

(defconst tired--elisp-hidden-heads '(declare-function)
  "Head symbols that the Emacs Lisp handler leaves out of a listing.")

(defun tired--elisp-label (form)
  "Return a short label for the top-level FORM, or nil."
  (declare (pure t) (side-effect-free t))
  (when (consp form)
    (let ((head (car form))
          (argument (cadr form)))
      (cond
       ((not (symbolp head)) nil)
       ((null argument) (symbol-name head))
       ((symbolp argument) (format "%s %s" head argument))
       ((and (consp argument)
             (eq (car argument) 'quote)
             (symbolp (cadr argument)))
        (format "%s %s" head (cadr argument)))
       (t (symbol-name head))))))

(defun tired--elisp-label-spans (form start)
  "Return the source spans of the head and the argument of FORM at START."
  (when (and (consp form)
             (symbolp (car form))
             (eq (char-after start) ?\())
    (save-excursion
      (goto-char start)
      (forward-char 1)
      (forward-comment (point-max))
      (let ((head-start (point))
            spans)
        (forward-sexp 1)
        (push (cons head-start (point)) spans)
        (forward-comment (point-max))
        (while (memq (char-after) '(?\' ?`))
          (forward-char 1))
        (let ((argument (cadr form)))
          (when (or (and argument (symbolp argument))
                    (and (consp argument)
                         (eq (car argument) 'quote)
                         (symbolp (cadr argument))))
            (let ((argument-start (point)))
              (forward-sexp 1)
              (push (cons argument-start (point)) spans))))
        (nreverse spans)))))

(defun tired--elisp-fontified-label (form start)
  "Return the label of FORM at START with the faces of its source text."
  (when-let* ((label (tired--elisp-label form)))
    (let* ((spans (tired--elisp-label-spans form start))
           (pieces (mapcar (lambda (span)
                             (buffer-substring (car span) (cdr span)))
                           spans)))
      (if (and pieces
               (equal (mapconcat #'substring-no-properties pieces " ") label))
          (mapconcat #'identity pieces " ")
        label))))

(defun tired-file-sections-elisp (_path)
  "Return the top-level forms of the current Emacs Lisp buffer."
  (delay-mode-hooks (emacs-lisp-mode))
  (font-lock-ensure)
  (let (sections)
    (goto-char (point-min))
    (while (progn (forward-comment (point-max)) (not (eobp)))
      (let ((start (point))
            (form (condition-case nil
                      (read (current-buffer))
                    (error tired--elisp-read-error))))
        (if (eq form tired--elisp-read-error)
            (goto-char (point-max))
          (let ((label (unless (memq (car-safe form)
                                     tired--elisp-hidden-heads)
                         (tired--elisp-fontified-label form start))))
            (when label
              (push (list :label label
                          :line (line-number-at-pos start)
                          :level 0
                          :kind (if (string-prefix-p "def"
                                                     (symbol-name (car form)))
                                    'definition
                                  'form))
                    sections))))))
    (nreverse sections)))

(defun tired--treesit-keyword-string (kind)
  "Return KIND as a string that carries `font-lock-keyword-face'."
  (declare (pure t) (side-effect-free t))
  (propertize (symbol-name kind) 'face 'font-lock-keyword-face))

(defun tired--treesit-collapse-space (string)
  "Return STRING with each run of whitespace replaced by one space."
  (let ((position 0)
        (end (length string))
        (parts nil))
    (while (< position end)
      (let ((space (string-match "[ \t\n\r\f]+" string position)))
        (if (and space (< space end))
            (progn
              (when (< position space)
                (push (substring string position space) parts))
              (push " " parts)
              (setq position (match-end 0)))
          (push (substring string position end) parts)
          (setq position end))))
    (string-trim (apply #'concat (nreverse parts)))))

(defun tired--treesit-keyword-propertize (text)
  "Return TEXT with `font-lock-keyword-face' on its unfaced parts."
  (when (and text (> (length text) 0))
    (let ((position 0)
          (size (length text)))
      (while (< position size)
        (let ((next (or (next-single-property-change position 'face
                                                     text size)
                        size)))
          (unless (get-text-property position 'face text)
            (add-text-properties position next
                                 '(face font-lock-keyword-face)
                                 text))
          (setq position next))))
    text))

(defun tired--treesit-keyword-text (start end)
  "Return the source text from START to END as a keyword prefix."
  (tired--treesit-keyword-propertize
   (tired--treesit-collapse-space (buffer-substring start end))))

(defun tired--treesit-prefixed-label (prefix name)
  "Return PREFIX and NAME as one label, separated by a space."
  (declare (pure t) (side-effect-free t))
  (if (and prefix (> (length prefix) 0))
      (concat prefix " " name)
    name))

(defun tired--rust-prefix-start (node)
  "Return the position where the prefix text of NODE starts."
  (declare (side-effect-free t))
  (if-let* ((visibility
             (seq-find (lambda (child)
                         (equal (treesit-node-type child)
                                "visibility_modifier"))
                       (treesit-node-children node))))
      (treesit-node-end visibility)
    (treesit-node-start node)))

(defun tired--rust-section-label (node kind)
  "Return the label for the Rust item NODE of KIND."
  (if (equal (treesit-node-type node) "impl_item")
      (if-let* ((body (treesit-node-child-by-field-name node "body")))
          (or (tired--treesit-keyword-text (tired--rust-prefix-start node)
                                           (treesit-node-start body))
              (tired--treesit-keyword-string kind))
        (tired--treesit-keyword-string kind))
    (if-let* ((name (treesit-node-child-by-field-name node "name")))
        (tired--treesit-prefixed-label
         (tired--treesit-keyword-text (tired--rust-prefix-start node)
                                      (treesit-node-start name))
         (treesit-node-text name))
      (tired--treesit-keyword-string kind))))

(defconst tired--rust-section-spec
  '(:language rust
    :mode rust-ts-mode
    :kinds (("function_item" . function)
            ("function_signature_item" . function)
            ("struct_item" . struct)
            ("enum_item" . enum)
            ("union_item" . union)
            ("trait_item" . trait)
            ("impl_item" . impl)
            ("mod_item" . module)
            ("type_item" . type)
            ("const_item" . const)
            ("static_item" . static)
            ("macro_definition" . macro))
    :containers ("impl_item" "mod_item" "trait_item")
    :label tired--rust-section-label)
  "Tree-sitter section spec for a Rust file.")

(defconst tired--blood-label-skip-types
  '("attribute" "pin" "line_comment" "doc_comment")
  "Blood node types whose text stays out of a section label.")

(defun tired--blood-skip-spans (node start end)
  "Return spans under NODE between START and END that a label drops."
  (declare (side-effect-free t))
  (let (spans)
    (dolist (child (treesit-node-children node))
      (let ((child-start (treesit-node-start child))
            (child-end (treesit-node-end child)))
        (when (and (< child-start end) (> child-end start))
          (if (member (treesit-node-type child)
                      tired--blood-label-skip-types)
              (push (cons child-start child-end) spans)
            (dolist (span (tired--blood-skip-spans child start end))
              (push span spans))))))
    spans))

(defun tired--blood-kept-text (node start end)
  "Return the collapsed text of NODE from START to END without noise."
  (let ((position start)
        (parts nil))
    (dolist (span (sort (tired--blood-skip-spans node start end)
                        (lambda (a b) (< (car a) (car b)))))
      (when (< position (car span))
        (push (buffer-substring position (car span)) parts))
      (setq position (max position (cdr span))))
    (when (< position end)
      (push (buffer-substring position end) parts))
    (let ((text (tired--treesit-collapse-space
                 (apply #'concat (nreverse parts)))))
      (unless (string-empty-p text) text))))

(defun tired--blood-prefix-text (node start end)
  "Return the keyword-faced text of NODE from START to END without noise."
  (tired--treesit-keyword-propertize
   (tired--blood-kept-text node start end)))

(defun tired--blood-name-fields (node)
  "Return the name field children of NODE in order."
  (declare (side-effect-free t))
  (let (fields)
    (dolist (child (treesit-node-children node))
      (when (equal (treesit-node-field-name child) "name")
        (push child fields)))
    (nreverse fields)))

(defun tired--blood-namespace-label (node kind)
  "Return the label for the Blood namespace NODE of KIND."
  (let ((children (seq-remove
                   (lambda (child)
                     (let ((type (treesit-node-type child)))
                       (or (member type tired--blood-label-skip-types)
                           (equal type ";"))))
                   (treesit-node-children node))))
    (if (cdr children)
        (tired--treesit-prefixed-label
         (tired--treesit-keyword-propertize
          (tired--treesit-collapse-space
           (treesit-node-text (car children))))
         (mapconcat #'treesit-node-text (cdr children) ""))
      (tired--treesit-keyword-string kind))))

(defun tired--blood-section-label (node kind)
  "Return the label for the Blood NODE of KIND."
  (let ((start (treesit-node-start node))
        (type (treesit-node-type node)))
    (cond
     ((equal type "namespace_item")
      (tired--blood-namespace-label node kind))
     ((equal type "impl_item")
      (if-let* ((target (treesit-node-child-by-field-name node "type"))
                (prefix (tired--blood-prefix-text
                         node start (treesit-node-end target))))
          prefix
        (tired--treesit-keyword-string kind)))
     (t
      (if-let* ((fields (tired--blood-name-fields node))
                (prefix (tired--blood-prefix-text
                         node start (treesit-node-start (car fields))))
                (name (mapconcat #'treesit-node-text fields "")))
          (tired--treesit-prefixed-label prefix name)
        (tired--treesit-keyword-string kind))))))

(defconst tired--blood-section-spec
  '(:language blood
    :mode blood-ts-mode
    :require blood-ts-mode
    :kinds (("fn_item" . function)
            ("struct_item" . struct)
            ("enum_item" . enum)
            ("trait_item" . trait)
            ("impl_item" . impl)
            ("type_item" . type)
            ("const_item" . const)
            ("service_item" . service)
            ("layer_item" . layer)
            ("bundle_item" . bundle)
            ("namespace_item" . namespace)
            ("test_item" . test))
    :containers ("impl_item" "trait_item" "service_item"
                 "layer_item" "bundle_item")
    :label tired--blood-section-label)
  "Tree-sitter section spec for a Blood file.")

(defconst tired--markdown-section-spec
  '(:language markdown
    :mode markdown-ts-mode
    :require markdown-ts-mode
    :kinds (("atx_heading" . heading)
            ("setext_heading" . heading))
    :label tired--markdown-section-label
    :level tired--markdown-section-level)
  "Tree-sitter section spec for a Markdown file.")

(defun tired--treesit-field-text (node fields)
  "Return the text of the first field of NODE that FIELDS names."
  (declare (side-effect-free t))
  (seq-some (lambda (field)
              (when-let* ((child (treesit-node-child-by-field-name
                                  node field)))
                (treesit-node-text child)))
            fields))

(defun tired--treesit-kind (node spec)
  "Return the section kind that NODE gets from SPEC, or nil."
  (declare (side-effect-free t))
  (alist-get (treesit-node-type node) (plist-get spec :kinds)
             nil nil #'equal))

(defun tired--treesit-label (node kind spec)
  "Return the label for NODE of KIND under SPEC."
  (if-let* ((function (plist-get spec :label)))
      (funcall function node kind)
    (format "%s %s" kind
            (or (tired--treesit-field-text
                 node (or (plist-get spec :fields) '("name")))
                "?"))))

(defun tired--treesit-level (node spec depth)
  "Return the level for NODE under SPEC, or DEPTH."
  (if-let* ((function (plist-get spec :level)))
      (funcall function node)
    depth))

(defun tired--treesit-line (node spec)
  "Return the line that NODE starts on under SPEC."
  (if-let* ((function (plist-get spec :line)))
      (funcall function node)
    (line-number-at-pos (treesit-node-start node))))

(defun tired--treesit-shown-p (node spec)
  "Return non-nil when NODE appears as a section under SPEC."
  (let ((filter (plist-get spec :filter)))
    (or (null filter) (funcall filter node))))

(defun tired--treesit-parent (node spec)
  "Return the parent line that NODE gets from SPEC, or nil."
  (when-let* ((function (plist-get spec :parent)))
    (funcall function node)))

(defun tired--treesit-walk (node spec depth)
  "Return section plists of NODE and children under SPEC at DEPTH."
  (let ((max-depth (plist-get spec :max-depth)))
    (when (or (null max-depth) (<= depth max-depth))
      (let* ((kind (tired--treesit-kind node spec))
             (here (when (and kind (tired--treesit-shown-p node spec))
                     (list (list :label (tired--treesit-label node kind spec)
                                 :line (tired--treesit-line node spec)
                                 :level (tired--treesit-level node spec depth)
                                 :parent (tired--treesit-parent node spec)
                                 :kind kind))))
             (next-depth (if (member (treesit-node-type node)
                                     (plist-get spec :containers))
                             (1+ depth)
                           depth)))
        (append here
                (mapcan (lambda (child)
                          (tired--treesit-walk child spec next-depth))
                        (treesit-node-children node t)))))))

(defun tired--treesit-sections (spec)
  "Return the section plists of the current buffer according to SPEC."
  (require 'treesit)
  (let ((language (plist-get spec :language))
        ;; A fenced Markdown code block names another language, and a
        ;; missing grammar there must not raise an install question
        ;; while the listing parses a file.
        (treesit-auto-install-grammar nil))
    (when (and (treesit-available-p) (treesit-ready-p language t))
      (when-let* ((library (plist-get spec :require)))
        (require library nil t))
      (when-let* ((mode (plist-get spec :mode)))
        (when (fboundp mode)
          (delay-mode-hooks (funcall mode))))
      ;; Fontify the whole buffer once, so every label below can copy
      ;; the faces of its source text.
      (font-lock-ensure)
      ;; A mode that is absent leaves no parser, so create one and reuse
      ;; any that the mode already made.
      (treesit-parser-create language)
      (when-let* ((root (treesit-buffer-root-node language)))
        (tired--treesit-walk root spec 0)))))

(defun tired--markdown-section-level (node)
  "Return the heading level of the Markdown NODE."
  (declare (side-effect-free t))
  (if (equal (treesit-node-type node) "atx_heading")
      (length (treesit-node-text (treesit-node-child node 0) t))
    (if (seq-some (lambda (child)
                    (equal (treesit-node-type child) "setext_h1_underline"))
                  (treesit-node-children node))
        1
      2)))

(defun tired--markdown-section-label (node _kind)
  "Return the text of the Markdown heading NODE without its marker."
  (declare (side-effect-free t))
  (let ((content (or (treesit-node-child-by-field-name
                      node "heading_content")
                     node)))
    (string-trim (treesit-node-text content))))

(defun tired-file-sections-rust (_path)
  "Return the items of the current Rust buffer as section plists."
  (tired--treesit-sections tired--rust-section-spec))

(defun tired-file-sections-blood (_path)
  "Return the items of the current Blood buffer as section plists."
  (tired--treesit-sections tired--blood-section-spec))

(defun tired-file-sections-markdown (_path)
  "Return the headings of the current Markdown buffer as section plists."
  (tired--treesit-sections tired--markdown-section-spec))

(defcustom tired-python-section-depth nil
  "Largest Python section nesting level that the handler emits."
  :type '(choice (const :tag "Every level" nil) integer)
  :group 'tired)

(defun tired--python-definition-start (node)
  "Return the start of NODE, or of the decorators above it."
  (declare (side-effect-free t))
  (let ((parent (treesit-node-parent node)))
    (if (and parent
             (equal (treesit-node-type parent) "decorated_definition"))
        (treesit-node-start parent)
      (treesit-node-start node))))

(defun tired--python-section-line (node)
  "Return the line that the Python section NODE starts on."
  (declare (side-effect-free t))
  (line-number-at-pos (tired--python-definition-start node)))

(defun tired--python-assignment-label (node kind)
  "Return the label for the Python assignment NODE of KIND."
  (if-let* ((right (treesit-node-child-by-field-name node "right"))
            (prefix (tired--treesit-keyword-text (treesit-node-start node)
                                                 (treesit-node-start right)))
            (target (string-trim (string-remove-suffix "="
                                                       (string-trim prefix)))))
      (if (string-empty-p target)
          (tired--treesit-keyword-string kind)
        target)
    (tired--treesit-keyword-string kind)))

(defun tired--python-section-label (node kind)
  "Return the label for the Python NODE of KIND."
  (if (equal (treesit-node-type node) "assignment")
      (tired--python-assignment-label node kind)
    (if-let* ((name (treesit-node-child-by-field-name node "name")))
        (tired--treesit-prefixed-label
         (tired--treesit-keyword-text (tired--python-definition-start node)
                                      (treesit-node-start name))
         (treesit-node-text name))
      (tired--treesit-keyword-string kind))))

(defun tired--python-node-shown-p (node)
  "Return non-nil when NODE belongs in a Python listing."
  (declare (side-effect-free t))
  (if (equal (treesit-node-type node) "assignment")
      (let* ((statement (treesit-node-parent node))
             (root (and statement
                        (equal (treesit-node-type statement)
                               "expression_statement")
                        (treesit-node-parent statement))))
        (and root (equal (treesit-node-type root) "module")))
    t))

(defconst tired--python-section-spec
  '(:language python
    :mode python-ts-mode
    :kinds (("function_definition" . function)
            ("class_definition" . class)
            ("assignment" . variable))
    :containers ("class_definition" "function_definition")
    :filter tired--python-node-shown-p
    :label tired--python-section-label
    :line tired--python-section-line)
  "Tree-sitter section spec for a Python file.")

(defun tired-file-sections-python (_path)
  "Return the classes, defs and module-level assignments of this Python buffer."
  (let ((spec tired--python-section-spec))
    (when tired-python-section-depth
      (setq spec (append spec (list :max-depth tired-python-section-depth))))
    (tired--treesit-sections spec)))

(defvar tired--go-type-starts nil
  "Hash table of every top-level Go type name of the current buffer.")

(defun tired--go-collect-type-starts ()
  "Return a hash table from each top-level Go type name to its start."
  (declare (side-effect-free t))
  (let ((root (treesit-buffer-root-node 'go))
        (table (make-hash-table :test #'equal)))
    (dolist (declaration (and root (treesit-node-children root t)))
      (when (equal (treesit-node-type declaration) "type_declaration")
        (dolist (spec (treesit-node-children declaration t))
          (when (equal (treesit-node-type spec) "type_spec")
            (when-let* ((name (treesit-node-child-by-field-name spec "name")))
              (puthash (treesit-node-text name t)
                       (treesit-node-start spec)
                       table))))))
    table))

(defun tired--go-type-start (name)
  "Return the position of the Go type NAME in this buffer, or nil."
  (unless tired--go-type-starts
    (setq tired--go-type-starts (tired--go-collect-type-starts)))
  (gethash name tired--go-type-starts))

(defun tired--go-receiver-name (node)
  "Return the receiver type name of the Go method declaration NODE."
  (declare (side-effect-free t))
  (when-let* ((receiver (treesit-node-child-by-field-name node "receiver"))
              (parameter (seq-find (lambda (child)
                                     (equal (treesit-node-type child)
                                            "parameter_declaration"))
                                   (treesit-node-children receiver t)))
              (type (treesit-node-child-by-field-name parameter "type")))
    (let ((text (treesit-node-text type t)))
      (setq text (replace-regexp-in-string "\\`\\*+" "" text))
      (replace-regexp-in-string "\\[.*\\'" "" text))))

(defun tired--go-name-texts (node)
  "Return the declared names of the Go constant or variable spec NODE."
  (declare (side-effect-free t))
  (let (names)
    (dotimes (index (treesit-node-child-count node t))
      (let ((child (treesit-node-child node index t)))
        (when (and (equal (treesit-node-type child) "identifier")
                   (equal (treesit-node-field-name child) "name"))
          (push (treesit-node-text child) names))))
    (nreverse names)))

(defun tired--go-section-label (node kind)
  "Return the label for the Go NODE of KIND."
  (let ((name (pcase (treesit-node-type node)
                ((or "const_spec" "var_spec")
                 (or (string-join (tired--go-name-texts node) ", ") "?"))
                (_ (or (tired--treesit-field-text node '("name")) "?")))))
    (if (member (treesit-node-type node)
                '("function_declaration" "method_declaration"))
        (tired--treesit-prefixed-label
         (when-let* ((child (treesit-node-child-by-field-name node "name")))
           (tired--treesit-keyword-text (treesit-node-start node)
                                        (treesit-node-start child)))
         name)
      (tired--treesit-prefixed-label (tired--treesit-keyword-string kind)
                                     name))))

(defun tired--go-node-shown-p (node)
  "Return non-nil when NODE belongs in a Go listing."
  (declare (side-effect-free t))
  (let* ((parent (treesit-node-parent node))
         (container (and parent (treesit-node-parent parent))))
    (or (null parent)
        (equal (treesit-node-type parent) "source_file")
        (and container
             (equal (treesit-node-type container) "source_file")))))

(defun tired--go-node-level (node)
  "Return the level of the Go NODE."
  (if (and (equal (treesit-node-type node) "method_declaration")
           (when-let* ((name (tired--go-receiver-name node))
                       (start (tired--go-type-start name)))
             (< start (treesit-node-start node))))
      1
    0))

(defun tired--go-node-parent (node)
  "Return the line of the Go type that holds the method NODE."
  (when (equal (treesit-node-type node) "method_declaration")
    (when-let* ((name (tired--go-receiver-name node))
                (start (tired--go-type-start name)))
      (when (< start (treesit-node-start node))
        (line-number-at-pos start)))))

(defconst tired--go-section-spec
  '(:language go
    :mode go-ts-mode
    :require go-ts-mode
    :kinds (("function_declaration" . function)
            ("method_declaration" . method)
            ("type_spec" . type)
            ("const_spec" . const)
            ("var_spec" . var))
    :filter tired--go-node-shown-p
    :label tired--go-section-label
    :level tired--go-node-level
    :parent tired--go-node-parent)
  "Tree-sitter section spec for a Go file.")

(defun tired-file-sections-go (_path)
  "Return the declarations of the current Go buffer as section plists."
  (let ((tired--go-type-starts nil))
    (tired--treesit-sections tired--go-section-spec)))

(defconst tired--cargo-tables '("features" "dependencies"
                                "dev-dependencies" "build-dependencies")
  "Table names that the Cargo manifest handler lists.")

(defconst tired--cargo-section-spec
  '(:language toml
    :mode toml-ts-mode
    :require toml-ts-mode
    :kinds (("table" . table)
            ("table_array_element" . table)
            ("pair" . dependency))
    :containers ("table" "table_array_element")
    :filter tired--cargo-node-shown-p
    :label tired--cargo-section-label)
  "Tree-sitter section spec for a Cargo manifest.")

(defun tired--toml-unquote (text)
  "Return TEXT without the quotes of a TOML string."
  (declare (pure t) (side-effect-free t))
  (if (and (> (length text) 1)
           (memq (aref text 0) '(?\" ?'))
           (eq (aref text 0) (aref text (1- (length text)))))
      (substring text 1 -1)
    text))

(defun tired--toml-key-node (node)
  "Return the key node of the TOML pair or table NODE, or nil."
  (declare (side-effect-free t))
  (seq-find (lambda (child)
              (member (treesit-node-type child)
                      '("bare_key" "quoted_key" "dotted_key")))
            (treesit-node-children node t)))

(defun tired--toml-key (node)
  "Return the key text of the TOML pair or table NODE."
  (declare (side-effect-free t))
  (when-let* ((child (tired--toml-key-node node)))
    (if (equal (treesit-node-type child) "quoted_key")
        (tired--toml-unquote (treesit-node-text child t))
      (treesit-node-text child t))))

(defun tired--toml-key-label (node)
  "Return the key text of the TOML pair or table NODE with its faces."
  (declare (side-effect-free t))
  (when-let* ((child (tired--toml-key-node node)))
    (if (equal (treesit-node-type child) "quoted_key")
        (tired--toml-unquote (treesit-node-text child))
      (treesit-node-text child))))

(defun tired--toml-pair-value (node)
  "Return the value node of the TOML pair NODE, or nil."
  (declare (side-effect-free t))
  (seq-find (lambda (child)
              (not (member (treesit-node-type child)
                           '("bare_key" "quoted_key" "dotted_key"
                             "comment"))))
            (treesit-node-children node t)))

(defun tired--toml-field-node (table name)
  "Return the value node that TABLE holds for the pair NAME."
  (declare (side-effect-free t))
  (when-let* ((pair (seq-find (lambda (child)
                                (and (equal (treesit-node-type child) "pair")
                                     (equal (tired--toml-key child) name)))
                              (treesit-node-children table t))))
    (tired--toml-pair-value pair)))

(defun tired--toml-field-text (table name)
  "Return the plain value text that TABLE holds for the pair NAME."
  (declare (side-effect-free t))
  (when-let* ((value (tired--toml-field-node table name)))
    (treesit-node-text value t)))

(defun tired--cargo-node-shown-p (node)
  "Return non-nil when NODE belongs in a Cargo manifest listing."
  (declare (side-effect-free t))
  (pcase (treesit-node-type node)
    ((or "table" "table_array_element")
     (member (tired--toml-key node) tired--cargo-tables))
    ("pair"
     (member (tired--toml-key (treesit-node-parent node)) tired--cargo-tables))))

(defun tired--cargo-version (value)
  "Return the version text of the TOML pair VALUE."
  (declare (side-effect-free t))
  (pcase (and value (treesit-node-type value))
    ("string" (tired--toml-unquote (treesit-node-text value)))
    ("inline_table"
     (when-let* ((node (tired--toml-field-node value "version")))
       (tired--toml-unquote (treesit-node-text node))))))

(defun tired--cargo-badges (value)
  "Return the badge strings of the TOML pair VALUE."
  (declare (side-effect-free t))
  (when (and value (equal (treesit-node-type value) "inline_table"))
    (delq nil
          (list (when (equal (tired--toml-field-text value "optional") "true")
                  "[optional]")
                (when (equal (tired--toml-field-text value "default-features")
                             "false")
                  "[no-default]")))))

(defvar tired--cargo-columns nil
  "Column widths of the Cargo manifest in the current buffer.")

;; One key column and one version column span the whole file, so a
;; feature arrow, a dependency version and a dependency badge each
;; start at the same place, the way elastic tabstops align a block.
;; The labels stay plain strings, so the filter, the copy commands and
;; the tests read them like any other label.
(defun tired--cargo-measure ()
  "Return the column widths of the four listed tables in this buffer."
  (or tired--cargo-columns
      (setq tired--cargo-columns
            (let ((root (treesit-buffer-root-node 'toml))
                  (key-width 0)
                  (version-width 0))
              (dolist (table (and root (treesit-node-children root t)))
                (when (member (tired--toml-key table) tired--cargo-tables)
                  (dolist (pair (treesit-node-children table t))
                    (when (equal (treesit-node-type pair) "pair")
                      (setq key-width
                            (max key-width
                                 (length (or (tired--toml-key pair) ""))))
                      (when-let* ((version (tired--cargo-version
                                            (tired--toml-pair-value pair))))
                        (setq version-width
                              (max version-width (length version))))))))
              (cons key-width version-width)))))

(defun tired--cargo-pad (text width)
  "Return TEXT padded with spaces to WIDTH characters."
  (declare (pure t) (side-effect-free t))
  (concat text (make-string (max 0 (- width (length text))) ?\s)))

(defun tired--cargo-padded-key (key)
  "Return KEY padded to the key column of the Cargo manifest."
  (tired--cargo-pad key (car (tired--cargo-measure))))

(defun tired--cargo-padded-version (version)
  "Return VERSION padded to the version column of the manifest."
  (tired--cargo-pad version (cdr (tired--cargo-measure))))

(defun tired--cargo-table-label (node)
  "Return the label of the Cargo table NODE."
  (declare (side-effect-free t))
  (concat (or (tired--toml-key-label node) "")
          (format " (%d)"
                  (seq-count (lambda (child)
                               (equal (treesit-node-type child) "pair"))
                             (treesit-node-children node t)))))

(defun tired--cargo-member-texts (value)
  "Return the member texts of the TOML array VALUE with their faces."
  (declare (side-effect-free t))
  (when (and value (equal (treesit-node-type value) "array"))
    (mapcar (lambda (child)
              (tired--toml-unquote (treesit-node-text child)))
            (seq-filter (lambda (child)
                          (equal (treesit-node-type child) "string"))
                        (treesit-node-children value)))))

(defun tired--cargo-feature-label (node key)
  "Return the label of the feature NODE under the plain key KEY."
  (let* ((members (tired--cargo-member-texts
                   (tired--toml-pair-value node)))
         (name (tired--cargo-padded-key
                (or (tired--toml-key-label node) key))))
    (if members
        (concat name " \u2192 " (string-join members ", "))
      key)))

(defun tired--cargo-dependency-label (node key)
  "Return the label of the dependency NODE under the plain key KEY."
  (let* ((value (tired--toml-pair-value node))
         (name (tired--cargo-padded-key
                (or (tired--toml-key-label node) key)))
         (version (tired--cargo-version value))
         (badges (tired--cargo-badges value)))
    (string-trim (concat name " "
                         (and version (tired--cargo-padded-version version))
                         (when badges (concat " " (string-join badges " ")))))))

(defun tired--cargo-section-label (node _kind)
  "Return the label of the Cargo manifest NODE."
  (if (equal (treesit-node-type node) "pair")
      (let ((key (tired--toml-key node))
            (parent (tired--toml-key (treesit-node-parent node))))
        (if (equal parent "features")
            (tired--cargo-feature-label node key)
          (tired--cargo-dependency-label node key)))
    (tired--cargo-table-label node)))

(defun tired-file-sections-cargo (_path)
  "Return the tables of the current Cargo manifest buffer as sections."
  (let ((tired--cargo-columns nil))
    (tired--treesit-sections tired--cargo-section-spec)))

(defun tired--painted-token (text face)
  "Return TEXT painted with FACE, or an empty string for nil TEXT."
  (declare (pure t) (side-effect-free t))
  (if (or (null text) (string-empty-p text))
      ""
    (propertize text 'face face)))

(defun tired--sqlite-column-label (row)
  "Return the label for the `PRAGMA table_info' ROW of one column."
  (declare (pure t) (side-effect-free t))
  (let ((tokens nil)
        (name (nth 1 row))
        (type (nth 2 row))
        (notnull (nth 3 row))
        (primary (nth 5 row)))
    (push (tired--painted-token name 'font-lock-variable-name-face) tokens)
    (when (and type (not (string-empty-p type)))
      (push (tired--painted-token type 'font-lock-type-face) tokens))
    (when (and notnull (not (zerop notnull)))
      (push (tired--painted-token "NOT NULL" 'font-lock-keyword-face)
            tokens))
    (when (and primary (not (zerop primary)))
      (push (tired--painted-token "PRIMARY KEY"
                                  'font-lock-keyword-face)
            tokens))
    (string-join (nreverse tokens) " ")))

(defun tired--sqlite-quote (name)
  "Return NAME quoted as a SQLite identifier."
  (declare (pure t) (side-effect-free t))
  (concat "\"" (string-replace "\"" "\"\"" name) "\""))

(defun tired--sqlite-table-count (db table)
  "Return the number of rows that DB holds in TABLE."
  (declare (side-effect-free t))
  (condition-case nil
      (car (car (sqlite-select
                 db (format "SELECT count(*) FROM %s"
                            (tired--sqlite-quote table)))))
    (error nil)))

(defun tired--sqlite-table-sizes (db)
  "Return a table mapping each table in DB to its byte size, or nil."
  (declare (side-effect-free t))
  (condition-case nil
      (let ((sizes (make-hash-table :test #'equal)))
        (dolist (row (sqlite-select
                      db
                      (concat "SELECT coalesce(m.tbl_name, d.name), "
                              "sum(d.pgsize) FROM dbstat d "
                              "LEFT JOIN sqlite_master m "
                              "ON m.type = 'index' AND m.name = d.name "
                              "GROUP BY 1")))
          (puthash (car row) (nth 1 row) sizes))
        sizes)
    (error nil)))

(defun tired--sqlite-open-table (section table &optional _other-window)
  "Open the database that SECTION belongs to at TABLE."
  (require 'sqlite-mode)
  (sqlite-mode-open-file (tired-section-path section))
  (goto-char (point-min))
  (when (re-search-forward (concat "^" (regexp-quote table) "\\_>") nil t)
    (beginning-of-line)))

(defun tired-file-sections-sqlite (path)
  "Return the tables and columns of the SQLite database at PATH."
  (when (and (fboundp 'sqlite-available-p) (sqlite-available-p))
    (condition-case nil
        (let* ((db (sqlite-open path t))
               (sizes (tired--sqlite-table-sizes db))
               (line 0)
               sections)
          (unwind-protect
              (dolist (row (sqlite-select
                            db
                            (concat "SELECT name FROM sqlite_master "
                                    "WHERE type IN ('table', 'view') "
                                    "AND name NOT LIKE 'sqlite_%' "
                                    "ORDER BY name")))
                (let ((table (car row)))
                  (push (list :label table
                              :line (setq line (1+ line))
                              :level 0
                              :kind 'table
                              :count (tired--sqlite-table-count db table)
                              :size (and sizes (gethash table sizes))
                              :action (cons #'tired--sqlite-open-table
                                            (list table)))
                        sections)
                  (dolist (column (sqlite-select
                                   db (format "PRAGMA table_info(%s)"
                                              (tired--sqlite-quote table))))
                    (push (list :label (tired--sqlite-column-label column)
                                :line (setq line (1+ line))
                                :level 1
                                :kind 'column
                                :action (cons #'tired--sqlite-open-table
                                              (list table)))
                          sections))))
            (sqlite-close db))
          (nreverse sections))
      (error nil))))

(defun tired--parquet-field-label (field)
  "Return the label for the schema FIELD plist of one Parquet field."
  (declare (pure t) (side-effect-free t))
  (let ((tokens nil)
        (type (plist-get field :physical))
        (length (plist-get field :type-length))
        (logical (or (plist-get field :logical)
                     (plist-get field :converted)))
        (precision (plist-get field :precision))
        (scale (plist-get field :scale))
        (repetition (plist-get field :repetition))
        (field-id (plist-get field :field-id)))
    (push (tired--painted-token (plist-get field :name)
                                'font-lock-variable-name-face)
          tokens)
    (when type
      (push (tired--painted-token (format "%s" type)
                                  'font-lock-type-face)
            tokens))
    (when (and (integerp length) (equal type "FIXED_LEN_BYTE_ARRAY"))
      (push (tired--painted-token (format "[%d]" length)
                                  'font-lock-type-face)
            tokens))
    (when logical
      (push (tired--painted-token (format "%s" logical)
                                  'font-lock-type-face)
            tokens))
    ;; A group without a logical type is a struct, and the format names
    ;; no such type, so the row says it instead.
    (when (and (null logical) (> (plist-get field :children) 0))
      (push (tired--painted-token "STRUCT" 'font-lock-type-face)
            tokens))
    (when (and (integerp precision) (integerp scale))
      (push (tired--painted-token (format "(%d,%d)" precision scale)
                                  'font-lock-type-face)
            tokens))
    (when repetition
      (push (tired--painted-token (format "%s" repetition)
                                  'font-lock-keyword-face)
            tokens))
    (when field-id
      (push (tired--painted-token (format "id=%d" field-id)
                                  'font-lock-keyword-face)
            tokens))
    (string-join (nreverse tokens) " ")))

(defun tired--parquet-wrapper-p (field parent)
  "Return non-nil when FIELD is the group that a PARENT inserts."
  (declare (pure t) (side-effect-free t))
  (and parent
       (member (plist-get parent :converted) '("LIST" "MAP"))
       (member (plist-get field :name) '("list" "key_value"))
       ;; The LIST wrapper holds its element and the MAP wrapper holds a
       ;; key and a value, so only the name and the parent decide.
       (> (or (plist-get field :children) 0) 0)))

(defun tired--parquet-visible-fields (schema)
  "Return (FIELD . LEVEL) conses for the rows that SCHEMA prints."
  (declare (pure t) (side-effect-free t))
  (let ((open nil)
        (first t)
        rows)
    (dolist (field schema)
      ;; OPEN holds the ancestor chain of FIELD, innermost first, so its
      ;; length is the depth of FIELD and its head is the parent.
      (while (> (length open) (plist-get field :depth))
        (pop open))
      (let* ((ancestor (car open))
             (wrapper (tired--parquet-wrapper-p field (car ancestor)))
             (level (- (1- (plist-get field :depth))
                       (cl-count-if #'cdr open))))
        (unless (or first wrapper)
          (push (cons field level) rows))
        (setq first nil)
        (when (> (or (plist-get field :children) 0) 0)
          (push (cons field wrapper) open))))
    (nreverse rows)))

(defun tired-file-sections-parquet (path)
  "Return the schema of the Parquet file at PATH as sections."
  (declare (side-effect-free t))
  (when-let* ((metadata (tired-parquet-schema path))
              (schema (plist-get metadata :schema))
              (rows (plist-get metadata :rows)))
    (let ((line 0)
          sections)
      (push (list :label (format "%s %s, %s %s, v%s"
                                 rows (if (= rows 1) "row" "rows")
                                 (or (plist-get metadata :row-groups) 0)
                                 (if (= (or (plist-get metadata :row-groups) 0)
                                        1)
                                     "row group" "row groups")
                                 (or (plist-get metadata :version) "?"))
                  :line (setq line (1+ line))
                  :level 0
                  :kind 'title
                  :count rows)
            sections)
      (dolist (row (tired--parquet-visible-fields schema))
        (push (list :label (tired--parquet-field-label (car row))
                    :line (setq line (1+ line))
                    :level (cdr row)
                    ;; A group heads a subtree, as a SQLite table does.
                    :kind (if (> (or (plist-get (car row) :children) 0) 0)
                              'table
                            'column))
              sections))
      (nreverse sections))))

(defun tired-file-sections-pmtiles (path)
  "Return the vector layers of the PMTiles archive at PATH as sections."
  (let ((line 0))
    (mapcar (lambda (layer)
              (list :label layer
                    :line (setq line (1+ line))
                    :level 0
                    :kind 'table))
            (tired-pmtiles-vector-layers path))))

(defun tired--elf-label (section)
  "Return the label of the ELF SECTION plist."
  (declare (pure t) (side-effect-free t))
  (let ((name (plist-get section :name))
        (type (plist-get section :type))
        (flags (plist-get section :flags))
        (index (plist-get section :index))
        tokens)
    (push (tired--painted-token
           (if (string-empty-p name) (format "[%d]" index) name)
           'font-lock-variable-name-face)
          tokens)
    (push (tired--painted-token type 'font-lock-type-face) tokens)
    (when (and flags (not (string-empty-p flags)))
      (push (tired--painted-token flags 'font-lock-keyword-face)
            tokens))
    (string-join (nreverse tokens) " ")))

(defun tired-file-sections-elf (path)
  "Return the sections of the ELF file at PATH as sections."
  (declare (side-effect-free t))
  (let ((line 0)
        sections)
    (dolist (section (tired-elf-sections path))
      (unless (zerop (plist-get section :index))
        (push (list :label (tired--elf-label section)
                    :line (setq line (1+ line))
                    :level 0
                    :kind 'section
                    :size (plist-get section :size))
              sections)))
    (nreverse sections)))

(defun tired--wasm-label (section)
  "Return the label of the WebAssembly SECTION plist."
  (declare (pure t) (side-effect-free t))
  (let ((name (plist-get section :name))
        (id (plist-get section :id))
        (count (plist-get section :count))
        tokens)
    (push (tired--painted-token
           (if (= id 0)
               (format "custom:%s"
                       (if (string-empty-p name)
                           (format "[%d]" (plist-get section :index))
                         name))
             name)
           'font-lock-variable-name-face)
          tokens)
    (when (integerp count)
      (push (tired--painted-token (number-to-string count)
                                  'font-lock-constant-face)
            tokens))
    (string-join (nreverse tokens) " ")))

(defun tired-file-sections-wasm (path)
  "Return the sections of the WebAssembly file at PATH as sections."
  (declare (side-effect-free t))
  (let ((line 0)
        sections)
    (dolist (section (tired-wasm-sections path))
      (push (list :label (tired--wasm-label section)
                  :line (setq line (1+ line))
                  :level 0
                  :kind 'section
                  :size (plist-get section :size))
            sections))
    (nreverse sections)))

(defconst tired--tar-block 512
  "Size of one tar header block and of one tar data block.")

(defun tired--tar-field (header start end)
  "Return the HEADER text between START and END."
  (declare (pure t) (side-effect-free t))
  (let* ((text (substring header start end))
         (nul (cl-position 0 text)))
    (substring text 0 (or nul (length text)))))

(defun tired--tar-number (text)
  "Return the number that the tar header field TEXT holds."
  (declare (pure t) (side-effect-free t))
  (let ((first (and (> (length text) 0) (aref text 0))))
    (cond
     ((and first (>= first 128))
      (let ((value (logand first 127))
            (index 1))
        (while (< index (length text))
          (setq value (+ (* value 256) (aref text index)))
          (setq index (1+ index)))
        value))
     (t
      ;; `string-trim' reads through `string-match', so the caller
      ;; keeps its own match data.
      (let ((text (save-match-data (string-trim text "[\0 ]" "[\0 ]"))))
        (if (string-empty-p text)
            0
          (string-to-number text 8)))))))

(defun tired--tar-pax-records (text)
  "Return the extended header records of TEXT as an alist."
  (declare (pure t) (side-effect-free t))
  (let ((index 0)
        (end (length text))
        records)
    (while (< index end)
      (let* ((space (cl-position ?\s text :start index))
             (length (and space
                          (string-to-number (substring text index space))))
             (stop (and (integerp length) (> length 0)
                        (+ index length))))
        (if (or (null stop) (> stop end) (<= stop (1+ space)))
            (setq index end)
          (let* ((record (substring text (1+ space) (1- stop)))
                 (equal (cl-position ?= record)))
            (when equal
              (push (cons (substring record 0 equal)
                          (substring record (1+ equal)))
                    records)))
          (setq index stop))))
    (nreverse records)))

(defun tired--tar-header-name (header)
  "Return the member name that the tar HEADER holds."
  (declare (pure t) (side-effect-free t))
  (let ((name (tired--tar-field header 0 100))
        (prefix (tired--tar-field header 345 500)))
    (if (string-empty-p prefix) name (concat prefix "/" name))))

(defun tired--tar-plain-text (text)
  "Return TEXT without the NUL bytes that pad a tar record."
  (declare (pure t) (side-effect-free t))
  (replace-regexp-in-string "\0+" "" text))

(defun tired--tar-member-name (name)
  "Return the archive member NAME as a plain relative path, or nil."
  (declare (pure t) (side-effect-free t))
  (let ((name (replace-regexp-in-string
               "\\`\\./" "" (tired--tar-plain-text name))))
    (setq name (replace-regexp-in-string "/+\\'" "" name))
    (when (and (not (string-empty-p name))
               (not (equal name "."))
               (not (string-prefix-p "/" name))
               (not (string-match-p
                     "\\(?:\\`\\|/\\)\\.\\.\\(?:/\\|\\'\\)" name)))
      (if (multibyte-string-p name)
          name
        (decode-coding-string name 'utf-8)))))

(defun tired--tar-level (name)
  "Return the depth of the archive member NAME."
  (declare (pure t) (side-effect-free t))
  (let ((depth 0)
        (index 0))
    (while (setq index (cl-position ?/ name :start index))
      (setq depth (1+ depth))
      (setq index (1+ index)))
    depth))

(defun tired--tar-end-block-p (position)
  "Return non-nil when the block at POSITION holds no member."
  (declare (side-effect-free t))
  (not (string-match-p "[^\0]"
                       (buffer-substring-no-properties
                        position (+ position tired--tar-block)))))

(defun tired--tar-entries ()
  "Return the members of the tar archive in the current buffer."
  (declare (side-effect-free t))
  (let ((position (point-min))
        (end (point-max))
        long-name
        long-link
        pax
        entries)
    (while (and (<= (+ position tired--tar-block) end)
                (not (tired--tar-end-block-p position)))
      (let* ((header (buffer-substring-no-properties
                      position (+ position tired--tar-block)))
             (type (aref header 156))
             (size (tired--tar-number (substring header 124 136)))
             (offset (+ position tired--tar-block))
             (data-end (min end (+ offset size))))
        (pcase type
          (?L (setq long-name (buffer-substring-no-properties offset data-end)))
          (?K (setq long-link (buffer-substring-no-properties offset data-end)))
          ((or ?x ?g)
           (setq pax (append (tired--tar-pax-records
                              (buffer-substring-no-properties offset data-end))
                             pax)))
          (_
           (let* ((raw (or long-name
                           (alist-get "path" pax nil nil #'equal)
                           (tired--tar-header-name header)))
                  (name (tired--tar-member-name raw))
                  (link (tired--tar-field header 157 257))
                  (link (or long-link
                            (alist-get "linkpath" pax nil nil #'equal)
                            link))
                  (link (tired--tar-plain-text link)))
             (when-let* ((text (alist-get "size" pax nil nil #'equal))
                         (number (string-to-number text))
                         ((and (integerp number) (>= number 0))))
               (setq size number))
             (when name
               (push (list :name name
                           :size size
                           :type type
                           :offset offset
                           :link link)
                     entries))
             (setq long-name nil)
             (setq long-link nil)
             (setq pax nil))))
        (let ((next (+ offset
                       (* tired--tar-block
                          (/ (+ size (1- tired--tar-block))
                             tired--tar-block)))))
          (setq position (if (> next position)
                             next
                           (+ position tired--tar-block))))))
    (nreverse entries)))

(defun tired--tar-member-label (entry)
  "Return the row label for the archive member ENTRY."
  (declare (pure t) (side-effect-free t))
  (let ((name (plist-get entry :name))
        (type (plist-get entry :type))
        (link (plist-get entry :link)))
    (concat (file-name-nondirectory name)
            (if (eq type ?5) "/" "")
            (if (and link (not (string-empty-p link)) (memq type '(?1 ?2)))
                (concat " -> " link)
              ""))))

(defun tired--tar-sections ()
  "Return the section plists of the tar archive in the current buffer."
  (declare (side-effect-free t))
  (let ((line 0))
    (mapcar (lambda (entry)
              (let ((name (plist-get entry :name))
                    (type (plist-get entry :type)))
                (list :label (tired--tar-member-label entry)
                      :line (setq line (1+ line))
                      :level (tired--tar-level name)
                      :kind (if (eq type ?5) 'directory 'file)
                      :action (cons #'tired--tar-open-member (list name)))))
            (tired--tar-entries))))

(defun tired--tar-archive-buffer (path)
  "Return a new buffer that holds the raw bytes of the archive at PATH."
  (with-current-buffer (generate-new-buffer " *tired-tar*" t)
    (let ((coding-system-for-read 'no-conversion))
      (insert-file-contents path))
    (set-buffer-multibyte nil)
    (current-buffer)))

(defun tired--tar-extract (path member)
  "Write PATH's archive member MEMBER to a new temporary file."
  (let ((buffer (tired--tar-archive-buffer path)))
    (unwind-protect
        (with-current-buffer buffer
          (let ((entry (seq-find (lambda (item)
                                   (equal (plist-get item :name) member))
                                 (tired--tar-entries))))
            (cond
             ((null entry)
              (user-error "No member %s in %s" member path))
             ((eq (plist-get entry :type) ?5)
              (user-error "Member %s is a directory" member))
             ((memq (plist-get entry :type) '(?1 ?2))
              (user-error "Member %s is a link" member))
             (t
              (let* ((offset (plist-get entry :offset))
                     (file (expand-file-name
                            (file-name-nondirectory member)
                            (make-temp-file "tired-tar-" t))))
                (let ((coding-system-for-write 'no-conversion))
                  (write-region offset (+ offset (plist-get entry :size))
                                file nil 'silent))
                file)))))
      (kill-buffer buffer))))

(defun tired--tar-open-member (section member &optional other-window)
  "Visit SECTION's extracted MEMBER, in another window with OTHER-WINDOW."
  (let ((file (tired--tar-extract (tired-section-path section) member)))
    (if other-window
        (find-file-other-window file)
      (find-file file))))

(defun tired-file-sections-tar (_path)
  "Return the members of the current tar buffer as section plists."
  (set-buffer-multibyte nil)
  (tired--tar-sections))

(defconst tired--kicad-token-regexp
  "\"\\(?:\\\\\"\\|[^\"]\\)*\"\\||[^|]*|\\|[()]\\|[^()\"|[:space:]]+"
  "Regexp that matches one token of a KiCad s-expression file.")

(defun tired--kicad-next-token ()
  "Move past the next token of the current KiCad buffer and return it."
  (when (re-search-forward tired--kicad-token-regexp nil t)
    (match-string-no-properties 0)))

(defun tired--kicad-unquote (token)
  "Return the text of the quoted KiCad TOKEN."
  (declare (pure t) (side-effect-free t))
  (if (not (string-prefix-p "\"" token))
      token
    (condition-case nil (read token) (error (substring token 1 -1)))))

(defun tired--kicad-skip-list ()
  "Move past the rest of the KiCad list at point."
  (let ((depth 0)
        (done nil))
    (while (and (not done) (tired--kicad-next-token))
      (let ((token (match-string-no-properties 0)))
        (cond ((string= token "(") (setq depth (1+ depth)))
              ((string= token ")")
               (if (zerop depth)
                   (setq done t)
                 (setq depth (1- depth)))))))))

(defun tired--kicad-plist-set (plist head first value)
  "Return PLIST of one KiCad symbol with the field HEAD FIRST VALUE added."
  (declare (pure t) (side-effect-free t))
  (let* ((name (and (string= head "property") (tired--kicad-unquote first)))
         (key (cond ((string= head "lib_id") :lib-id)
                    ((string= head "lib_name") :lib-name)
                    ((equal name "Reference") :reference)
                    ((equal name "Value") :value)
                    ((equal name "Footprint") :footprint))))
    (if key (plist-put plist key (tired--kicad-unquote value)) plist)))

(defun tired--kicad-symbol-plist ()
  "Read one placed KiCad symbol and return the fields of its row."
  (let ((line (line-number-at-pos))
        (depth 0)
        (head nil)
        (args 0)
        (first nil)
        (plist nil)
        (done nil))
    (while (not done)
      (let ((token (tired--kicad-next-token)))
        (cond
         ((or (null token) (and (string= token ")") (zerop depth)))
          (setq done t))
         ((string= token "(")
          (setq depth (1+ depth)
                head nil
                args 0))
         ((string= token ")")
          (setq depth (1- depth)))
         ((/= depth 1))
         ((null head)
          (setq head token))
         ((zerop args)
          (setq first token
                args 1))
         (t
          (setq args (1+ args))
          (when (= args 2)
            (setq plist (tired--kicad-plist-set plist head first token)))))))
    (when (plist-get plist :reference)
      (plist-put plist :line line))))

(defun tired--kicad-symbol-plists ()
  "Return one plist per placed symbol of the current KiCad buffer."
  (let ((plists nil)
        (done nil)
        (found nil))
    (goto-char (point-min))
    ;; A byte order mark sits before the root list, so scan to the first
    ;; parenthesis instead of reading one token alone.
    (while (and (not found) (tired--kicad-next-token))
      (setq found (string= (match-string-no-properties 0) "(")))
    (when (and found (equal (tired--kicad-next-token) "kicad_sch"))
      (while (not done)
        (let ((token (tired--kicad-next-token)))
          (cond
           ((or (null token) (string= token ")")) (setq done t))
           ((string= token "(")
            (let ((head (tired--kicad-next-token)))
              (if (equal head "symbol")
                  (let ((plist (tired--kicad-symbol-plist)))
                    (when plist (push plist plists)))
                (tired--kicad-skip-list))))))))
    (nreverse plists)))

(defun tired--kicad-component-p (plist)
  "Return non-nil when the KiCad symbol PLIST holds a real part."
  (declare (pure t) (side-effect-free t))
  (let ((reference (plist-get plist :reference)))
    (and reference
         (not (string-empty-p reference))
         (not (string-prefix-p "#" reference))
         (not (string-prefix-p "power:" (or (plist-get plist :lib-id) "")))
         (not (string-prefix-p "power:" (or (plist-get plist :lib-name) ""))))))

(defun tired--kicad-width (plists key)
  "Return the widest text that PLISTS holds under KEY, or zero."
  (declare (pure t) (side-effect-free t))
  (apply #'max 0 (mapcar (lambda (plist)
                           (length (or (plist-get plist key) "")))
                         plists)))

(defun tired-file-sections-kicad-sch (_path)
  "Return the placed symbols of the current KiCad schematic as sections."
  (let ((symbols (seq-filter #'tired--kicad-component-p
                             (tired--kicad-symbol-plists))))
    (when symbols
      (let ((format-string (format "%%-%ds %%-%ds %%s"
                                   (tired--kicad-width symbols :reference)
                                   (tired--kicad-width symbols :value))))
        (mapcar (lambda (plist)
                  (list :label
                        (string-trim-right
                         (format format-string
                                 (plist-get plist :reference)
                                 (or (plist-get plist :value) "")
                                 (or (plist-get plist :footprint) "")))
                        :line (plist-get plist :line)
                        :level 0
                        :kind 'symbol))
                symbols)))))

(provide 'tired-sections)

;;; tired-sections.el ends here
