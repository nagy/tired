;;; tired-export.el --- Export commands for Tired  -*- lexical-binding: t -*-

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

;; Three commands write the current view to a read-only buffer:
;; `tired-export-csv' writes the four disk columns,
;; `tired-export-text' writes the view with a relative path on every
;; line, and `tired-export-json' writes the array that `rclone lsjson'
;; prints.  Each command reads the transient selection first, then the
;; active region, then every visible entry.  Section rows stay out,
;; because a section is not a file.
;;
;; Design notes for a change in this file:
;;
;; - A whole-view export reuses one buffer per format and directory, and
;;   a partial export makes a new buffer, because another selection holds
;;   other rows.  A command keeps the selection and the region and leaves
;;   the buffer unmodified.
;; - The buffer takes the listing directory as `default-directory', so a
;;   later `C-x C-w' starts there.  Read a buffer-local variable before
;;   `with-current-buffer', or the target buffer supplies its own value.
;; - The JSON follows the `rclone lsjson' object, so a field name and a
;;   directory size of -1 stay as rclone prints them.  The CSV export
;;   reports 0 for a directory, because that total needs a walk.  Test a
;;   new field against an rclone listing before you add it.
;; - Every timestamp formats through `tired--format-time', so one advice
;;   reaches all three exports.  Keep RFC 3339 fixed, because CSV readers
;;   and `rclone' parse it.

;;; Code:

