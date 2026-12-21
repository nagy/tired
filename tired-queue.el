;;; tired-queue.el --- The idle job queue of Tired  -*- lexical-binding: t -*-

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

;; The idle job queue that runs the directory size walks and the element
;; counts.  A job holds a kind, a key, a step function, a finish
;; function, a budget, the buffers that wait for its repaint, and a data
;; slot for its kind.  One pass runs one step of every job, so no kind
;; holds the queue, and a pass that leaves work schedules its own
;; successor.
;;
;; The queue holds no directory and no count, so `tired-core' and
;; `tired-elements' queue their own kinds here.  The only call back into
;; the listing is the reprint, `tired--redraw'.
;;
;; Design notes for a change in this file:
;;
;; - `tired--queue-enqueue' holds the idle jobs of the process, one per
;;   kind and key.  A pass takes the queue down, runs one step of every
;;   job, and starts another round over the unfinished jobs until every
;;   job spends its own `tired--job-budget' or pending input stops it.
;;   A job never spends the budget of another kind, so a nil budget
;;   bounds that job alone, and the pass adds the seconds that each step
;;   took.  A pass that leaves work schedules its own successor through
;;   `tired--queue-delay', and through `tired--queue-busy-delay' while a
;;   key waits.  Never chain an idle timer: a ripe idle timer stops the
;;   read loop before the wait that reads subprocess output, so a walk
;;   would starve every process of its output and sentinel.  See
;;   `docs/adr/0032'.
;; - A job belongs to the buffer that queued it, and a second listing
;;   that wants the same key joins the running job instead of queueing a
;;   second one.  A job that loses its last owner leaves the queue, so a
;;   killed buffer costs no step.
;; - The reprint rides one timer, and it repaints a dirty buffer alone
;;   when a window shows it and that buffer runs `tired-mode'.  A buffer
;;   that no window shows keeps its state and paints at its next redraw.

;;; Code:

