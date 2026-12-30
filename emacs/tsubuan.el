;;; tsubuan.el --- Tsubuan でローマ字をその場で変換する  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: 0BSD
;; Package-Requires: ((emacs "27.1"))

;;; Commentary:

;; GUI の Emacs は、Ctrl 付きのキーを IME に渡さない。そこで、Emacs がキーを受け取り、
;; 変換だけを Tsubuan.app に頼む。Tsubuan.app を先にインストールしておくこと。
;;
;; 設定例:
;;   (load "/path/to/tsubuan/emacs/tsubuan.el")
;;   (global-set-key (kbd "C-;") #'tsubuan-convert)
;;
;; ローマ字のまま打って C-; で変換する。続けて押すと、次の候補に替わる。
;; リージョンがあれば、その範囲を変換する。

;;; Code:

(defgroup tsubuan nil
  "ローマ字をその場で日本語に変換する。"
  :group 'editing)

(defcustom tsubuan-program
  "~/Library/Input Methods/Tsubuan.app/Contents/MacOS/Tsubuan"
  "変換に使うプログラム。"
  :type 'file)

(defconst tsubuan--scan 500
  "カーソルの前を何文字読むか。Tsubuan が一度に変換する 400 文字と、手がかりの分。")

(defvar-local tsubuan--last nil
  "直前の変換。(開始位置 候補のリスト 何番目か)")

(defun tsubuan--candidates (text)
  "TEXT の末尾のローマ字を変換し、(文字数 . 候補のリスト) を返す。なければ nil。"
  (let ((program (expand-file-name tsubuan-program))
        (coding-system-for-read 'utf-8-unix)
        (coding-system-for-write 'utf-8-unix)
        ;; 今のフォルダーが消えていたり、リモートだったりしても動くように
        (default-directory "/"))
    (unless (file-executable-p program)
      (user-error "Tsubuan が見つかりません: %s" program))
    (with-temp-buffer
      (when (eq 0 (call-process-region text nil program nil '(t nil) nil "--candidates"))
        (let ((lines (split-string (buffer-string) "\n" t)))
          (cons (string-to-number (car lines)) (cdr lines)))))))

(defun tsubuan--replace (start end candidates index)
  "START から END までを、CANDIDATES の INDEX 番目に置き換える。"
  (goto-char end)
  (insert (nth index candidates))
  (delete-region start end)
  (setq tsubuan--last (list start candidates index)))

(defun tsubuan--next ()
  "直前に変換した文字を、次の候補に替えて、候補を並べて見せる。"
  (pcase-let* ((`(,start ,candidates ,index) tsubuan--last)
               (next (mod (1+ index) (length candidates))))
    (tsubuan--replace start (point) candidates next)
    ;; 打った文字を *Messages* に残さない
    (let ((message-log-max nil))
      (message "%s" (mapconcat
                     (lambda (i)
                       (let ((text (nth i candidates)))
                         (if (= i next) (propertize (concat "[" text "]") 'face 'highlight) text)))
                     (number-sequence 0 (1- (length candidates))) "  ")))))

(defun tsubuan--untouched-p ()
  "変換した直後で、文字もカーソルも動いていなければ non-nil。"
  (and tsubuan--last
       (eq last-command 'tsubuan-convert)
       (pcase-let ((`(,start ,candidates ,index) tsubuan--last))
         (and (<= (point-min) start (point))
              (string= (buffer-substring-no-properties start (point)) (nth index candidates))))))

;;;###autoload
(defun tsubuan-convert ()
  "カーソルの前のローマ字を日本語に変換する。続けて呼ぶと、次の候補に替える。"
  (interactive "*")
  (if (tsubuan--untouched-p)
      (tsubuan--next)
    (setq tsubuan--last nil)
    (let* ((region (use-region-p))
           (end (if region (region-end) (point)))
           (start (if region (region-beginning)
                    ;; ミニバッファでは、プロンプトを読まない
                    (max (minibuffer-prompt-end) (- end tsubuan--scan))))
           (result (tsubuan--candidates (buffer-substring-no-properties start end))))
      (unless (and result (or (not region) (= (car result) (- end start))))
        (user-error "変換できるローマ字がありません（一度に 400 文字まで）"))
      (tsubuan--replace (- end (car result)) end (cdr result) 0))))

(provide 'tsubuan)
;;; tsubuan.el ends here
