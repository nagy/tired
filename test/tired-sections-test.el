;;; tired-sections-test.el --- ERT tests for the Tired sections  -*- lexical-binding: t -*-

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

;; Tests for the section framework and the section handlers.

;;; Code:

(require 'ert)

(require 'cl-lib)

(require 'seq)

(require 'tired-test-helper)

(declare-function treesit-ready-p "treesit" (language &optional quiet))

(ert-deftest tired-hidden-regexps-hide-the-sections-of-a-file ()
  "A hidden file takes its sections out of the listing too."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (let ((tired-hidden-regexps '("notes\\.org\\'")))
      (tired-refresh)
      (should-not (member "notes.org" (tired-test--names)))
      (should (null (tired-test--sections))))))

(ert-deftest tired-collapse-row-expands-file-sections ()
  "A collapsed single file still expands its own sections."
  (tired-test--with-fixture
    (make-directory (expand-file-name "chain/a/b" root) t)
    (tired-test--write "chain/a/b/notes.org" "* Intro\n** Detail\n")
    (tired root)
    (should (member "chain/a/b/notes.org" (tired-test--names)))
    (tired-test--goto "chain/a/b/notes.org")
    (tired-toggle-subdir)
    (should (tired--expanded-p
             (expand-file-name "chain/a/b/notes.org" root)))
    (should (equal (tired-test--sections)
                   '(("Intro" . 1) ("Detail" . 2))))
    (tired-test--goto "chain/a/b/notes.org")
    (tired-collapse-file)
    (should-not (tired-test--sections))))

(ert-deftest tired-file-handler-picks-the-first-matching-rule ()
  "The registry matches the absolute name and the first rule wins."
  (tired-test--with-fixture
    (let ((tired-file-handlers
           (list (cons (concat (regexp-quote root) "alpha") #'ignore)
                 (cons "\\.txt\\'" #'identity))))
      (should (eq (tired-file-handler (expand-file-name "alpha.txt" root))
                  #'ignore))
      (should (eq (tired-file-handler (expand-file-name "beta.txt" root))
                  #'identity))
      (should-not (tired-file-handler (expand-file-name "sub" root))))))

(ert-deftest tired-expand-org-file-shows-nested-headings ()
  "TAB on an org file row shows its headings with levels as depth."
  (tired-test--with-fixture
    (tired-test--write "notes.org"
                        "#+title: Notes\n\n* Intro\nBody.\n\n** Detail\nMore.\n\n* Plans\n- item\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("Intro" . 1) ("Detail" . 2) ("Plans" . 1))))
    (should (tired--expanded-p (expand-file-name "notes.org" root)))
    (should (string-match-p "1 expanded" (tired--mode-line)))))

(ert-deftest tired-sections-of-an-elisp-file ()
  "An Emacs Lisp file lists its top-level forms in document order."
  (tired-test--with-fixture
    (tired-test--write "code.el"
                        ";;; code\n(declare-function code-elsewhere \"other\")\n(defvar code-x 1)\n\n(defun code-foo (a) a)\n(provide 'code)\n")
    (tired root)
    (tired-test--goto "code.el")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("defvar code-x" . 1)
                     ("defun code-foo" . 1)
                     ("provide code" . 1))))))

(ert-deftest tired-elisp-declare-function-earns-no-row ()
  "A byte-compiler declaration stays out, and its neighbours keep their lines."
  (tired-test--with-fixture
    (tired-test--write "code.el"
                        (concat "(defvar code-x 1)\n\n"
                                "(declare-function code-other \"other\")\n"
                                "(declare-function code-third \"other\")\n\n"
                                "(defun code-foo (a) a)\n"))
    (let* ((path (expand-file-name "code.el" root))
           (sections (tired-file-sections path)))
      (should (equal (mapcar (lambda (section)
                               (substring-no-properties
                                (tired-section-label section)))
                             sections)
                     '("defvar code-x" "defun code-foo")))
      ;; The skipped forms keep their lines, so a later form does not
      ;; move up.
      (should (equal (mapcar #'tired-section-line sections) '(1 6))))))

(ert-deftest tired-elisp-section-labels-take-mode-faces ()
  "An Emacs Lisp section label carries the faces of its source text."
  (tired-test--with-fixture
    (tired-test--write "code.el"
                        "(defvar code-x 1)\n(defun code-foo (a) a)\n")
    (let* ((path (expand-file-name "code.el" root))
           (sections (tired-file-sections path))
           (variable (car sections))
           (function (cadr sections)))
      (should (equal (tired-section-label variable) "defvar code-x"))
      (should (eq (get-text-property 0 'face (tired-section-label variable))
                  'font-lock-keyword-face))
      (should (eq (get-text-property 7 'face (tired-section-label variable))
                  'font-lock-variable-name-face))
      (should (eq (get-text-property 6 'face (tired-section-label function))
                  'font-lock-function-name-face))
      (let ((cell (tired--section-cell variable)))
        (should (eq (get-text-property 0 'font-lock-face cell)
                    'font-lock-keyword-face))
        (should (eq (get-text-property 0 'face cell)
                    'font-lock-keyword-face))))))

(ert-deftest tired-org-section-labels-take-mode-faces ()
  "An org heading label carries the faces of its source text."
  (tired-test--with-fixture
    (tired-test--write "notes.org"
                        "* Intro\n* Body **with markup** here\n** TODO Detail :tag:\n")
    (let* ((path (expand-file-name "notes.org" root))
           (sections (tired-file-sections path))
           (first (car sections))
           (second (cadr sections))
           (third (caddr sections)))
      (should (equal (tired-section-label first) "Intro"))
      (should (eq (get-text-property 0 'face (tired-section-label first))
                  'org-level-1))
      (should (equal (tired-section-label second)
                     "Body **with markup** here"))
      (should (text-property-not-all 0 6 'face nil
                                     (tired-section-label second)))
      ;; The TODO keyword stays out of the label, and the level 2 face
      ;; follows the title.
      (should (equal (tired-section-label third) "Detail"))
      (should (eq (get-text-property 0 'face (tired-section-label third))
                  'org-level-2)))))

(ert-deftest tired-section-cell-keeps-only-the-source-faces ()
  "A section cell drops properties that belong to the source text."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* A [[file:x][link]] here\n")
    (let* ((path (expand-file-name "notes.org" root))
           (section (car (tired-file-sections path)))
           (label (tired-section-label section))
           (cell (tired--section-cell section)))
      ;; Org gives a link a key map, a mouse face and an invisible
      ;; property.  The listing row must show every character.
      (should (text-property-not-all 0 (length label) 'keymap nil label))
      (should-not (text-property-not-all 0 (length cell) 'keymap nil cell))
      (should-not (text-property-not-all 0 (length cell) 'mouse-face nil cell))
      (should-not (text-property-not-all 0 (length cell) 'invisible nil cell))
      (should (eq (get-text-property 0 'face cell) 'org-level-1))
      (should (eq (get-text-property 0 'font-lock-face cell) 'org-level-1)))))

(ert-deftest tired-rust-section-labels-take-mode-faces ()
  "A Rust item label reads like its source line and keeps its faces."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'rust t)))
  (tired-test--with-fixture
    (tired-test--write "lib.rs" "pub struct Config { n: u8 }\n\nfn main() {}\n")
    (let* ((path (expand-file-name "lib.rs" root))
           (sections (tired-file-sections path))
           (structure (car sections))
           (function (cadr sections))
           (cell (tired--section-cell structure)))
      ;; The visibility modifier stays out of the row.
      (should (equal (tired-section-label structure) "struct Config"))
      (should (eq (get-text-property 0 'face (tired-section-label structure))
                  'font-lock-keyword-face))
      (should (eq (get-text-property 7 'face (tired-section-label structure))
                  'font-lock-type-face))
      (should (equal (tired-section-label function) "fn main"))
      (should (eq (get-text-property 5 'face (tired-section-label function))
                  'font-lock-function-name-face))
      ;; The keyword proves the source face, and the name keeps its own.
      (should (eq (get-text-property 0 'face cell) 'font-lock-keyword-face))
      (should (eq (get-text-property 0 'font-lock-face cell)
                  'font-lock-keyword-face))
      (should (eq (get-text-property 7 'face cell) 'font-lock-type-face))
      (should (eq (get-text-property 7 'font-lock-face cell)
                  'font-lock-type-face)))))

(ert-deftest tired-rust-function-rows-read-fn-and-async-fn ()
  "A Rust function row takes its prefix from the source text."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'rust t)))
  (tired-test--with-fixture
    (tired-test--write "lib.rs"
                        (concat "fn plain() {}\n\n"
                                "async fn fetch() {}\n\n"
                                "unsafe fn raw() {}\n\n"
                                "pub(crate)\nstruct Foo;\n"))
    (let* ((path (expand-file-name "lib.rs" root))
           (labels (mapcar (lambda (section)
                             (substring-no-properties
                              (tired-section-label section)))
                           (tired-file-sections path))))
      (should (equal labels
                     '("fn plain" "async fn fetch" "unsafe fn raw"
                       "struct Foo"))))))

(ert-deftest tired-rust-prefix-takes-the-keyword-face-when-none-arrives ()
  "A Rust prefix with no source face takes `font-lock-keyword-face'."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'rust t)))
  (tired-test--with-fixture
    (tired-test--write "lib.rs" "fn main() {}\n")
    ;; A mode that fontifies nothing leaves every word plain, so the
    ;; handler paints the keyword itself.
    (cl-letf (((symbol-function 'font-lock-ensure) #'ignore))
      (let* ((path (expand-file-name "lib.rs" root))
             (label (tired-section-label (car (tired-file-sections path)))))
        (should (equal (substring-no-properties label) "fn main"))
        (should (eq (get-text-property 0 'face label)
                    'font-lock-keyword-face))
        (should (eq (get-text-property 1 'face label)
                    'font-lock-keyword-face))))))

(ert-deftest tired-markdown-section-labels-take-mode-faces ()
  "A Markdown heading label keeps the face of its level."
  (skip-unless (and (require 'treesit nil t)
                    (treesit-ready-p 'markdown t)
                    (treesit-ready-p 'markdown-inline t)))
  (tired-test--with-fixture
    (tired-test--write "notes.md" "# Intro\n\n## Detail\n")
    (let* ((path (expand-file-name "notes.md" root))
           (sections (tired-file-sections path))
           (first (get-text-property 0 'face
                                     (tired-section-label (car sections))))
           (second (get-text-property 0 'face
                                      (tired-section-label (cadr sections)))))
      (should (equal (tired-section-label (car sections)) "Intro"))
      (should first)
      (should second)
      (should-not (equal first second)))))

(ert-deftest tired-sections-of-a-python-file ()
  "A Python file lists defs, classes and module constants in depth."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'python t)))
  (tired-test--with-fixture
    (tired-test--write "demo.py"
                        (concat "import os\n\n"
                                "LIMIT: int = 10\n\n"
                                "@app.route(\"/\")\n"
                                "def top(a):\n"
                                "    def inner():\n"
                                "        return a\n"
                                "    x = 1\n"
                                "    return inner()\n\n"
                                "async def fetch(url):\n"
                                "    pass\n\n"
                                "class Config(Base):\n"
                                "    limit = 10\n\n"
                                "    @property\n"
                                "    def prop(self):\n"
                                "        return 1\n\n"
                                "    class Inner:\n"
                                "        def deep(self):\n"
                                "            pass\n"))
    (tired root)
    (tired-test--goto "demo.py")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("LIMIT: int" . 1)
                     ("@app.route(\"/\") def top" . 1)
                     ("def inner" . 2)
                     ("async def fetch" . 1)
                     ("class Config" . 1)
                     ("@property def prop" . 2)
                     ("class Inner" . 2)
                     ("def deep" . 3))))))

(ert-deftest tired-python-section-depth-caps-the-walk ()
  "A depth cap drops every nested definition below it."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'python t)))
  (tired-test--with-fixture
    (tired-test--write "demo.py"
                        (concat "def top():\n"
                                "    def inner():\n"
                                "        pass\n\n"
                                "class Config:\n"
                                "    def prop(self):\n"
                                "        pass\n\n"
                                "    class Inner:\n"
                                "        def deep(self):\n"
                                "            pass\n"))
    (let* ((path (expand-file-name "demo.py" root))
           (tired-python-section-depth 0)
           (labels (mapcar (lambda (section)
                             (substring-no-properties
                              (tired-section-label section)))
                           (tired-file-sections path t))))
      (should (equal labels '("def top" "class Config"))))))

(ert-deftest tired-python-decorated-row-starts-at-its-decorator ()
  "A decorated row reads its decorator and visits the decorator line."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'python t)))
  (tired-test--with-fixture
    (tired-test--write "demo.py"
                        "@app.route(\"/\")\ndef index():\n    pass\n")
    (let* ((path (expand-file-name "demo.py" root))
           (section (car (tired-file-sections path))))
      (should (equal (substring-no-properties (tired-section-label section))
                     "@app.route(\"/\") def index"))
      (should (equal (tired-section-line section) 1)))))

(ert-deftest tired-python-section-labels-take-mode-faces ()
  "A Python def row and class row keep the faces of their names."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'python t)))
  (tired-test--with-fixture
    (tired-test--write "demo.py"
                        "class Config:\n    pass\n\ndef top():\n    pass\n")
    (let* ((path (expand-file-name "demo.py" root))
           (sections (tired-file-sections path))
           (class (tired-section-label (car sections)))
           (function (tired-section-label (cadr sections))))
      (should (equal class "class Config"))
      (should (eq (get-text-property 0 'face class) 'font-lock-keyword-face))
      (should (eq (get-text-property 6 'face class) 'font-lock-type-face))
      (should (equal function "def top"))
      (should (eq (get-text-property 0 'face function)
                  'font-lock-keyword-face))
      (should (eq (get-text-property 4 'face function)
                  'font-lock-function-name-face)))))

(ert-deftest tired-python-handler-claims-stub-files ()
  "A .pyi file reaches the Python handler too."
  (tired-test--with-fixture
    (should (eq (tired-file-handler (expand-file-name "demo.pyi" root))
                #'tired-file-sections-python))))

(ert-deftest tired-cargo-section-labels-take-mode-faces ()
  "A Cargo row keeps the face of its key and of its version."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'toml t)))
  (tired-test--with-fixture
    (tired-test--write "Cargo.toml"
                        "[dependencies]\nanyhow = \"1.0\"\n")
    (let* ((path (expand-file-name "Cargo.toml" root))
           (sections (tired-file-sections path))
           (table (tired-section-label (car sections)))
           (dependency (tired-section-label (cadr sections)))
           (version (string-match "1\\.0" dependency)))
      (should (equal dependency "anyhow 1.0"))
      (should (eq (get-text-property 0 'face table) 'font-lock-type-face))
      (should (eq (get-text-property 0 'face dependency)
                  'font-lock-property-use-face))
      (should (eq (get-text-property version 'face dependency)
                  'font-lock-string-face))
      ;; The padding and the badges carry no source face, so they take
      ;; the section face.
      (should (eq (get-text-property 6 'face
                                     (tired--section-cell (cadr sections)))
                  'tired-section-face)))))

(ert-deftest tired-call-handler-does-not-ask-to-kill-its-buffer ()
  "Parsing a file must not prompt about the discarded temp buffer."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n** Detail\n")
    (let ((path (expand-file-name "notes.org" root))
          asked)
      (cl-letf* ((noninteractive nil)
                 ((symbol-function 'yes-or-no-p)
                  (lambda (&rest _) (setq asked t) t))
                 ((symbol-function 'y-or-n-p)
                  (lambda (&rest _) (setq asked t) t)))
        (tired-file-sections path))
      (should-not asked)
      (should (equal (mapcar #'tired-section-label
                             (tired-file-sections path))
                     '("Intro" "Detail"))))))

(ert-deftest tired-sections-of-a-rust-file ()
  "A Rust file lists items and nests the methods of an impl block."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'rust t)))
  (tired-test--with-fixture
    (tired-test--write "lib.rs"
                        "struct Config { n: u8 }\n\nimpl Config {\n    fn new() -> Self { Config { n: 0 } }\n}\n\nfn main() {}\n")
    (tired root)
    (tired-test--goto "lib.rs")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("struct Config" . 1)
                     ("impl Config" . 1)
                     ("fn new" . 2)
                     ("fn main" . 1))))))

(ert-deftest tired-sections-of-a-go-file ()
  "A Go file lists declarations and indents a method under its type."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'go t)))
  (tired-test--with-fixture
    (tired-test--write "main.go"
                        (concat "package main\n\n"
                                "const Limit = 10\n\n"
                                "var name = \"demo\"\n\n"
                                "type Config struct {\n\tName string\n}\n\n"
                                "func (c *Config) Label() string { return c.Name }\n\n"
                                "func main() {\n\tvar local = 1\n\t_ = local\n}\n"))
    (tired root)
    (tired-test--goto "main.go")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("const Limit" . 1)
                     ("var name" . 1)
                     ("type Config" . 1)
                     ("func (c *Config) Label" . 2)
                     ("func main" . 1))))))

(ert-deftest tired-go-method-declared-before-its-type-stays-flat ()
  "A method that precedes its type takes no indent from it."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'go t)))
  (tired-test--with-fixture
    (tired-test--write "main.go"
                        (concat "package main\n\n"
                                "func (c *Config) Label() string { return c.Name }\n\n"
                                "type Config struct {}\n"))
    (tired root)
    (tired-test--goto "main.go")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("func (c *Config) Label" . 1)
                     ("type Config" . 1))))))

(ert-deftest tired-fold-of-a-go-function-hides-no-method ()
  "A function above a method folds alone, because the method names the type."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'go t)))
  (tired-test--with-fixture
    (tired-test--write "main.go"
                        (concat "package main\n\n"
                                "type FOO struct {\n\tName string\n}\n\n"
                                "func MustParse(s string) FOO { return FOO{} }\n\n"
                                "func (f FOO) Base() FOO { return f }\n"))
    (tired root)
    (tired-test--goto "main.go")
    (tired-toggle-subdir)
    (tired-test--goto-section "func MustParse")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("type FOO" . 1)
                     ("func MustParse" . 1)
                     ("func (f FOO) Base" . 2))))))

(ert-deftest tired-fold-of-a-go-type-hides-a-method-below-a-function ()
  "A type folds the methods that name it, even from above another row."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'go t)))
  (tired-test--with-fixture
    (tired-test--write "main.go"
                        (concat "package main\n\n"
                                "type FOO struct {\n\tName string\n}\n\n"
                                "func MustParse(s string) FOO { return FOO{} }\n\n"
                                "func (f FOO) Base() FOO { return f }\n"))
    (tired root)
    (tired-test--goto "main.go")
    (tired-toggle-subdir)
    (tired-test--goto-section "type FOO")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("type FOO" . 1)
                     ("func MustParse" . 1))))
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("type FOO" . 1)
                     ("func MustParse" . 1)
                     ("func (f FOO) Base" . 2))))))

(ert-deftest tired-go-section-labels-take-mode-faces ()
  "A Go label takes its keyword from the source text."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'go t)))
  (tired-test--with-fixture
    (tired-test--write "main.go" "package main\n\nfunc main() {}\n")
    (let* ((path (expand-file-name "main.go" root))
           (label (tired-section-label
                   (car (tired-file-sections path)))))
      (should (equal label "func main"))
      (should (eq (get-text-property 0 'face label)
                  'font-lock-keyword-face))
      (should (eq (get-text-property 5 'face label)
                  'font-lock-function-name-face)))))

(ert-deftest tired-rust-constant-and-static-rows-name-their-kind ()
  "A Rust const row and a static row read apart."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'rust t)))
  (tired-test--with-fixture
    (tired-test--write "lib.rs"
                        "const LIMIT: u8 = 3;\n\nstatic NAME: &str = \"x\";\n")
    (let* ((path (expand-file-name "lib.rs" root))
           (sections (tired-file-sections path)))
      (should (equal (mapcar (lambda (section)
                               (substring-no-properties
                                (tired-section-label section)))
                             sections)
                     '("const LIMIT" "static NAME"))))))

(ert-deftest tired-sections-of-a-blood-file ()
  "A Blood file lists items and nests trait, impl and service items."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'blood t)))
  (tired-test--with-fixture
    (tired-test--write "main.blood"
                        (concat "namespace demo.app\n\n"
                                "@derive(Clone)\npub struct Point<T> {\n    x: T\n}\n\n"
                                "trait Show {\n    fn show(self: Self) -> str;\n}\n\n"
                                "impl<T> Show for Point<T> {\n"
                                "    fn show(self: Self) -> str { \"x\" }\n}\n\n"
                                "service Greeter {\n"
                                "    fn greet(name: str) -> str { name }\n}\n\n"
                                "pub fn main() -> u8 { 0 }\n\n"
                                "test \"adds numbers\" {\n"
                                "    assert main() == 0\n}\n"))
    (tired root)
    (tired-test--goto "main.blood")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("namespace demo.app" . 1)
                     ("pub struct Point" . 1)
                     ("trait Show" . 1)
                     ("fn show" . 2)
                     ("impl<T> Show for Point<T>" . 1)
                     ("fn show" . 2)
                     ("service Greeter" . 1)
                     ("fn greet" . 2)
                     ("pub fn main" . 1)
                     ("test \"adds numbers\"" . 1))))))

(ert-deftest tired-blood-section-labels-take-the-keyword-face ()
  "A Blood label paints its prefix as a keyword when no mode fontifies."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'blood t)))
  (tired-test--with-fixture
    (tired-test--write "main.blood" "pub fn main() -> u8 { 0 }\n")
    (let* ((path (expand-file-name "main.blood" root))
           (label (tired-section-label (car (tired-file-sections path)))))
      (should (equal (substring-no-properties label) "pub fn main"))
      (should (eq (get-text-property 0 'face label)
                  'font-lock-keyword-face)))))

(ert-deftest tired-blood-section-labels-drop-head-noise ()
  "A Blood label skips attributes, pins and comments and keeps a dotted name."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'blood t)))
  (tired-test--with-fixture
    (tired-test--write "forms.blood"
                        (concat "namespace demo.// c\napp;\n\n"
                                "@#abc pub fn pinned() {}\n\n"
                                "@derive(Clone)\n// why\npub fn f() {}\n\n"
                                "priv fn secret() {}\n\n"
                                "fn // afterkw\nh() {}\n\n"
                                "pub struct demo.// c\nPoint<T> { x: T }\n\n"
                                "impl Show // c\nfor Point<T> {}\n"))
    (let ((labels (mapcar (lambda (section)
                            (substring-no-properties
                             (tired-section-label section)))
                          (tired-file-sections
                           (expand-file-name "forms.blood" root)))))
      (should (equal labels
                     '("namespace demo.app"
                       "pub fn pinned"
                       "pub fn f"
                       "priv fn secret"
                       "fn h"
                       "pub struct demo.Point"
                       "impl Show for Point<T>"))))))

(ert-deftest tired-treesit-spec-skips-a-missing-mode ()
  "A spec whose mode library is absent still yields sections."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'rust t)))
  (tired-test--with-fixture
    (tired-test--write "lib.rs" "fn main() {}\n")
    (let* ((path (expand-file-name "lib.rs" root))
           (spec (plist-put (plist-put (copy-sequence tired--rust-section-spec)
                                       :require 'tired-test--missing-mode)
                            :mode 'tired-test--missing-mode))
           (tired-file-handlers
            (list (cons "\\.rs\\'"
                        (lambda (_path)
                          (tired--treesit-sections spec))))))
      (let ((label (tired-section-label
                    (car (tired-file-sections path)))))
        (should (equal (substring-no-properties label) "fn main"))
        (should (eq (get-text-property 0 'face label)
                    'font-lock-keyword-face))))))

(ert-deftest tired-treesit-spec-calls-an-available-mode ()
  "A spec calls its mode when the symbol is bound."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'rust t)))
  (tired-test--with-fixture
    (tired-test--write "lib.rs" "fn main() {}\n")
    (let ((called nil)
          (path (expand-file-name "lib.rs" root)))
      (cl-letf (((symbol-function 'tired-test--mode)
                 (lambda () (setq called t))))
        (let* ((spec (plist-put (copy-sequence tired--rust-section-spec)
                                :mode 'tired-test--mode))
               (tired-file-handlers
                (list (cons "\\.rs\\'"
                            (lambda (_path)
                              (tired--treesit-sections spec))))))
          (should (tired-file-sections path))
          (should called))))))

(ert-deftest tired-sections-of-a-markdown-file ()
  "A Markdown file lists ATX and setext headings and skips code fences."
  (skip-unless (and (require 'treesit nil t)
                    (treesit-ready-p 'markdown t)
                    (treesit-ready-p 'markdown-inline t)))
  (tired-test--with-fixture
    (tired-test--write "notes.md"
                        "# Intro\n\n## Detail\n\n```sh\n# not a heading\n```\n\nClosing\n=======\n")
    (tired root)
    (tired-test--goto "notes.md")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("Intro" . 1) ("Detail" . 2) ("Closing" . 1))))))

(ert-deftest tired-sections-of-a-cargo-manifest ()
  "A Cargo manifest lists the four tables and their entries one level in."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'toml t)))
  (tired-test--with-fixture
    (tired-test--write "Cargo.toml"
                        (concat "[package]\nname = \"demo\"\n\n"
                                "[features]\ndefault = [\"cache\", \"svg\"]\n"
                                "cache = [\"dep:jixel\"]\n\n"
                                "[dependencies]\nanyhow = \"1.0\"\n"
                                "image = { version = \"0.25.10\", default-features = false }\n"
                                "xdg = { version = \"3.0.0\", optional = true }\n\n"
                                "[dev-dependencies]\ntempfile = \"3.27.0\"\n\n"
                                "[build-dependencies]\ncc = \"1.0\"\n\n"
                                "[patch.crates-io]\ncc = \"1.1\"\n\n"
                                "[target.'cfg(unix)'.dependencies]\nfoo = \"2.0\"\n"))
    (tired root)
    (tired-test--goto "Cargo.toml")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("features (2)" . 1)
                     ("default  \u2192 cache, svg" . 2)
                     ("cache    \u2192 dep:jixel" . 2)
                     ("dependencies (3)" . 1)
                     ("anyhow   1.0" . 2)
                     ("image    0.25.10 [no-default]" . 2)
                     ("xdg      3.0.0   [optional]" . 2)
                     ("dev-dependencies (1)" . 1)
                     ("tempfile 3.27.0" . 2)
                     ("build-dependencies (1)" . 1)
                     ("cc       1.0" . 2))))
    (should (eq (tired-section-kind
                 (car (tired-file-sections
                       (expand-file-name "Cargo.toml" root))))
                'table))))

(ert-deftest tired-cargo-key-column-covers-every-table ()
  "Cargo rows share one key column across the four tables."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'toml t)))
  (tired-test--with-fixture
    (tired-test--write
     "Cargo.toml"
     (concat "[features]\nshort = [\"a\"]\n\n"
             "[dependencies]\na-much-longer-name = \"1.0\"\n"))
    (tired root)
    (tired-test--goto "Cargo.toml")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("features (1)" . 1)
                     ("short              \u2192 a" . 2)
                     ("dependencies (1)" . 1)
                     ("a-much-longer-name 1.0" . 2))))))

(ert-deftest tired-cargo-version-column-aligns-badges ()
  "Cargo dependency badges start in one version column."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'toml t)))
  (tired-test--with-fixture
    (tired-test--write
     "Cargo.toml"
     (concat "[dependencies]\n"
             "a = { version = \"1.0\", optional = true }\n"
             "a-longer = { version = \"0.25.10\", optional = true, "
             "default-features = false }\n"))
    (tired root)
    (tired-test--goto "Cargo.toml")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("dependencies (2)" . 1)
                     ("a        1.0     [optional]" . 2)
                     ("a-longer 0.25.10 [optional] [no-default]" . 2))))))

(ert-deftest tired-cargo-table-folds-its-entries ()
  "Folding a Cargo table section hides the entries below it."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'toml t)))
  (tired-test--with-fixture
    (tired-test--write "Cargo.toml"
                        "[dependencies]\nanyhow = \"1.0\"\nserde = \"1.0\"\n")
    (tired root)
    (tired-test--goto "Cargo.toml")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("dependencies (2)" . 1)
                     ("anyhow 1.0" . 2)
                     ("serde  1.0" . 2))))
    (tired-test--goto-section "dependencies (2)")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("dependencies (2)" . 1))))))

(ert-deftest tired-sections-of-a-sqlite-database ()
  "A SQLite file lists its tables and columns with a table action."
  (skip-unless (and (fboundp 'sqlite-available-p) (sqlite-available-p)))
  (tired-test--with-fixture
    (let ((path (expand-file-name "data.sqlite" root)))
      (let ((db (sqlite-open path nil)))
        (sqlite-execute db "CREATE TABLE logs (msg TEXT)")
        (sqlite-execute db "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL)")
        (sqlite-close db))
      (tired root)
      (tired-test--goto "data.sqlite")
      (tired-toggle-subdir)
      (should (equal (tired-test--sections)
                     '(("logs" . 1)
                       ("msg TEXT" . 2)
                       ("users" . 1)
                       ("id INTEGER PRIMARY KEY" . 2)
                       ("name TEXT NOT NULL" . 2))))
      (let ((table (car (tired-file-sections path))))
        (should (eq (tired-section-kind table) 'table))
        (should (consp (tired-section-action table)))))))

(ert-deftest tired-sqlite-table-section-counts-its-rows ()
  "A table section carries the number of rows that it holds."
  (skip-unless (and (fboundp 'sqlite-available-p) (sqlite-available-p)))
  (tired-test--with-fixture
    (let ((path (expand-file-name "data.sqlite" root)))
      (let ((db (sqlite-open path nil)))
        (sqlite-execute db "CREATE TABLE logs (msg TEXT)")
        (sqlite-execute db "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)")
        (sqlite-execute db "INSERT INTO users VALUES (1, 'ann'), (2, 'bob')")
        (sqlite-close db))
      (tired root)
      (tired-test--goto "data.sqlite")
      (tired-toggle-subdir)
      (should (equal (mapcar (lambda (section)
                               (cons (tired-section-label section)
                                     (tired-section-count section)))
                             (seq-filter (lambda (section)
                                           (eq (tired-section-kind section) 'table))
                                         (tired-file-sections path)))
                     '(("logs" . 0) ("users" . 2))))
      (tired-test--goto-section "users")
      (should (equal "2" (tired--elements-cell (tired--row-at-point))))
      (tired-test--goto-section "logs")
      (should (equal "0" (tired--elements-cell (tired--row-at-point))))
      (tired-test--goto-section "name TEXT")
      (should (equal "" (tired--elements-cell (tired--row-at-point)))))))

(ert-deftest tired-sqlite-tables-fill-their-size ()
  "A table section carries its bytes, indexes included; a view stays blank."
  (skip-unless (and (fboundp 'sqlite-available-p) (sqlite-available-p)))
  (tired-test--with-fixture
    (let ((path (expand-file-name "data.sqlite" root)))
      (let ((db (sqlite-open path nil)))
        (sqlite-execute db "CREATE TABLE plain (v TEXT)")
        (sqlite-execute db "CREATE TABLE indexed (v TEXT)")
        (sqlite-execute db "CREATE INDEX indexed_v ON indexed (v)")
        (sqlite-execute db "CREATE TABLE empty (v TEXT)")
        (sqlite-execute db "CREATE VIEW seen AS SELECT * FROM plain")
        (dotimes (i 200)
          (sqlite-execute db "INSERT INTO plain VALUES (?)"
                          (list (format "row-%d" i)))
          (sqlite-execute db "INSERT INTO indexed VALUES (?)"
                          (list (format "row-%d" i))))
        (sqlite-close db))
      (let* ((sections (tired-file-sections path))
             (find-table
              (lambda (name)
                (seq-find (lambda (section)
                            (and (eq (tired-section-kind section) 'table)
                                 (equal (tired-section-label section) name)))
                          sections))))
        (let ((plain (funcall find-table "plain"))
              (indexed (funcall find-table "indexed"))
              (empty (funcall find-table "empty"))
              (view (funcall find-table "seen")))
          (should (integerp (tired-section-size plain)))
          (should (> (tired-section-size plain) 0))
          (should (> (tired-section-size indexed)
                     (tired-section-size plain)))
          (should (> (tired-section-size empty) 0))
          (should-not (tired-section-size view))
          (should (equal (file-size-human-readable
                          (tired-section-size indexed))
                         (tired--size-cell indexed)))
          (should (equal "" (tired--size-cell view))))))))

(ert-deftest tired-sqlite-handler-lists-tables-without-dbstat ()
  "A SQLite build without `dbstat' still lists tables with empty sizes."
  (skip-unless (and (fboundp 'sqlite-available-p) (sqlite-available-p)))
  (tired-test--with-fixture
    (let ((path (expand-file-name "data.sqlite" root)))
      (let ((db (sqlite-open path nil)))
        (sqlite-execute db "CREATE TABLE users (id INTEGER)")
        (sqlite-close db))
      (let ((original (symbol-function 'sqlite-select)))
        (cl-letf (((symbol-function 'sqlite-select)
                   (lambda (db query &rest args)
                     (if (string-match-p "dbstat" query)
                         (error "No such table: dbstat")
                       (apply original db query args)))))
          (let ((sections (tired-file-sections path)))
            (should (equal (mapcar #'tired-section-label sections)
                           '("users" "id INTEGER")))
            (should-not (tired-section-size (car sections)))))))))

(ert-deftest tired-sections-of-a-sqlite-table-with-quotes ()
  "A table name with quotes still lists every table and column."
  (skip-unless (and (fboundp 'sqlite-available-p) (sqlite-available-p)))
  (tired-test--with-fixture
    (let ((path (expand-file-name "data.sqlite" root)))
      (let ((db (sqlite-open path nil)))
        (sqlite-execute db "CREATE TABLE \"a\"\"b\" (\"x\"\"y\" TEXT)")
        (sqlite-execute db "CREATE TABLE ok (id INTEGER)")
        (sqlite-close db))
      (should (equal (mapcar (lambda (section)
                               (cons (tired-section-label section)
                                     (tired-section-count section)))
                             (tired-file-sections path))
                     '(("a\"b" . 0)
                       ("x\"y TEXT" . nil)
                       ("ok" . 0)
                       ("id INTEGER" . nil)))))))

(ert-deftest tired-sqlite-column-labels-take-a-face-per-token ()
  "A SQLite column label paints its name, its type and its constraints."
  (let* ((label (tired--sqlite-column-label
                 '("0" "id" "INTEGER" 1 nil 1)))
         (bare (tired--sqlite-column-label '("0" "total" "" 0 nil 0))))
    (should (equal label "id INTEGER NOT NULL PRIMARY KEY"))
    (should (eq (get-text-property 0 'face label)
                'font-lock-variable-name-face))
    (should (eq (get-text-property 2 'face label) nil))
    (should (eq (get-text-property 3 'face label)
                'font-lock-type-face))
    (should (eq (get-text-property 11 'face label)
                'font-lock-keyword-face))
    (should (eq (get-text-property 20 'face label)
                'font-lock-keyword-face))
    (should (equal bare "total"))
    (should (eq (get-text-property 0 'face bare)
                'font-lock-variable-name-face))
    (let ((cell (tired--section-cell
                 (tired--section-create :label label :path "/x" :line 1))))
      (should (eq (get-text-property 0 'font-lock-face cell)
                  'font-lock-variable-name-face))
      (should (eq (get-text-property 3 'font-lock-face cell)
                  'font-lock-type-face)))))

(ert-deftest tired-section-token-faces-are-font-lock-built-ins ()
  "The SQLite and Parquet rows use the Font Lock faces directly."
  (dolist (face '(tired-sqlite-column-face
                  tired-sqlite-type-face
                  tired-sqlite-constraint-face
                  tired-parquet-name-face
                  tired-parquet-type-face
                  tired-parquet-constraint-face))
    (should-not (facep face))))

(ert-deftest tired-sqlite-table-action-opens-sqlite-mode ()
  "RET on a table section opens the database at that table."
  (skip-unless (and (fboundp 'sqlite-available-p) (sqlite-available-p)))
  (tired-test--with-fixture
    (let ((path (expand-file-name "data.sqlite" root)))
      (let ((db (sqlite-open path nil)))
        (sqlite-execute db "CREATE TABLE users (id INTEGER)")
        (sqlite-close db))
      (tired root)
      (tired-test--goto "data.sqlite")
      (tired-toggle-subdir)
      (tired-test--goto-section "users")
      (tired-find-file)
      (let ((buffer (get-buffer "*SQLite data.sqlite*")))
        (should buffer)
        (with-current-buffer buffer
          (should (derived-mode-p 'sqlite-mode))
          (should (looking-at "users")))
        (kill-buffer buffer)))))

(ert-deftest tired-sqlite-handler-rejects-a-non-database ()
  "A .db file that holds no database yields no sections."
  (tired-test--with-fixture
    (skip-unless (and (fboundp 'sqlite-available-p) (sqlite-available-p)))
    (tired-test--write "junk.db" "not a database")
    (should-not (tired-file-sections (expand-file-name "junk.db" root)))))

(ert-deftest tired-find-file-section-visits-its-line ()
  "RET on a section row visits the file at the section line."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n\n** Detail\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Detail")
    (tired-find-file)
    (should (equal (buffer-file-name)
                   (expand-file-name "notes.org" root)))
    ;; An org heading narrows the buffer, so widen before the line check.
    (widen)
    (should (= 3 (line-number-at-pos)))))

(ert-deftest tired-find-file-org-heading-narrows-to-its-subtree ()
  "RET on an org heading narrows the visited buffer to that subtree."
  (tired-test--with-fixture
    (tired-test--write "notes.org"
                        "* Intro\nintro body\n** Detail\ndetail body\n* Plans\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Detail")
    (tired-find-file)
    (should (buffer-narrowed-p))
    (let ((text (buffer-substring-no-properties
                 (point-min) (point-max))))
      (should (string-match-p "Detail" text))
      (should (string-match-p "detail body" text))
      (should-not (string-match-p "Intro" text)))))

(ert-deftest tired-find-file-org-heading-stays-wide-when-option-off ()
  "An org heading opens wide when `tired-org-narrow-on-open' is nil."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\nintro body\n* Plans\n")
    (let ((tired-org-narrow-on-open nil))
      (tired root)
      (tired-test--goto "notes.org")
      (tired-toggle-subdir)
      (tired-test--goto-section "Plans")
      (tired-find-file)
      (should-not (buffer-narrowed-p))
      (should (string-match-p
               "Intro" (buffer-substring-no-properties
                        (point-min) (point-max)))))))

(ert-deftest tired-find-file-non-org-section-stays-wide ()
  "A section of a non-org file opens without narrowing."
  (tired-test--with-fixture
    (tired-test--write "code.el" "(defun alpha ())\n(defun beta ())\n")
    (tired root)
    (tired-test--goto "code.el")
    (tired-toggle-subdir)
    (tired-test--goto-section "defun beta")
    (tired-find-file)
    (should-not (buffer-narrowed-p))))

(ert-deftest tired-section-rows-are-not-selectable ()
  "A selection command refuses a section row."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Intro")
    (should-error (tired-select-toggle) :type 'user-error)
    (should-not tired--selection)))

(ert-deftest tired-path-commands-use-the-file-of-a-section ()
  "A section stands for its file, so the path commands reach that file."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Intro")
    (let ((row (tired--row-at-point))
          (path (expand-file-name "notes.org" root)))
      (should (tired-section-p row))
      (should (equal (tired--row-path row) path))
      (should (equal (tired-entry-name (car (tired--selection-targets)))
                     "notes.org")))))

(ert-deftest tired-fold-hides-the-child-sections ()
  "TAB on a section row hides its children and TAB again shows them."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n\n** Detail\n\n* Plans\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Intro")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("Intro" . 1) ("Plans" . 1))))
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("Intro" . 1) ("Detail" . 2) ("Plans" . 1))))))

(ert-deftest tired-fold-keeps-point-at-the-label ()
  "A fold keeps point at the start of the section label it acted on."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n\n** Detail\n\n* Plans\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Detail")
    (tired-next-line 0)
    (should (= 4 (current-column)))
    (tired-toggle-subdir)
    (should (equal "Detail" (tired-section-label (tired--row-at-point))))
    (should (= 4 (current-column)))))

(ert-deftest tired-collapse-file-hides-the-sections ()
  "E collapses the sections that TAB expanded."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (should (tired-test--sections))
    (tired-test--goto "notes.org")
    (tired-collapse-file)
    (should-not (tired-test--sections))))

(ert-deftest tired-expand-file-rejects-a-file-without-handler ()
  "A file that no rule claims reports the missing handler."
  (tired-test--with-fixture
    (tired root)
    (tired-test--goto "alpha.txt")
    (should-error (tired-expand-file) :type 'user-error)
    (should-not (tired--expanded-p (expand-file-name "alpha.txt" root)))))

(ert-deftest tired-section-cache-follows-modification-time ()
  "The handler runs once per modification time, not once per redraw."
  (tired-test--with-fixture
    (tired-test--write "alpha.txt" "abc")
    (let ((calls 0)
          (path (expand-file-name "alpha.txt" root)))
      (let ((tired-file-handlers
             (list (cons "\\.txt\\'"
                         (lambda (_path)
                           (incf calls)
                           '((:label "alpha" :line 1)))))))
        (tired root)
        (tired-file-sections path)
        (tired-file-sections path)
        (should (= 1 calls))
        (set-file-times path (time-add (current-time) 60))
        (tired-file-sections path)
        (should (= 2 calls))
        (should (equal (tired-section-label (car (tired-file-sections path)))
                       "alpha"))))))

(ert-deftest tired-section-cache-follows-the-handler ()
  "A new handler re-parses a file whose modification time did not change."
  (tired-test--with-fixture
    (tired-test--write "alpha.txt" "abc")
    (let* ((path (expand-file-name "alpha.txt" root))
           (tired-file-handlers
            (list (cons "\\.txt\\'"
                        (lambda (_path) '((:label "first" :line 1)))))))
      (tired root)
      (should (equal (mapcar #'tired-section-label (tired-file-sections path))
                     '("first")))
      (let ((tired-file-handlers
             (list (cons "\\.txt\\'"
                         (lambda (_path) '((:label "second" :line 1)))))))
        (should (equal (mapcar #'tired-section-label (tired-file-sections path))
                       '("second")))))))

(ert-deftest tired-blood-section-cache-follows-the-mode ()
  "A Blood file parses again when the optional mode becomes available."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'blood t)))
  (tired-test--with-fixture
    (tired-test--write "main.blood" "pub fn main() {}\n")
    (let* ((path (expand-file-name "main.blood" root))
           (calls 0)
           (call (symbol-function 'tired--call-handler)))
      (tired root)
      (cl-letf (((symbol-function 'tired--call-handler)
                 (lambda (handler path)
                   (setq calls (1+ calls))
                   (funcall call handler path))))
        (cl-letf (((symbol-function 'blood-ts-mode) nil))
          (tired-file-sections path)
          (tired-file-sections path)
          (should (= calls 1)))
        (cl-letf (((symbol-function 'blood-ts-mode) #'ignore))
          (tired-file-sections path)
          (should (= calls 2))
          (tired-file-sections path)
          (should (= calls 2)))))))

(ert-deftest tired-section-cache-follows-the-python-depth ()
  "A new depth cap reaches a Python file that did not change."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'python t)))
  (tired-test--with-fixture
    (tired-test--write "demo.py"
                        "class Config:\n    def prop(self):\n        pass\n")
    (let ((path (expand-file-name "demo.py" root))
          (tired-python-section-depth nil))
      (tired root)
      (let ((labels (lambda ()
                      (mapcar (lambda (section)
                                (substring-no-properties
                                 (tired-section-label section)))
                              (tired-file-sections path)))))
        (should (equal (funcall labels) '("class Config" "def prop")))
        (setq tired-python-section-depth 0)
        (should (equal (funcall labels) '("class Config")))
        (setq tired-python-section-depth nil)
        (should (equal (funcall labels) '("class Config" "def prop")))))))

(ert-deftest tired-python-depth-reaches-a-redraw ()
  "A depth change drops the nested rows of a printed listing."
  (skip-unless (and (require 'treesit nil t) (treesit-ready-p 'python t)))
  (tired-test--with-fixture
    (tired-test--write "demo.py"
                        "class Config:\n    def prop(self):\n        pass\n")
    (let ((tired-python-section-depth nil))
      (tired root)
      (tired-test--goto "demo.py")
      (tired-toggle-subdir)
      (should (equal (mapcar #'car (tired-test--sections))
                     '("class Config" "def prop")))
      (setq tired-python-section-depth 0)
      (tired--redraw)
      (should (equal (mapcar #'car (tired-test--sections))
                     '("class Config")))
      (setq tired-python-section-depth nil)
      (tired--redraw)
      (should (equal (mapcar #'car (tired-test--sections))
                     '("class Config" "def prop"))))))

(ert-deftest tired-clear-caches-drops-the-section-cache ()
  "Clear caches empties the parsed sections of a live listing."
  (tired-test--with-fixture
    (tired-test--write "alpha.txt" "abc")
    (let ((calls 0)
          (path (expand-file-name "alpha.txt" root)))
      (let ((tired-file-handlers
             (list (cons "\\.txt\\'"
                         (lambda (_path)
                           (incf calls)
                           '((:label "alpha" :line 1)))))))
        (tired root)
        (tired-file-sections path)
        (tired-file-sections path)
        (should (= 1 calls))
        (tired-clear-caches)
        (tired-file-sections path)
        (should (= 2 calls))))))

(ert-deftest tired-broken-handler-keeps-the-listing ()
  "A handler that signals an error yields no sections and no crash."
  (tired-test--with-fixture
    (tired-test--write "alpha.txt" "abc")
    (let ((tired-file-handlers
           (list (cons "\\.txt\\'" (lambda (_path) (error "Boom"))))))
      (tired root)
      (tired-test--goto "alpha.txt")
      (should-error (tired-expand-file) :type 'user-error)
      (should (member "alpha.txt" (tired-test--names))))))

(ert-deftest tired-refresh-drops-a-vanished-expanded-file ()
  "Refresh forgets an expanded file that a command removed."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (let ((path (expand-file-name "notes.org" root)))
      (delete-file path)
      (tired-refresh)
      (should-not (tired--expanded-p path))
      (should-not (tired-test--sections)))))

(ert-deftest tired-watch-paths-cover-expanded-files ()
  "An expanded file gets its own notification watch."
  (tired-test--with-fixture
    (let ((tired-auto-revert t))
      (tired-test--write "notes.org" "* Intro\n")
      (tired root)
      (tired-test--goto "notes.org")
      (tired-toggle-subdir)
      (should (member (expand-file-name "notes.org" root)
                      (tired--watch-paths))))))

(ert-deftest tired-redraw-keeps-point-on-a-section-row ()
  "A redraw returns point to the same section, not to the file row."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n\n** Detail\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto-section "Detail")
    (tired--sort-by-column 'size)
    (should (equal (tired-section-label (tired--row-at-point)) "Detail"))))

(ert-deftest tired-filter-keeps-the-sections-of-a-visible-file ()
  "A filter on the file name keeps that file and all of its sections."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n\n** Detail\n")
    (tired-test--write "other.org" "* Other\n")
    (tired root)
    (tired-test--goto "notes.org")
    (tired-toggle-subdir)
    (tired-test--goto "other.org")
    (tired-toggle-subdir)
    (tired--apply-filter "notes")
    (should (equal (tired-test--sections)
                   '(("Intro" . 1) ("Detail" . 2))))
    (should (equal (tired-test--names) '("notes.org")))))

(ert-deftest tired-sections-of-a-tar-file ()
  "A tar archive lists its members and indents a nested member."
  (tired-test--with-fixture
    (tired-test--tar-write "bundle.tar"
                            '("docs" "" ?5)
                            '("docs/readme.md" "hello\n")
                            '("main.go" "package main\n"))
    (tired root)
    (tired-test--goto "bundle.tar")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("docs/" . 1) ("readme.md" . 2) ("main.go" . 1))))
    (should (eq (tired-section-kind
                 (car (tired-file-sections
                       (expand-file-name "bundle.tar" root))))
                'directory))))

(ert-deftest tired-tar-handler-reads-a-gnu-long-name ()
  "The handler follows a GNU long-name record."
  (let ((name (concat (make-string 120 ?n) ".txt")))
    (tired-test--with-fixture
      (tired-test--tar-write "long.tar"
                              (list "././@LongLink" (concat name "\0") ?L)
                              (list (substring name 0 99) "x\n"))
      (tired root)
      (tired-test--goto "long.tar")
      (tired-toggle-subdir)
      (should (equal (tired-test--sections) (list (cons name 1)))))))

(ert-deftest tired-tar-handler-reads-a-pax-name ()
  "The handler follows a pax extended header record."
  (let ((name (concat (make-string 120 ?p) ".txt")))
    (tired-test--with-fixture
      (tired-test--tar-write "pax.tar"
                              (list "PaxHeaders/x"
                                    (tired-test--pax-record "path" name)
                                    ?x)
                              (list (substring name 0 99) "y\n"))
      (tired root)
      (tired-test--goto "pax.tar")
      (tired-toggle-subdir)
      (should (equal (tired-test--sections) (list (cons name 1)))))))

(ert-deftest tired-tar-number-reads-a-gnu-base-256-size ()
  "A GNU base-256 size keeps its trailing zero bytes."
  (let ((field (concat (unibyte-string 128) (make-string 9 0)
                       (unibyte-string 1 0))))
    (should (= 256 (tired--tar-number field)))))

(ert-deftest tired-tar-handler-reads-a-base-256-size ()
  "A member header with a base-256 size reaches the right offset."
  (tired-test--with-fixture
    (let* ((content (make-string 256 ?x))
           (header (tired-test--tar-header "big.txt" 0 ?0))
           (field (concat (unibyte-string 128) (make-string 9 0)
                          (unibyte-string 1 0))))
      (tired-test--tar-put header 124 field)
      (tired-test--write-bytes
       "big.tar"
       (concat header content
               (make-string 256 ?\0)
               (make-string 1024 ?\0)))
      (tired root)
      (tired-test--goto "big.tar")
      (tired-toggle-subdir)
      (should (equal (tired-test--sections) '(("big.txt" . 1)))))))

(ert-deftest tired-tar-pax-records-ignore-a-bad-length ()
  "A pax record whose length is too short yields no record and no error."
  (should-not (tired--tar-pax-records "1 x\n"))
  (should-not (tired--tar-pax-records "999 x\n")))

(ert-deftest tired-tar-handler-ignores-a-bad-pax-header ()
  "A malformed pax length or negative pax size never loops or errors."
  (dolist (case `(("bad-length.tar" "1 x\n")
                  ("bad-size.tar"
                   ,(tired-test--pax-record "size" "-2048"))))
    (ert-info ((format "%s" (car case)))
      (tired-test--with-fixture
        (tired-test--tar-write (car case)
                               (list "PaxHeaders/x" (cadr case) ?x)
                               (list "ok.txt" "ok\n"))
        (tired root)
        (tired-test--goto (car case))
        (tired-toggle-subdir)
        (should (equal (tired-test--sections) '(("ok.txt" . 1))))))))

(ert-deftest tired-tar-handler-reads-a-compressed-archive ()
  "A `.tar.gz' archive reaches the same parser as a plain one."
  (skip-unless (executable-find "gzip"))
  (tired-test--with-fixture
    (tired-test--tar-write "bundle.tar.gz" '("a.txt" "a\n"))
    (tired root)
    (tired-test--goto "bundle.tar.gz")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections) '(("a.txt" . 1))))))

(ert-deftest tired-tar-handler-reads-a-zstd-archive ()
  "A `.tar.zst' archive reaches the same parser as a plain one."
  (skip-unless (and (executable-find "zstd")
                    (require 'jka-compr nil t)
                    (seq-find (lambda (entry)
                                (equal (aref entry 0) "\\.zst\\'"))
                              jka-compr-compression-info-list)))
  (tired-test--with-fixture
    (tired-test--tar-write "bundle.tar.zst" '("a.txt" "a\n"))
    (tired root)
    (tired-test--goto "bundle.tar.zst")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections) '(("a.txt" . 1))))))

(ert-deftest tired-tar-extract-writes-the-member ()
  "The action of a member row writes that member to a temporary file."
  (tired-test--with-fixture
    (tired-test--tar-write "bundle.tar" '("ok.txt" "payload\n"))
    (let ((file (tired--tar-extract (expand-file-name "bundle.tar" root)
                                    "ok.txt")))
      (unwind-protect
          (should (equal (tired-test--contents file) "payload\n"))
        (delete-directory (file-name-directory file) t)))))

(ert-deftest tired-tar-extract-refuses-a-directory ()
  "A directory member has no bytes to write."
  (tired-test--with-fixture
    (tired-test--tar-write "bundle.tar" '("docs" "" ?5))
    (should-error (tired--tar-extract (expand-file-name "bundle.tar" root)
                                      "docs")
                  :type 'user-error)))

(ert-deftest tired-tar-member-name-rejects-a-name-outside-the-archive ()
  "A member name that leaves the archive reads as no member."
  (should-not (tired--tar-member-name "../etc/passwd"))
  (should-not (tired--tar-member-name "/etc/passwd"))
  (should-not (tired--tar-member-name "./"))
  (should (equal (tired--tar-member-name "./a/b.txt") "a/b.txt")))

(ert-deftest tired-sections-of-a-file-above-the-size-limit-stay-out ()
  "A file above `tired-section-file-size-limit' keeps a plain row."
  (tired-test--with-fixture
    (tired-test--write "notes.org" "* Intro\n")
    (let ((path (expand-file-name "notes.org" root))
          (tired-section-file-size-limit 1))
      (should-not (tired-file-sections path))
      (let ((tired-section-file-size-limit nil))
        (should (tired-file-sections path))))))

(ert-deftest tired-sections-of-a-kicad-schematic ()
  "A KiCad schematic lists one row per placed unit and skips a virtual symbol."
  (tired-test--with-fixture
    (tired-test--write
     "board.kicad_sch"
     (concat "(kicad_sch\n"
             "\t(version 20260306)\n"
             "\t(generator \"eeschema\")\n"
             "\t(lib_symbols\n"
             "\t\t(symbol \"Device:R\"\n"
             "\t\t\t(property \"Reference\" \"R\" (at 2.54 0 0))\n"
             "\t\t\t(property \"Value\" \"R\" (at 0 0 0))\n"
             "\t\t)\n"
             "\t)\n"
             "\t(symbol\n"
             "\t\t(lib_id \"Device:R\")\n"
             "\t\t(at 100 100 0)\n"
             "\t\t(unit 1)\n"
             "\t\t(property \"Reference\" \"R1\" (at 0 0 0))\n"
             "\t\t(property \"Value\" \"10k\" (at 0 0 0))\n"
             "\t\t(property \"Footprint\" \"Resistor_SMD:R_0603\" (at 0 0 0))\n"
             "\t\t(instances (project \"demo\" (path \"/root\" (reference \"R1\") (unit 1))))\n"
             "\t)\n"
             "\t(symbol\n"
             "\t\t(lib_id \"power:GND\")\n"
             "\t\t(property \"Reference\" \"#PWR01\" (at 0 0 0))\n"
             "\t\t(property \"Value\" \"GND\" (at 0 0 0))\n"
             "\t)\n"
             "\t(symbol\n"
             "\t\t(lib_id \"Amplifier_Operational:LM324\")\n"
             "\t\t(unit 1)\n"
             "\t\t(property \"Reference\" \"U1\" (at 0 0 0))\n"
             "\t\t(property \"Value\" \"LM324\" (at 0 0 0))\n"
             "\t)\n"
             "\t(symbol\n"
             "\t\t(lib_id \"Amplifier_Operational:LM324\")\n"
             "\t\t(unit 2)\n"
             "\t\t(property \"Reference\" \"U1\" (at 0 0 0))\n"
             "\t\t(property \"Value\" \"LM324\" (at 0 0 0))\n"
             "\t)\n"
             ")\n"))
    (tired root)
    (tired-test--goto "board.kicad_sch")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("R1 10k   Resistor_SMD:R_0603" . 1)
                     ("U1 LM324" . 1)
                     ("U1 LM324" . 1))))
    (should (eq (tired-section-kind
                 (car (tired-file-sections
                       (expand-file-name "board.kicad_sch" root))))
                'symbol))))

(ert-deftest tired-kicad-scan-keeps-a-paren-inside-a-value ()
  "A parenthesis in a string or a bar leaves the depth of the scan alone."
  (tired-test--with-fixture
    (tired-test--write
     "divider.kicad_sch"
     (concat "(kicad_sch\n"
             "\t(version 20260306)\n"
             "\t(embedded_files (file (name \"notes.txt\") (data |(raw \" text|)))\n"
             "\t(symbol\n"
             "\t\t(lib_id \"Device:R\")\n"
             "\t\t(property \"Reference\" \"R1\" (at 0 0 0))\n"
             "\t\t(property \"Value\" \"divider (1/2)\" (at 0 0 0))\n"
             "\t)\n"
             ")\n"))
    (tired root)
    (tired-test--goto "divider.kicad_sch")
    (tired-toggle-subdir)
    (should (equal (tired-test--sections)
                   '(("R1 divider (1/2)" . 1))))))

;;; Parquet

(ert-deftest tired-parquet-sections-read-the-schema ()
  "A Parquet file shows its schema under a row of counts."
  (tired-test--with-fixture
    (tired-test--parquet-write
     "a.parquet"
     (list (tired-test--parquet-element "root" :children 2)
           (tired-test--parquet-element "id" :type 2 :repetition 1)
           (tired-test--parquet-element "nested" :children 1
                                         :repetition 1)
           (tired-test--parquet-element "x" :type 1 :repetition 1))
     :rows 12 :row-groups 2 :version 2)
    (let ((sections (tired-file-sections (expand-file-name "a.parquet" root))))
      (should (equal '("12 rows, 2 row groups, v2"
                       "id INT64 OPTIONAL"
                       "nested STRUCT OPTIONAL"
                       "x INT32 OPTIONAL")
                     (mapcar #'tired-section-label sections)))
      (should (equal '(0 0 0 1) (mapcar #'tired-section-level sections)))
      (should (equal '(title column table column)
                     (mapcar #'tired-section-kind sections)))
      (should (= 12 (tired-section-count (car sections))))
      (should (equal '(1 2 3 4) (mapcar #'tired-section-line sections))))))

(ert-deftest tired-parquet-sections-hide-the-list-group ()
  "A LIST field shows its element alone, one level under the field."
  (tired-test--with-fixture
    (tired-test--parquet-write
     "a.parquet"
     (list (tired-test--parquet-element "root" :children 2)
           (tired-test--parquet-element "tags" :children 1 :converted 3
                                         :repetition 1)
           (tired-test--parquet-element "list" :children 1 :repetition 2)
           (tired-test--parquet-element "element" :type 6 :repetition 1)
           (tired-test--parquet-element "attrs" :children 1 :converted 1
                                         :repetition 1)
           (tired-test--parquet-element "key_value" :children 2
                                        :repetition 2)
           (tired-test--parquet-element "key" :type 6 :repetition 0)
           (tired-test--parquet-element "value" :type 1 :repetition 1)))
    (let ((sections (cdr (tired-file-sections
                          (expand-file-name "a.parquet" root)))))
      (should (equal '("tags LIST OPTIONAL"
                       "element BYTE_ARRAY OPTIONAL"
                       "attrs MAP OPTIONAL"
                       "key BYTE_ARRAY REQUIRED"
                       "value INT32 OPTIONAL")
                     (mapcar #'tired-section-label sections)))
      (should (equal '(0 1 0 1 1)
                     (mapcar #'tired-section-level sections))))))

(ert-deftest tired-parquet-sections-keep-a-named-list-group ()
  "A struct that a user named `list' keeps its row."
  (tired-test--with-fixture
    (tired-test--parquet-write
     "a.parquet"
     (list (tired-test--parquet-element "root" :children 1)
           (tired-test--parquet-element "list" :children 1 :repetition 1)
           (tired-test--parquet-element "x" :type 1 :repetition 1)))
    (should (equal '("42 rows, 1 row group, v1"
                     "list STRUCT OPTIONAL"
                     "x INT32 OPTIONAL")
                   (mapcar #'tired-section-label
                           (tired-file-sections
                            (expand-file-name "a.parquet" root)))))))

(ert-deftest tired-parquet-sections-paint-each-token ()
  "A field label paints its name, its type and its repetition."
  (let* ((field (list :name "price" :physical "FIXED_LEN_BYTE_ARRAY"
                      :type-length 5 :repetition "OPTIONAL"
                      :converted "DECIMAL" :precision 10 :scale 2
                      :children 0 :field-id 3))
         (label (tired--parquet-field-label field)))
    (should (equal label
                   "price FIXED_LEN_BYTE_ARRAY [5] DECIMAL (10,2) OPTIONAL id=3"))
    (should (eq (get-text-property 0 'face label)
                'font-lock-variable-name-face))
    (should (eq (get-text-property (string-search "FIXED" label) 'face label)
                'font-lock-type-face))
    (should (eq (get-text-property (string-search "DECIMAL" label) 'face label)
                'font-lock-type-face))
    (should (eq (get-text-property (string-search "OPTIONAL" label) 'face label)
                'font-lock-keyword-face))
    (should (eq (get-text-property (string-search "id=" label) 'face label)
                'font-lock-keyword-face))))

(ert-deftest tired-parquet-sections-stay-out-of-a-foreign-file ()
  "A file with no footer has no sections."
  (tired-test--with-fixture
    (tired-test--write-bytes "a.parquet" "PAR1")
    (should-not (tired-file-sections (expand-file-name "a.parquet" root)))))

;;; PMTiles

(ert-deftest tired-pmtiles-sections-name-the-vector-layers ()
  "A PMTiles archive shows one row per vector layer."
  (tired-test--with-fixture
    (tired-test--pmtiles-write
     "a.pmtiles"
     "{\"vector_layers\":[{\"id\":\"roads\"},{\"id\":\"water\"}]}")
    (let ((sections (tired-file-sections
                     (expand-file-name "a.pmtiles" root))))
      (should (equal '("roads" "water")
                     (mapcar #'tired-section-label sections)))
      (should (equal '(0 0) (mapcar #'tired-section-level sections)))
      (should (equal '(table table)
                     (mapcar #'tired-section-kind sections)))
      (should (equal '(1 2) (mapcar #'tired-section-line sections))))))

(ert-deftest tired-pmtiles-sections-stay-out-of-a-foreign-file ()
  "A file with no PMTiles metadata has no sections."
  (tired-test--with-fixture
    (tired-test--write-bytes "a.pmtiles" "PMTiles")
    (should-not (tired-file-sections
                 (expand-file-name "a.pmtiles" root)))))

;;; WebAssembly

(ert-deftest tired-wasm-sections-name-the-sections ()
  "A wasm file lists its sections with their sizes and counts."
  (tired-test--with-fixture
    (tired-test--wasm-write
     "a.wasm"
     (list :id 1 :count 2 :payload "xx")
     (list :id 2 :count 3)
     (list :id 0 :name "name" :payload (unibyte-string 1))
     (list :id 10 :count 141 :payload "x"))
    (let* ((path (expand-file-name "a.wasm" root))
           (sections (tired-file-sections path)))
      (should (eq (tired-file-handler path) #'tired-file-sections-wasm))
      (should (equal '("type 2"
                       "import 3"
                       "custom:name"
                       "code 141")
                     (mapcar #'tired-section-label sections)))
      (should (equal '(3 1 6 3)
                     (mapcar #'tired-section-size sections)))
      (should (equal (file-size-human-readable 3)
                     (aref (tired--row (car sections) 0) 1)))
      (should (equal '(0 0 0 0) (mapcar #'tired-section-level sections)))
      (should (equal '(section section section section)
                     (mapcar #'tired-section-kind sections)))
      (should (equal '(1 2 3 4) (mapcar #'tired-section-line sections))))))

(ert-deftest tired-wasm-magic-handler-selects-the-sections ()
  "An extensionless wasm file expands through its magic prefix."
  (tired-test--with-fixture
    (tired-test--wasm-write
     "module"
     (list :id 1 :count 1))
    (let ((path (expand-file-name "module" root)))
      (should (eq (tired-file-handler path) #'tired-file-sections-wasm))
      (should (equal '("type 1")
                     (mapcar #'tired-section-label
                             (tired-file-sections path)))))))

(ert-deftest tired-wasm-sections-stay-out-of-a-foreign-file ()
  "A foreign extensionless file has no sections."
  (tired-test--with-fixture
    (tired-test--write "plain" "hello")
    (should-not (tired-file-sections (expand-file-name "plain" root)))))

;;; ELF

(ert-deftest tired-elf-sections-name-the-sections ()
  "An extensionless ELF file expands through its magic prefix."
  (tired-test--with-fixture
    (tired-test--elf-write
     "jpeg_info"
     :sections (list (list :name ".text" :type 1 :flags 6 :size 4)
                     (list :name ".rodata" :type 1 :flags 2 :size 3)))
    (let* ((path (expand-file-name "jpeg_info" root))
           (sections (tired-file-sections path)))
      (should (eq (tired-file-handler path) #'tired-file-sections-elf))
      (should (equal '(".text PROGBITS AX"
                       ".rodata PROGBITS A"
                       ".shstrtab STRTAB")
                     (mapcar #'tired-section-label sections)))
      (should (equal '(4 3 25) (mapcar #'tired-section-size sections)))
      (should (equal (file-size-human-readable 4)
                     (aref (tired--row (car sections) 0) 1)))
      (should (equal '(0 0 0) (mapcar #'tired-section-level sections)))
      (should (equal '(section section section)
                     (mapcar #'tired-section-kind sections)))
      (should (equal '(1 2 3) (mapcar #'tired-section-line sections))))))

(ert-deftest tired-elf-magic-handler-cache-clears ()
  "A cached miss clears when the file grows an ELF magic."
  (tired-test--with-fixture
    (tired-test--write "plain" "hello")
    (let ((path (expand-file-name "plain" root)))
      (should-not (tired-file-handler path))
      (tired-test--elf-write
       "plain"
       :sections (list (list :name ".text" :type 1 :flags 6 :size 4)))
      (should-not (tired-file-handler path))
      (tired-clear-caches)
      (should (eq (tired-file-handler path) #'tired-file-sections-elf)))))

(ert-deftest tired-elf-sections-stay-out-of-a-foreign-file ()
  "A foreign extensionless file has no sections."
  (tired-test--with-fixture
    (tired-test--write "plain" "hello")
    (should-not (tired-file-sections (expand-file-name "plain" root)))))

(ert-deftest tired-redraw-does-not-sniff-magic ()
  "Printing a listing reads no unclaimed file for its magic bytes."
  (tired-test--with-fixture
    (tired-test--write "plain" "hello")
    (let ((calls 0))
      (cl-letf (((symbol-function 'tired--file-magic-bytes)
                 (lambda (&rest _)
                   (setq calls (1+ calls))
                   nil)))
        (tired root)
        (should (zerop calls))))))

(ert-deftest tired-file-handler-skips-a-named-pipe ()
  "The magic lookup does not open a FIFO and block Emacs."
  (skip-unless (executable-find "mkfifo"))
  (tired-test--with-fixture
    (let ((path (expand-file-name "pipe" root)))
      (should (zerop (call-process "mkfifo" nil nil nil path)))
      (should-not (tired-file-handler path))
      (should-not (tired-file-sections path)))))

(provide 'tired-sections-test)

;;; tired-sections-test.el ends here
