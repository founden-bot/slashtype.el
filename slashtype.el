;;; slashtype.el --- Cloud-synced /keyword text expander -*- lexical-binding: t; -*-

;; Copyright (C) 2026 O-mega Enterprise, Inc.

;; Author: Slashtype <hello@slashtype.co>
;; Maintainer: Slashtype <hello@slashtype.co>
;; Version: 1.0.1
;; Package-Requires: ((emacs "27.1"))
;; Keywords: abbrev, convenience, text
;; URL: https://github.com/founden-bot/slashtype.el

;; Permission is hereby granted, free of charge, to any person obtaining a copy
;; of this software and associated documentation files (the "Software"), to deal
;; in the Software without restriction, including without limitation the rights
;; to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
;; copies of the Software, and to permit persons to whom the Software is
;; furnished to do so, subject to the following conditions:
;;
;; The above copyright notice and this permission notice shall be included in
;; all copies or substantial portions of the Software.
;;
;; THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
;; IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
;; FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
;; AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
;; LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
;; OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
;; THE SOFTWARE.

;;; Commentary:

;; Slashtype expands `/keyword' snippets inside Emacs and optionally syncs
;; your snippet library across Emacs, Neovim, VS Code, Cursor, JetBrains IDEs,
;; Sublime Text, macOS, Windows, Slack, Gmail, and browsers.
;;
;; Works offline immediately with 20 free local snippets stored in
;; `~/.slashtype/emacs-snippets.json' and zero external dependencies.
;; Connecting a Slashtype library saves your scoped read-and-add app key in
;; `~/.slashtype/emacs-key' with 0600 permissions (never inside `init.el').
;;
;; Commands:
;;   `slashtype-expand-at-point' -- Expand `/keyword' before point
;;   `slashtype-pick'            -- Pick and insert a snippet (`completing-read')
;;   `slashtype-save'            -- Save a new snippet or active region
;;   `slashtype-connect'         -- Connect your cloud library via app key
;;   `slashtype-sync'            -- Sync snippets from your cloud library
;;   `slashtype-disconnect'      -- Remove local app key
;;   `slashtype-status'          -- Show connection state and snippet count
;;   `slashtype-capf'            -- Optional `completion-at-point-functions' source

;;; Code:

