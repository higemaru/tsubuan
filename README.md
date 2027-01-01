# Tsubuan (alpha)

## 概要

日本語入力モードを持たない、macOS 用の IME です。変換キー（既定は Ctrl+;）で、カーソル直前のローマ字を日本語に変換します。

```
asitahakittoiihininaru|   ← Ctrl+;
        ↓
明日はきっといい日になる|
```

- 変換はオフラインで実行します。通信するのは、インストールの際 AI モデルとライブラリを取得する時だけです

  - Tsubuan は、[AzooKeyKanaKanjiConverter](https://github.com/azooKey/AzooKeyKanaKanjiConverter) + Zenzai のフロントエンドです。インストール時、Zenzai が利用する AI モデルをダウンロードします
  - 入力した文字の自動学習はありません

### 注意事項

実装の大部分を Claude Code が担っています。ご留意ください。

## 変換について

- Ctrl+; で変換、連続で Ctrl+; を押すと、候補の一覧が表示されます。Ctrl+Shift+; で逆回りです

- Ctrl+Opt+; は無変換です。漢字にせず、ひらがな → カタカナ → 全角英数 → 元のローマ字の順に切り替わります

- 確定の操作は不要です。そのまま続きを入力してください

  - 変換候補表示中は、そのまま入力もできますし、Ctrl+J / Ctrl+M / Return で確定可能です

- 変換対象は、カーソルの直前に続いている ASCII 文字です。空白・改行・日本語があれば、その後ろだけを変換します

  - 一度に変換できるのは 400 文字までです

  - カーソルの直前が半角スペースの時は、全角スペースに変換します

- 変換候補の優先順位は固定です。ユーザー辞書もありません

### 変換中の操作

変換候補表示中、次の操作が可能です。

| キー | 動き |
|---|---|
| `↓` `Ctrl+N` / 変換キー | 次の候補 |
| `↑` `Ctrl+P` / Shift+変換キー | 前の候補 |
| `←` / `→` | 文節を選択する（後述） |
| `Shift+←` `Shift+→` | 文節を縮める、伸ばす |
| `Enter` / `Ctrl+M` / `Ctrl+J` | 確定して候補を閉じる。改行はしない |
| `Esc` | 取り消して、元のローマ字に戻す |
| その他の入力 | 確定して閉じ、続けて普通に入力される |

アプリによって変換中の文字の位置が取得できず、一覧が表示されないケースがあります。変換は可能です。

### 文節ごとに変換

長い文の一部だけが違う時に使います。候補の一覧が表示されている間に `←` `→` で、文が文節に分かれ、一覧の表示は、選んだ文節の候補に変わります。

```
川の端を渡って、   ← 変換キーを 2 回押して、一覧を出す
川の｜端を｜渡って、   ← → を 2 回押して「端を」を選び、↑ ↓ で「橋を」を選択
川の橋を渡って、   ← Enter で全文を確定
```

- `→` / `←` での文節移動は、変換中文字列の先頭 / 末尾の文節で一周します
- `Shift+←` / `Shift+→` は、文節の区切りを、かな 1 文字ずつ動かします。「、」や「。」も 1 文字に数えます。変換し直すのは、その文節と次の文節だけです。ほかの文節で選んだ候補は残ります
- 選択中の文節は、下線で区別可能です
- `Enter` は全文を確定します。`Esc` は全文を元のローマ字に戻します

## インストール

### 動作環境

**macOS 15.6 / Swift 6.2 以降**（Xcode か Command Line Tools）、**Apple シリコン** Mac (M1 〜) が必要です。

**動作確認: Apple M2 / macOS 26.7.3 (Tahoe) / Swift 6.4**

### インストール

```
./install.sh
```

1. `./install.sh` を実行します。初回は、変換用のモデル（約 74 MB）を取得して変換エンジンをビルドするため、数分かかります
2. システム設定 → キーボード → 入力ソースの「編集」→「+」→ 日本語 → `Tsubuan` を追加します（一覧に出ない時は、一度ログアウトしてください）
3. 入力メニューで `Tsubuan` に切り替えます

自動起動の登録や、アクセシビリティの許可は不要です。

### アンインストール

```
./install.sh uninstall
```

- システム設定 → キーボード → 入力ソースの「編集」→ 日本語 から、`Tsubuan` を「-」で削除してください
- `~/.config/tsubuan/config` と `~/Library/Logs/tsubuan.log`（あれば `tsubuan.log.1` も）は、uninstall で削除されません。手動で削除をお願いします

### ファイル構成

| 場所 | 説明 |
|---|---|
| `~/Library/Input Methods/Tsubuan.app` | 本体。変換エンジンと辞書も、この中にある |
| `~/Library/Application Support/Tsubuan/zenz.gguf` | 変換用のモデル（約 74 MB） |
| `~/.config/tsubuan/config` | 設定ファイル。変換キー、無変換キー、ログレベルを設定。存在する場合、インストール時上書きしない<br />**アンインストール時、削除されない** |
| `~/Library/Logs/tsubuan.log` | ログファイル。Tsubuan 起動時に 1 MB を超えていたらローテーション（1 世代のみ）<br />**アンインストール時、削除されない** |

## 設定変更

`~/.config/tsubuan/config` を編集します。次のキー入力から反映されます。指定が複数行ある場合、有効な指定のうち後ろの行が優先されます。

### 変換キーの変更

```
convert_key = ctrl+;
```

- `ctrl`、`opt`、`shift`、`cmd` と文字を `+` でつなぎます。`opt+space, ctrl+'` のように、カンマ区切りで複数設定可能です。
  - スペースは `space`、カンマは `comma` と記述します（例: `ctrl+comma`）。Shift を押して入力する記号は、`shift` と元のキーで記述します（例: US 配列の `#` は `ctrl+shift+3`）
  - `shift` だけとの組み合わせは `space` のみです
- `shift` を含まない設定は、Shift を押しながらの場合は変換が逆回りになります（`ctrl+;` なら Ctrl+Shift+;）。`shift` を含む設定に逆回りはありません

アプリや macOS が優先して使ってしまうキーもありますのでご留意ください。

#### 設定例

| 値 | 注意 |
|---|---|
| `ctrl+;` | 既定 |
| `opt+space` | 他のアプリの起動キーに割り当てていると、そちらが優先 |
| `opt+j` | 「∆」が入力できなくなる |
| `shift+space` |  |
| `cmd+space` | Spotlight や Raycast の起動キーと重なりやすい。使うなら、そちらを別のキーに変更すること。ターミナル.app では利用できない |
| `ctrl+space` | macOS の「前の入力ソースを選択」と重なる。`システム設定 → キーボード → キーボードショートカット → 入力ソース` で無効化すれば利用可能。ただし、**ターミナル.app では利用できない** |
| `ctrl+'` `ctrl+comma` `ctrl+.` `ctrl+/` | 利用可能 |
| `` ctrl+` `` | CotEditor では、メニューの「次のエディタにフォーカスを移動」と重なるため利用できない |
| `ctrl+j` | **ターミナル.app では改行になる** |

設定ファイルの記述がすべて無効の場合、`ctrl+;` になります。

### 無変換キーの変更

```
nonconvert_key = ctrl+opt+;
```

- 書き方は変換キーと同じです。Shift を押しながらの場合は逆回りになります
- 変換キーと同じキーを指定した場合、変換キーが優先されます
- 使わない場合は `none` を指定します

### ログ設定

`~/Library/Logs/tsubuan.log` にログが残りますので確認してください。

標準では、問題がありそうな時（`warn` と `error`）だけ記録しますので、ほとんど何も記録されません。うまく動かない場合は、`~/.config/tsubuan/config` を次のように書き換えて、ログを確認してください。動作確認後は `warn` に戻してください。

```
log_level = debug
```

指定した種類と、それより下の行の種類が記録されます。

| 種類 | 意味 |
|---|---|
| `[debug]` | 調査用。Tsubuan に届いた、Ctrl・Opt・Cmd を含むキー |
| `[info]` | 普段の動き。起動、変換、確定など |
| `[warn]` | うまくいっていない可能性がある（既定） |
| `[error]` | アプリから文字を読み取れない、設定ファイルに間違いがあるなど、処理できなかった |

| ログ | 意味 |
|---|---|
| `OK` | 変換できた |
| `準備中` | 辞書とモデルを読み込み中。`準備完了` が出るまで待つ |
| `対象外` | カーソルの直前がローマ字でない、または長すぎる |
| `要確認` | 変換した文字が、アプリに正しく入力されていない可能性がある。画面を見て確かめる |
| `候補の表示位置 取得できない…` | 変換中文字列の位置を取得できず、候補の一覧を表示できない |
| `キー入力を検知` | 変換キーに設定していないキー入力の検知 |
| `debug` でも何も出ない | 変換キーを押しても Tsubuan まで届いていない |

## 動作確認したアプリケーション

| アプリ | 結果 |
|---|---|
| CotEditor | OK |
| テキストエディット | OK |
| Vim | OK（ターミナル.app で確認） |
| Emacs | OK。GUI の場合は同梱の tsubuan.el を併せて利用 |
| Firefox | ほぼ OK。ただし X の入力欄では、文の先頭に書き足して変換すると、後ろの文が消える |
| Chrome | OK |
| Safari | OK |
| ターミナル.app | OK |
| WezTerm | NG。カーソル位置が取得できない |
| Raycast | OK。Auto-switch Input Source が「ABC」の場合、IME が外れるので注意 |
| Typora | OK |
| Markdown Preview | NG。カーソル直前の文字が取得できない |
| 縦式 | OK |
| Claude | OK（アプリ / ターミナル共に） |
| ChatGPT | OK（アプリ / ターミナル共に） |
| Antigravity | OK（アプリ / ターミナル共に） |
| OpenSCAD | NG。カーソル直前の文字が取得できない |
| Canva.app | OK |
| LibreOffice | NG。カーソル直前の文字が取得できない |
| SmoothCSV | OK |
| Kindle | OK |
| honto | OK |
| Kinoppy | OK |
| LINE | OK |
| Slack | OK |
| Godot | NG。カーソル位置が取得できない |
| Frescobaldi | OK |
| Simple Comic | OK |
| Steam | OK |

### Emacs

GUI で利用する場合は、Tsubuan.app をインストール後、同梱の tsubuan.el を併せてご利用ください。

`````lisp
(load "PATH/TO/tsubuan/emacs/tsubuan.el")
(global-set-key (kbd "C-;") #'tsubuan-convert)
`````

## 関連

- [azooKey](https://github.com/azooKey/azooKey): iOS / iPadOS 向けの日本語キーボードアプリ
- [azooKey-Desktop](https://github.com/azooKey/azooKey-Desktop): azooKey の macOS 版
- [AzooKeyKanaKanjiConverter](https://github.com/azooKey/AzooKeyKanaKanjiConverter): azooKey の変換エンジンとその辞書
  - [Zenzai](https://github.com/azooKey/AzooKeyKanaKanjiConverter/blob/main/Docs/zenzai.md): ローカルで動作するニューラルかな漢字変換エンジン。Tsubuan ではかな漢字変換モデル [zenz-v3.2-small](https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf) を利用。同梱せず、`install.sh` が取得します

## ライセンス

Zero-Clause BSD。このリポジトリのコード以外は、それぞれのライセンスに準拠します。「関連」のリンク先でご確認ください。