(require 'json)
(require 'subr-x)
(require 'tired-core)

(declare-function mailcap-extension-to-mime "mailcap" (extension))

(defconst tired-export-mime-fallback "application/octet-stream"
  "MIME type for a file that mailcap does not know.")

(defconst tired-export-directory-mime "inode/directory"
  "MIME type that the rclone local backend gives a directory.")

(defun tired--export-relative-path (entry)
  "Return the path of ENTRY relative to the shown directory."
  (declare (side-effect-free t))
  (file-relative-name (tired-entry-path entry) tired--directory))

(defun tired--export-byte-count (entry)
  "Return the size field of ENTRY in bytes."
  (declare (pure t) (side-effect-free t))
  (if (tired-entry-dirp entry) 0 (or (tired-entry-size entry) 0)))

(defun tired--export-rfc3339 (time &optional nanoseconds)
  "Return TIME as an RFC 3339 stamp, with NANOSECONDS when requested."
  (declare (side-effect-free t))
  (if nanoseconds
      (tired--format-time "%Y-%m-%dT%H:%M:%S.%NZ" (or time 0) t)
    (tired--format-time "%Y-%m-%dT%H:%M:%S%:z" (or time 0))))

(defun tired--export-text (entries)
  "Return ENTRIES as aligned text with a relative path on every line."
  (declare (side-effect-free t))
  (let* ((rows (mapcar (lambda (entry)
                         (list (tired--export-relative-path entry)
                               (tired--size-cell entry)
                               (tired--format-time
                                tired-date-format
                                (or (tired-entry-mtime entry) 0))
                               (or (tired-entry-mode entry) "")))
                       entries))
         (width (max tired-name-column-min-width
                     (apply #'max 0
                            (mapcar (lambda (row) (string-width (car row)))
                                    rows)))))
    (mapconcat (lambda (row)
                 (string-trim-right
                  (concat (string-pad (nth 0 row) width)
                          " "
                          (string-pad (nth 1 row) 9 ?\s t)
                          " "
                          (string-pad (nth 2 row) 16)
                          " "
                          (nth 3 row))))
               rows
               "\n")))

(defun tired--export-csv-field (value)
  "Return VALUE as one CSV field."
  (declare (pure t) (side-effect-free t))
  (if (string-match-p "[,\"\n\r]" value)
      (concat "\"" (string-replace "\"" "\"\"" value) "\"")
    value))

(defun tired--export-csv (entries)
  "Return ENTRIES as CSV text with a header row."
  (declare (side-effect-free t))
  (mapconcat
   #'identity
   (cons "Name,Size,Modified,Mode"
         (mapcar (lambda (entry)
                   (mapconcat
                    #'tired--export-csv-field
                    (list (tired--export-relative-path entry)
                          (number-to-string (tired--export-byte-count entry))
                          (tired--export-rfc3339
                           (tired-entry-mtime entry))
                          (or (tired-entry-mode entry) ""))
                    ","))
                 entries))
   "\n"))

(defun tired--export-mime-type (entry path)
  "Return the MIME type of ENTRY, whose relative path is PATH."
  (if (tired--directory-entry-p entry)
      tired-export-directory-mime
    (let ((extension (file-name-extension path)))
      (or (and extension
               (require 'mailcap nil t)
               (mailcap-extension-to-mime extension))
          tired-export-mime-fallback))))

(defun tired--export-json-object (entry)
  "Return the `rclone lsjson' object for ENTRY."
  (let* ((path (tired--export-relative-path entry))
         (directory (tired--directory-entry-p entry))
         (mtime (tired-entry-mtime entry)))
    (list (cons "Path" path)
          (cons "Name" (file-name-nondirectory path))
          (cons "Size" (if directory -1 (or (tired-entry-size entry) 0)))
          (cons "MimeType" (tired--export-mime-type entry path))
          (cons "ModTime" (tired--export-rfc3339 mtime t))
          (cons "IsDir" (if directory t :json-false)))))

(defun tired--export-json (entries)
  "Return ENTRIES as the JSON array that `rclone lsjson' prints."
  (if (null entries)
      "[]"
    (concat "[\n"
            (mapconcat (lambda (entry)
                         (json-encode (tired--export-json-object entry)))
                       entries ",\n")
            "\n]")))

(defun tired--export-mode (format)
  "Return the major mode symbol that FORMAT wants."
  (pcase format
    ('csv (if (require 'csv-mode nil t) 'csv-mode 'text-mode))
    ('json (if (require 'js nil t) 'js-json-mode 'text-mode))
    (_ 'text-mode)))

(defun tired--export-buffer (format count selected)
  "Return the FORMAT export buffer for COUNT entries, fresh when SELECTED."
  (let ((name (format "*Tired Export %s: %s"
                      (symbol-name format)
                      (directory-file-name
                       (abbreviate-file-name tired--directory)))))
    (if selected
        (generate-new-buffer (format "%s (%d selected)*" name count))
      (get-buffer-create (format "%s*" name)))))

(defun tired--export-fill (buffer text format directory)
  "Fill BUFFER with TEXT in FORMAT and DIRECTORY."
  (with-current-buffer buffer
    (setq default-directory directory)
    (funcall (tired--export-mode format))
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert text)
      (unless (bolp)
        (insert "\n")))
    (setq buffer-read-only t)
    (set-buffer-modified-p nil)))

(defun tired--export (format)
  "Export the current view in FORMAT to a read-only buffer."
  (let* ((partial (or (tired--selected-entries)
                      (tired--region-entries)))
         (entries (or partial (tired--visible-entries)))
         (text (pcase format
                 ('csv (tired--export-csv entries))
                 ('text (tired--export-text entries))
                 ('json (tired--export-json entries))
                 (_ (error "Unknown export format: %S" format))))
         (buffer (tired--export-buffer format (length entries) partial)))
    (tired--export-fill buffer text format tired--directory)
    (pop-to-buffer buffer)
    (goto-char (point-min))
    (message "Exported %d %s to %s"
             (length entries)
             (if (= (length entries) 1) "entry" "entries")
             (buffer-name buffer))
    buffer))

(defun tired-export-csv ()
  "Export the targets or the whole view as CSV."
  (declare (modes tired-mode))
  (interactive)
  (tired--export 'csv))

(defun tired-export-text ()
  "Export the targets or the whole view as aligned plain text."
  (declare (modes tired-mode))
  (interactive)
  (tired--export 'text))

(defun tired-export-json ()
  "Export the targets or the whole view in the `rclone lsjson' shape."
  (declare (modes tired-mode))
  (interactive)
  (tired--export 'json))

(provide 'tired-export)

;;; tired-export.el ends here
