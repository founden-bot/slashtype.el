;;; slashtype-test.el --- ERT test suite for slashtype.el -*- lexical-binding: t; -*-

;;; Commentary:
;; Run with:
;;   emacs --batch -L . -l ert -l slashtype-test.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'slashtype)

(ert-deftest slashtype-test-normalize-line-endings ()
  (should (string= (slashtype-normalize-line-endings "a\r\nb\rc\n") "a\nb\nc\n")))

(ert-deftest slashtype-test-normalize-keyword ()
  (should (string= (slashtype-normalize-keyword "pr") "/pr"))
  (should (string= (slashtype-normalize-keyword "  /code-review_1.0 ") "/code-review_1.0"))
  (should-not (slashtype-normalize-keyword "/"))
  (should-not (slashtype-normalize-keyword "/has space")))

(ert-deftest slashtype-test-parse-keyword-boundaries ()
  (should (equal (slashtype-parse-keyword-before-cursor "/pr") '("/pr" 0 3)))
  (should (equal (slashtype-parse-keyword-before-cursor "hello /review") '("/review" 6 13)))
  (should-not (slashtype-parse-keyword-before-cursor "https://slashtype.co/pr"))
  (should-not (slashtype-parse-keyword-before-cursor "src/components/pr"))
  (should (equal (slashtype-parse-keyword-before-cursor "(/todo") '("/todo" 1 6))))

(ert-deftest slashtype-test-expand-with-cursor-and-crlf ()
  (let ((res (slashtype-expand-with-cursor
              "File: {filename}\r\nDate: {date}\r\nClip: {clipboard}\r\n- {cursor}done"
              '(:filename "init.el" :date "2026-12-24" :clipboard "A\r\nB"))))
    (should-not (string-match-p "\r" (car res)))
    (should-not (string-match-p "{cursor}" (car res)))
    (should (string= (car res) "File: init.el\nDate: 2026-12-24\nClip: A\nB\n- done"))
    (should (= (cdr res) (length "File: init.el\nDate: 2026-12-24\nClip: A\nB\n- ")))))

(ert-deftest slashtype-test-buffer-expand-and-cursor ()
  (let ((slashtype-config-dir (make-temp-file "slashtype-emacs-test-" t))
        (slashtype--snippets nil))
    (unwind-protect
        (with-temp-buffer
          (insert "/pr")
          (should (slashtype-expand-at-point))
          (should (string-prefix-p "## Summary\n- \n" (buffer-string)))
          (should-not (string-match-p "{cursor}" (buffer-string)))
          (should (= (point) (+ 1 (length "## Summary\n- ")))))
      (delete-directory slashtype-config-dir t))))

(ert-deftest slashtype-test-readonly-buffer-safe ()
  (let ((slashtype-config-dir (make-temp-file "slashtype-emacs-ro-" t))
        (slashtype--snippets nil))
    (unwind-protect
        (with-temp-buffer
          (insert "/lgtm")
          (setq buffer-read-only t)
          (should-not (slashtype-expand-at-point))
          (should (string= (buffer-string) "/lgtm"))
          (should (string-match-p "LGTM" (car kill-ring))))
      (delete-directory slashtype-config-dir t))))

(ert-deftest slashtype-test-save-and-capf ()
  (let ((slashtype-config-dir (make-temp-file "slashtype-emacs-save-" t))
        (slashtype--snippets nil))
    (unwind-protect
        (progn
          (should (slashtype-save "/win" "Line1\r\nLine2 {cursor}end" "CRLF test"))
          (with-temp-buffer
            (insert "prefix /win")
            (let ((capf (slashtype-capf)))
              (should capf)
              (should (member "/win" (nth 2 capf))))
            (should (slashtype-expand-at-point))
            (should (string= (buffer-string) "prefix Line1\nLine2 end"))
            (should (= (point) (+ 1 (length "prefix Line1\nLine2 "))))))
      (delete-directory slashtype-config-dir t))))

(provide 'slashtype-test)
;;; slashtype-test.el ends here