(require 'json)
(require 'subr-x)
(require 'url)
(require 'url-http)

(defgroup slashtype nil
  "Cloud-synced /keyword text expander."
  :group 'abbrev
  :prefix "slashtype-")

(defcustom slashtype-api-base "https://slashtype.co"
  "Base URL for the Slashtype API."
  :type 'string
  :group 'slashtype)

(defcustom slashtype-config-dir (expand-file-name "~/.slashtype")
  "Directory where Slashtype stores local snippets and the 0600 app key."
  :type 'directory
  :group 'slashtype)

(defconst slashtype-version "1.0.1"
  "Current version of `slashtype'.")

(defconst slashtype-free-local-limit 20
  "Maximum number of offline snippets without a connected Slashtype library.")

(defconst slashtype-default-snippets
  '(((keyword . "/pr")
     (title . "Pull request summary")
     (body . "## Summary\n- {cursor}\n\n## Verification\n- [ ] Tests pass\n- [ ] Checked edge cases"))
    ((keyword . "/review")
     (title . "Code review checklist")
     (body . "Reviewed `{filename}` on {date}:\n- Correctness: {cursor}\n- Tests:\n- Follow-ups:"))
    ((keyword . "/bug")
     (title . "Bug report template")
     (body . "**Steps to reproduce**\n1. {cursor}\n\n**Expected**\n\n**Actual**\n\n**File:** `{filename}`"))
    ((keyword . "/todo")
     (title . "Dated TODO comment")
     (body . "TODO({date}): {cursor}"))
    ((keyword . "/standup")
     (title . "Daily standup update")
     (body . "**Yesterday:**\n- {cursor}\n\n**Today:**\n- \n\n**Blockers:**\n- None"))
    ((keyword . "/lgtm")
     (title . "LGTM approval")
     (body . "LGTM — verified cleanly. Ready to merge."))
    ((keyword . "/date")
     (title . "ISO date")
     (body . "{date}"))
    ((keyword . "/shrug")
     (title . "Shrug")
     (body . "¯\\_(ツ)_/¯")))
  "Starter developer snippets available offline immediately.")

(defvar slashtype--snippets nil
  "Cached list of normalized snippet alists.")

(defun slashtype--key-path ()
  "Return the path to the local Slashtype Emacs app key file."
  (expand-file-name "emacs-key" slashtype-config-dir))

(defun slashtype--snippets-path ()
  "Return the path to the local Slashtype Emacs snippets cache file."
  (expand-file-name "emacs-snippets.json" slashtype-config-dir))

(defun slashtype-normalize-line-endings (text)
  "Normalize CRLF and CR line endings in TEXT to LF."
  (if (stringp text)
      (replace-regexp-in-string
       "\r" "\n"
       (replace-regexp-in-string "\r\n" "\n" text t t)
       t t)
    ""))

(defun slashtype-normalize-keyword (keyword)
  "Validate and normalize KEYWORD so it starts with `/', or return nil."
  (when (stringp keyword)
    (let ((trimmed (string-trim keyword)))
      (unless (or (string-empty-p trimmed) (string= trimmed "/"))
        (unless (string-prefix-p "/" trimmed)
          (setq trimmed (concat "/" trimmed)))
        (when (string-match-p "\\`/[A-Za-z0-9._-]+\\'" trimmed)
          trimmed)))))

(defun slashtype--alist-get-any (item keys)
  "Return the first non-nil value for any key in KEYS from alist ITEM."
  (let ((found nil))
    (while (and keys (not found))
      (let ((val (alist-get (car keys) item nil nil #'equal)))
        (when (and (stringp val) (not (string-empty-p val)))
          (setq found val)))
      (setq keys (cdr keys)))
    found))

(defun slashtype-normalize-snippets (raw)
  "Normalize RAW snippet alists, deduplicating by lowercase keyword."
  (let ((seen (make-hash-table :test #'equal))
        (out nil))
    (dolist (item (if (vectorp raw) (append raw nil) raw))
      (when (listp item)
        (let* ((kw (slashtype-normalize-keyword
                    (slashtype--alist-get-any item '(keyword "keyword" trigger "trigger" shortcut "shortcut"))))
               (body (slashtype-normalize-line-endings
                      (or (slashtype--alist-get-any item '(body "body" content "content" text "text")) "")))
               (title (or (slashtype--alist-get-any item '(name "name" title "title")) kw)))
          (when (and kw (not (string-empty-p body)))
            (let ((lower (downcase kw)))
              (unless (gethash lower seen)
                (puthash lower t seen)
                (push `((keyword . ,kw) (title . ,title) (body . ,body)) out)))))))
    (nreverse out)))

(defun slashtype--boundary-char-p (ch)
  "Return non-nil if character CH can legally precede a `/keyword'."
  (or (null ch)
      (memq ch '(?\s ?\t ?\n ?\( ?\[ ?\{ ?< ?\" ?' ?` ?. ?, ?\; ?: ?! ?? ?-))))

(defun slashtype-parse-keyword-before-cursor (line-before)
  "Parse `/keyword' at the end of LINE-BEFORE, ignoring URLs and file paths.
Returns (KEYWORD START-INDEX END-INDEX) with 0-based indices into LINE-BEFORE,
or nil when no valid `/keyword' ends the string."
  (when (and (stringp line-before) (not (string-empty-p line-before)))
    (when (string-match "\\(/[A-Za-z0-9._-]+\\)\\'" line-before)
      (let* ((start (match-beginning 1))
             (kw (match-string 1 line-before))
             (prev (when (> start 0) (aref line-before (1- start)))))
        (when (slashtype--boundary-char-p prev)
          (list kw start (length line-before)))))))

(defun slashtype-find-snippet (snippets keyword)
  "Find snippet matching KEYWORD in SNIPPETS (exact, then case-insensitive)."
  (when (stringp keyword)
    (let ((lower (downcase keyword))
          (exact nil)
          (fallback nil))
      (dolist (s snippets)
        (let ((kw (alist-get 'keyword s)))
          (cond
           ((and (not exact) (string= kw keyword))
            (setq exact s))
           ((and (not fallback) (string= (downcase kw) lower))
            (setq fallback s)))))
      (or exact fallback))))

(defun slashtype-expand-with-cursor (body &optional vars)
  "Expand placeholders in BODY using VARS and return (TEXT . CURSOR-OFFSET).
VARS may include :date, :time, :datetime, :clipboard, :selection, :filename.
CURSOR-OFFSET is the 0-based index in TEXT where point should land."
  (let* ((date-str (or (plist-get vars :date) (format-time-string "%Y-%m-%d")))
         (time-str (or (plist-get vars :time) (format-time-string "%H:%M")))
         (datetime-str (or (plist-get vars :datetime) (concat date-str " " time-str)))
         (clip-str (slashtype-normalize-line-endings (or (plist-get vars :clipboard) "")))
         (sel-str (slashtype-normalize-line-endings (or (plist-get vars :selection) "")))
         (file-str (or (plist-get vars :filename) ""))
         (text (slashtype-normalize-line-endings (or body ""))))
    (setq text (replace-regexp-in-string "{date}" date-str text t t))
    (setq text (replace-regexp-in-string "{time}" time-str text t t))
    (setq text (replace-regexp-in-string "{datetime}" datetime-str text t t))
    (setq text (replace-regexp-in-string "{clipboard}" clip-str text t t))
    (setq text (replace-regexp-in-string "{selection}" sel-str text t t))
    (setq text (replace-regexp-in-string "{filename}" file-str text t t))
    (let ((idx (string-match "{cursor}" text)))
      (if idx
          (let ((clean (concat (substring text 0 idx)
                               (replace-regexp-in-string
                                "{cursor}" ""
                                (substring text (+ idx (length "{cursor}")))
                                t t))))
            (cons clean idx))
        (cons text (length text))))))

(defun slashtype--ensure-dir ()
  "Ensure `slashtype-config-dir' exists with owner-only permissions."
  (unless (file-directory-p slashtype-config-dir)
    (make-directory slashtype-config-dir t)
    (ignore-errors (set-file-modes slashtype-config-dir #o700))))

(defun slashtype--read-key ()
  "Read the saved Slashtype app key, or return nil if not connected."
  (let ((path (slashtype--key-path)))
    (when (file-readable-p path)
      (let ((raw (string-trim (with-temp-buffer
                                (insert-file-contents path)
                                (buffer-string)))))
        (unless (string-empty-p raw) raw)))))

(defun slashtype--write-key (key)
  "Write KEY to `~/.slashtype/emacs-key' with 0600 permissions."
  (slashtype--ensure-dir)
  (let ((path (slashtype--key-path))
        (trimmed (string-trim key)))
    (with-temp-file path
      (insert trimmed "\n"))
    (ignore-errors (set-file-modes path #o600))
    path))

(defun slashtype--read-local-snippets ()
  "Load snippets from `~/.slashtype/emacs-snippets.json' or return defaults."
  (let ((path (slashtype--snippets-path)))
    (or (when (file-readable-p path)
          (ignore-errors
            (let* ((json-object-type 'alist)
                   (json-array-type 'list)
                   (parsed (with-temp-buffer
                             (insert-file-contents path)
                             (json-parse-buffer :object-type 'alist :array-type 'list)))
                   (items (or (alist-get 'snippets parsed) parsed))
                   (norm (slashtype-normalize-snippets items)))
              (when norm norm))))
        (slashtype-normalize-snippets slashtype-default-snippets))))

(defun slashtype--write-local-snippets (snippets)
  "Persist SNIPPETS to `~/.slashtype/emacs-snippets.json'."
  (slashtype--ensure-dir)
  (let* ((path (slashtype--snippets-path))
         (norm (slashtype-normalize-snippets snippets))
         (payload `((version . 1) (snippets . ,(vconcat norm)))))
    (with-temp-file path
      (insert (json-encode payload)))
    (ignore-errors (set-file-modes path #o600))
    path))

(defun slashtype-get-snippets ()
  "Return the active list of Slashtype snippets."
  (unless slashtype--snippets
    (setq slashtype--snippets (slashtype--read-local-snippets)))
  slashtype--snippets)

(defun slashtype--http-request (method endpoint key &optional body-alist)
  "Perform an HTTPS request with METHOD to ENDPOINT using bearer KEY.
Returns (STATUS . PARSED-BODY) or signals an error on network failure."
  (let* ((base (replace-regexp-in-string "/+\\'" "" slashtype-api-base))
         (url (concat base endpoint))
         (url-request-method method)
         (url-request-extra-headers
          `(("Authorization" . ,(concat "Bearer " key))
            ("Accept" . "application/json")
            ("X-Slashtype-App" . "emacs")
            ("User-Agent" . ,(concat "slashtype-emacs/" slashtype-version))
            ,@(when body-alist '(("Content-Type" . "application/json")))))
         (url-request-data
          (when body-alist (encode-coding-string (json-encode body-alist) 'utf-8)))
         (buf (url-retrieve-synchronously url t t 12)))
    (unless buf
      (error "Network error reaching %s" base))
    (unwind-protect
        (with-current-buffer buf
          (goto-char (point-min))
          (let ((status (or (bound-and-true-p url-http-response-status) 0)))
            (re-search-forward "\r?\n\r?\n" nil 'move)
            (let* ((raw (buffer-substring-no-properties (point) (point-max)))
                   (parsed (unless (string-empty-p (string-trim raw))
                             (ignore-errors
                               (json-parse-string raw :object-type 'alist :array-type 'list)))))
              (cons status parsed))))
      (kill-buffer buf))))

(defun slashtype--read-clipboard-if-needed (body)
  "Read the clipboard or latest kill only when BODY uses `{clipboard}'."
  (if (and (stringp body) (string-match-p "{clipboard}" body))
      (or (ignore-errors (gui-get-selection 'CLIPBOARD))
          (current-kill 0 t)
          "")
    ""))

(defun slashtype--insert-snippet (snippet &optional start-pos end-pos selection)
  "Insert expanded SNIPPET replacing START-POS..END-POS (or at point).
If the buffer is read-only, copies expanded text to the kill ring instead."
  (let* ((body (alist-get 'body snippet))
         (kw (alist-get 'keyword snippet))
         (filename (if buffer-file-name (file-name-nondirectory buffer-file-name) (buffer-name)))
         (expanded (slashtype-expand-with-cursor
                    body
                    (list :clipboard (slashtype--read-clipboard-if-needed body)
                          :selection (or selection "")
                          :filename filename)))
         (text (car expanded))
         (cursor-offset (cdr expanded)))
    (if buffer-read-only
        (progn
          (kill-new text)
          (message "Slashtype: buffer is read-only — copied %s to kill ring." kw)
          nil)
      (let ((insert-start (or start-pos (point))))
        (when (and start-pos end-pos)
          (delete-region start-pos end-pos))
        (goto-char insert-start)
        (insert text)
        (goto-char (+ insert-start cursor-offset))
        t))))

;;;###autoload
(defun slashtype-expand-at-point ()
  "Expand the `/keyword' immediately before point in the current buffer."
  (interactive)
  (let* ((line-start (line-beginning-position))
         (before (buffer-substring-no-properties line-start (point)))
         (parsed (slashtype-parse-keyword-before-cursor before)))
    (if (not parsed)
        (progn
          (message "Slashtype: no /keyword before point.")
          nil)
      (let* ((kw (nth 0 parsed))
             (rel-start (nth 1 parsed))
             (snippet (slashtype-find-snippet (slashtype-get-snippets) kw)))
        (if (not snippet)
            (progn
              (message "Slashtype: no snippet found for %s" kw)
              nil)
          (slashtype--insert-snippet snippet (+ line-start rel-start) (point)))))))

;;;###autoload
(defun slashtype-pick ()
  "Choose a Slashtype snippet with `completing-read' and insert it."
  (interactive)
  (let* ((snippets (slashtype-get-snippets))
         (choices (mapcar (lambda (s)
                            (cons (format "%-14s  %s"
                                          (alist-get 'keyword s)
                                          (alist-get 'title s))
                                  s))
                          snippets))
         (selection (when (use-region-p)
                      (buffer-substring-no-properties (region-beginning) (region-end))))
         (picked (completing-read "Slashtype snippet: " choices nil t))
         (snippet (cdr (assoc picked choices))))
    (when snippet
      (if (use-region-p)
          (slashtype--insert-snippet snippet (region-beginning) (region-end) selection)
        (slashtype--insert-snippet snippet nil nil selection)))))

;;;###autoload
(defun slashtype-save (keyword body &optional title)
  "Save a snippet with KEYWORD, BODY, and optional TITLE.
Saves to your connected Slashtype cloud library, or locally (20 free)."
  (interactive
   (let* ((initial (when (use-region-p)
                     (buffer-substring-no-properties (region-beginning) (region-end))))
          (kw (read-string "Slashtype /keyword (e.g. /sig): "))
          (text (or initial (read-string (format "Snippet text for %s: " kw)))))
     (list kw text kw)))
  (let ((kw (slashtype-normalize-keyword keyword))
        (clean-body (slashtype-normalize-line-endings body)))
    (unless kw
      (user-error "Keyword must start with / and use letters, numbers, ., _, or -"))
    (when (string-empty-p clean-body)
      (user-error "Snippet body cannot be empty"))
    (let* ((snippets (slashtype-get-snippets))
           (key (slashtype--read-key))
           (item `((keyword . ,kw)
                   (title . ,(if (and (stringp title) (not (string-empty-p title))) title kw))
                   (body . ,clean-body))))
      (if key
          (let* ((payload `((keyword . ,kw)
                            (name . ,(if (and (stringp title) (not (string-empty-p title))) title kw))
                            (text . ,clean-body)))
                 (res (slashtype--http-request "POST" "/api/v1/snippets" key payload))
                 (status (car res))
                 (err-body (cdr res)))
            (unless (and (>= status 200) (< status 300))
              (user-error "Slashtype cloud save failed (HTTP %s): %s"
                          status
                          (or (and (listp err-body) (alist-get 'error err-body)) "request rejected"))))
        (when (and (not (slashtype-find-snippet snippets kw))
                   (>= (length snippets) slashtype-free-local-limit))
          (user-error "Free offline library holds %d snippets; run M-x slashtype-connect for unlimited synced snippets"
                      slashtype-free-local-limit)))
      (let ((updated nil)
            (replaced nil))
        (dolist (s snippets)
          (if (string= (downcase (alist-get 'keyword s)) (downcase kw))
              (progn (push item updated) (setq replaced t))
            (push s updated)))
        (unless replaced (push item updated))
        (setq slashtype--snippets (nreverse updated))
        (slashtype--write-local-snippets slashtype--snippets)
        (message "Slashtype: saved %s (%s)." kw (if key "synced to cloud" "saved locally"))
        t))))

;;;###autoload
(defun slashtype-sync ()
  "Fetch the latest snippets from your connected Slashtype cloud library."
  (interactive)
  (let ((key (slashtype--read-key)))
    (unless key
      (user-error "Not connected. Run M-x slashtype-connect (create a key at %s/app/keys?app=emacs)"
                  slashtype-api-base))
    (let* ((res (slashtype--http-request "GET" "/api/v1/snippets" key))
           (status (car res))
           (body (cdr res)))
      (unless (and (>= status 200) (< status 300))
        (user-error "Slashtype sync failed (HTTP %s)" status))
      (let* ((items (or (alist-get 'snippets body) (alist-get 'items body) body))
             (norm (slashtype-normalize-snippets items)))
        (setq slashtype--snippets norm)
        (slashtype--write-local-snippets norm)
        (message "Slashtype: synced %d snippet%s." (length norm) (if (= (length norm) 1) "" "s"))
        norm))))

;;;###autoload
(defun slashtype-connect (key)
  "Connect your Slashtype library using a scoped Emacs app KEY.
Create a key at `https://slashtype.co/app/keys?app=emacs'.  Saved with 0600
permissions in `~/.slashtype/emacs-key'."
  (interactive
   (list (read-passwd (format "Slashtype Emacs key (%s/app/keys?app=emacs): " slashtype-api-base))))
  (let ((trimmed (string-trim (or key ""))))
    (when (string-empty-p trimmed)
      (user-error "Key cannot be empty"))
    (let* ((res (slashtype--http-request "GET" "/api/v1/snippets" trimmed))
           (status (car res))
           (body (cdr res)))
      (unless (and (>= status 200) (< status 300))
        (user-error "Slashtype rejected key (HTTP %s)" status))
      (slashtype--write-key trimmed)
      (let* ((items (or (alist-get 'snippets body) (alist-get 'items body) body))
             (norm (slashtype-normalize-snippets items)))
        (setq slashtype--snippets norm)
        (slashtype--write-local-snippets norm)
        (message "Slashtype: connected and synced %d snippets (key saved 0600 in %s)."
                 (length norm) (slashtype--key-path))))))

;;;###autoload
(defun slashtype-disconnect ()
  "Disconnect Slashtype cloud sync and delete `~/.slashtype/emacs-key'."
  (interactive)
  (let ((path (slashtype--key-path)))
    (when (file-exists-p path)
      (delete-file path)))
  (message "Slashtype: disconnected. Local cache kept at %s." (slashtype--snippets-path)))

;;;###autoload
(defun slashtype-status ()
  "Show Slashtype version, connection mode, and snippet count."
  (interactive)
  (let ((snippets (slashtype-get-snippets))
        (connected (not (null (slashtype--read-key)))))
    (message "Slashtype v%s — %s — %d snippets — cache: %s"
             slashtype-version
             (if connected "connected (cloud)" "offline (free local)")
             (length snippets)
             (slashtype--snippets-path))))

;;;###autoload
(defun slashtype-capf ()
  "Completion-at-point function (`capf') for Slashtype `/keyword' snippets.
Add to `completion-at-point-functions' for Corfu, Company, or built-in UI."
  (let* ((line-start (line-beginning-position))
         (before (buffer-substring-no-properties line-start (point)))
         (parsed (slashtype-parse-keyword-before-cursor before)))
    (when parsed
      (let* ((start (+ line-start (nth 1 parsed)))
             (end (point))
             (snippets (slashtype-get-snippets))
             (table (mapcar (lambda (s) (alist-get 'keyword s)) snippets)))
        (list start end table
              :exclusive 'no
              :annotation-function
              (lambda (cand)
                (let ((s (slashtype-find-snippet snippets cand)))
                  (when s (concat "  " (alist-get 'title s)))))
              :exit-function
              (lambda (cand status)
                (when (eq status 'finished)
                  (let ((s (slashtype-find-snippet snippets cand)))
                    (when s
                      (slashtype--insert-snippet s (- (point) (length cand)) (point)))))))))))

(provide 'slashtype)
;;; slashtype.el ends here