(require 'cl-lib)

;; The reprint repaints a listing, and this library sits below the
;; listing, so the call takes a declaration and no load-time dependency.
(declare-function tired--redraw "tired-core" (&optional window))

(defcustom tired-queue-reprint-delay 0.2
  "Seconds between the last finished idle job and its repaint."
  :type 'number
  :group 'tired)

(cl-defstruct (tired--job (:constructor tired--job-create))
  "One resumable unit of work on the idle queue."
  kind
  key
  step
  finish
  budget
  owners
  data)

(defvar tired--queue-jobs nil
  "Jobs that wait for a step.")

(defvar tired--queue-index (make-hash-table :test #'equal)
  "Hash table that maps a job key to the job that holds it.")

(defvar tired--queue-timer nil
  "Idle timer that runs one more pass over `tired--queue-jobs'.")

(defvar tired--queue-dirty nil
  "Buffers that wait for a repaint after a finished job.")

(defvar tired--queue-reprint-timer nil
  "Timer that repaints the buffers in `tired--queue-dirty'.")

(defun tired--queue-index-key (job)
  "Return the key that maps to JOB in `tired--queue-index'."
  (declare (pure t) (side-effect-free t))
  (let ((key (tired--job-key job)))
    (when key
      (cons (tired--job-kind job) key))))

(defun tired--queue-job (kind key)
  "Return the queued job of KIND that holds KEY, or nil."
  (declare (side-effect-free t))
  (when key
    (gethash (cons kind key) tired--queue-index)))

(defun tired--queue-drop (job)
  "Remove JOB from the queue without a finish."
  (setq tired--queue-jobs (delq job tired--queue-jobs))
  (let ((key (tired--queue-index-key job)))
    (when (and key (eq (gethash key tired--queue-index) job))
      (remhash key tired--queue-index))))

(defun tired--queue-drop-where (predicate)
  "Drop every queued job that PREDICATE accepts."
  (dolist (job (copy-sequence tired--queue-jobs))
    (when (funcall predicate job)
      (tired--queue-drop job))))

(defun tired--queue-enqueue (job)
  "Push JOB onto the queue unless a job already holds its key."
  (let ((key (tired--queue-index-key job)))
    (unless (and key (gethash key tired--queue-index))
      (when key
        (puthash key job tired--queue-index))
      (push job tired--queue-jobs)
      (tired--queue-schedule)
      job)))

(defun tired--queue-adopt (job buffer)
  "Record JOB, so that BUFFER waits for its repaint."
  (unless (memq buffer (tired--job-owners job))
    (push buffer (tired--job-owners job))))

(defun tired--queue-mark-dirty (buffers)
  "Mark BUFFERS for a repaint after a finished job."
  (dolist (buffer buffers)
    (when (and (buffer-live-p buffer)
               (not (memq buffer tired--queue-dirty)))
      (push buffer tired--queue-dirty))))

(defun tired--queue-forget-buffer (buffer)
  "Drop BUFFER as an owner and drop every job that loses all owners."
  (setq tired--queue-dirty (delq buffer tired--queue-dirty))
  (dolist (job (copy-sequence tired--queue-jobs))
    (when (memq buffer (tired--job-owners job))
      (setf (tired--job-owners job) (delq buffer (tired--job-owners job)))
      (when (null (tired--job-owners job))
        (tired--queue-drop job)))))

(defun tired--queue-forget-current ()
  "Drop the current buffer as an owner and drop orphaned jobs."
  (tired--queue-forget-buffer (current-buffer)))

(defun tired--queue-finish (job)
  "Drop JOB from the queue and run its finish function."
  (tired--queue-drop job)
  (when (functionp (tired--job-finish job))
    (funcall (tired--job-finish job) job)))

(defun tired--queue-holds-p (job)
  "Return non-nil when JOB still holds its place in the queue."
  (declare (side-effect-free t))
  (let ((key (tired--queue-index-key job)))
    (or (null key)
        (eq (gethash key tired--queue-index) job))))

(defconst tired--queue-delay 0.02
  "Seconds between two idle queue passes.")

(defconst tired--queue-busy-delay 0.1
  "Seconds between two passes while a key waits.")

(defun tired--queue-run ()
  "Advance the queue until every job spends its budget or a key waits."
  (setq tired--queue-timer nil)
  (let ((pending tired--queue-jobs)
        (kept nil)
        (spent (make-hash-table :test #'eq))
        (progress t)
        (current nil))
    (setq tired--queue-jobs nil)
    (unwind-protect
        (catch 'done
          (while (or pending kept)
            (when (input-pending-p)
              (throw 'done nil))
            (if (null pending)
                ;; Every job took its turn, so the unfinished ones take the
                ;; next round inside this pass, and a round that spends no
                ;; step leaves the queue for the next pass.
                (if progress
                    (setq pending (nreverse kept)
                          kept nil
                          progress nil)
                  (throw 'done nil))
              (let* ((job (pop pending))
                     (budget (tired--job-budget job))
                     (used (gethash job spent 0)))
                (when (tired--queue-holds-p job)
                  (if (and budget (>= used budget))
                      (push job kept)
                    (let ((start (float-time)))
                      (setq progress t
                            current job)
                      (if (eq (funcall (tired--job-step job) job) :more)
                          (progn
                            (puthash job (+ used (- (float-time) start))
                                     spent)
                            (push job kept)
                            (setq current nil))
                        (setq current nil)
                        (tired--queue-finish job)))))))))
      ;; A step or a finish can signal, including a quit.  Restore the
      ;; jobs that the pass removed from the global list, and keep a job
      ;; whose step was interrupted if it still holds its queue place.
      (setq tired--queue-jobs
            (nconc (nreverse kept)
                   (when (and current (tired--queue-holds-p current))
                     (list current))
                   pending
                   (nreverse tired--queue-jobs)))
      (when tired--queue-jobs
        (tired--queue-schedule
         (and (input-pending-p) tired--queue-busy-delay)))
      (when tired--queue-dirty
        (tired--queue-reprint-schedule)))))

(defun tired--queue-schedule (&optional delay)
  "Arrange one more pass after DELAY seconds."
  (unless (timerp tired--queue-timer)
    (setq tired--queue-timer
          (run-at-time (or delay tired--queue-delay) nil
                       #'tired--queue-wake))))

(defun tired--queue-wake ()
  "Run one queue pass unless input waits."
  (setq tired--queue-timer nil)
  (cond
   ((null tired--queue-jobs) nil)
   ((input-pending-p) (tired--queue-schedule tired--queue-busy-delay))
   (t (tired--queue-run))))

(defun tired--queue-reprint-schedule ()
  "Arrange one reprint for every buffer that waits for a job."
  (unless (timerp tired--queue-reprint-timer)
    (setq tired--queue-reprint-timer
          (run-at-time tired-queue-reprint-delay nil
                       #'tired--queue-reprint))))

(defun tired--queue-reprint ()
  "Repaint every dirty buffer that a window shows."
  (setq tired--queue-reprint-timer nil)
  (let ((dirty tired--queue-dirty))
    (setq tired--queue-dirty nil)
    (dolist (buffer (delete-dups dirty))
      (when (and (buffer-live-p buffer)
                 (get-buffer-window buffer t)
                 (with-current-buffer buffer
                   (derived-mode-p 'tired-mode)))
        (with-current-buffer buffer
          (tired--redraw))))))

(provide 'tired-queue)

;;; tired-queue.el ends here
