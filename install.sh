#!/bin/bash
# 使い方: ./install.sh            ビルドして ~/Library/Input Methods に設置
#         ./install.sh build      ビルドだけ
#         ./install.sh uninstall  削除
set -euo pipefail
cd "$(dirname "$0")"

NAME=Tsubuan
BUILD_DIR="${BUILD_DIR:-$PWD/build}"
APP="$BUILD_DIR/$NAME.app"
DEST_DIR="$HOME/Library/Input Methods"
DEST="$DEST_DIR/$NAME.app"

# 変換用のモデル Zenzai（約 74 MB、CC BY-SA 4.0）。大きいのでリポジトリには入れない
MODEL_DIR="$HOME/Library/Application Support/$NAME"
MODEL="$MODEL_DIR/zenz.gguf"
MODEL_URL="https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf/resolve/main/ggml-model-Q5_K_M.gguf"
MODEL_SHA256=29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673

CONFIG="$HOME/.config/tsubuan/config"
LOG="$HOME/Library/Logs/tsubuan.log"

# 設定ファイルがなければ、既定の内容で作る。あれば触らない
write_config() {
    if [ -e "$CONFIG" ]; then return; fi
    mkdir -p "$(dirname "$CONFIG")"
    cat > "$CONFIG" <<'EOF'
# 書き換えたら、次のキー入力から有効

# 変換キー。ctrl / opt / shift / cmd と文字を + でつなぐ。カンマ区切りで複数設定可能
# カンマは comma。Shift で入力する記号は、shift と元のキーで記述する。例えば Ctrl+# は ctrl+shift+3
# 2 キーのコンビネーションで Shift が使えるのは shift+space のみ
# 例: ctrl+;, opt+space, opt+j, ctrl+comma, ctrl+shift+3
convert_key = ctrl+;

# 無変換キー。漢字にせず、ひらがな、カタカナ、全角にする。書き方は変換キーと同じ。使わない時は none
nonconvert_key = ctrl+opt+;

# ログ（~/Library/Logs/tsubuan.log）に残す種類。debug / info / warn / error のいずれかを指定
# 指定したものと、それより重要な事象が記録される。うまく動かない時は、debug にして調べる
log_level = warn
EOF
    echo "設定ファイルを作成しました: $CONFIG"
}

stop_ime() { pkill -x "$NAME" 2>/dev/null || true; }

# 使っている IME を止めると、macOS がすぐ起動し直す。コピーの途中で起動すると、部品が足りずに落ちる。
# 別の場所で全部そろえてから、名前の変更で一度に入れ替え、最後に止める
replace_app() {
    local work
    mkdir -p "$DEST_DIR" "$MODEL_DIR"
    work="$(mktemp -d "$MODEL_DIR/install.XXXXXX")"
    cp -R "$APP" "$work/new.app"
    if [ -e "$DEST" ]; then mv "$DEST" "$work/old.app"; fi
    mv "$work/new.app" "$DEST"
    stop_ime
    rm -rf "$work"
}

check_model() { echo "$MODEL_SHA256  $1" | shasum -a 256 -c - >/dev/null 2>&1; }

fetch_model() {
    if [ -f "$MODEL" ] && check_model "$MODEL"; then return; fi
    echo "変換用のモデルを取得します（約 74 MB）"
    mkdir -p "$MODEL_DIR"
    if ! curl -fL --progress-bar -o "$MODEL.part" "$MODEL_URL"; then
        rm -f "$MODEL.part"
        echo "モデル取得に失敗しました。ネットワークを確かめて、もう一度実行してください" >&2
        exit 1
    fi
    if ! check_model "$MODEL.part"; then
        rm -f "$MODEL.part"
        echo "モデルのハッシュ値が合わないため、中止します" >&2
        exit 1
    fi
    mv "$MODEL.part" "$MODEL"
}

build() {
    echo "ビルド中……（初回は数分かかります）"
    local args=(-c release --scratch-path "$BUILD_DIR/swift" -Xcxx -xobjective-c++)
    swift build "${args[@]}"
    local bin
    bin="$(swift build "${args[@]}" --show-bin-path)"

    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
    cp src/Info.plist "$APP/Contents/Info.plist"
    cp assets/icon.tiff "$APP/Contents/Resources/"
    cp "$bin/$NAME" "$APP/Contents/MacOS/"
    cp -R "$bin"/*.bundle "$APP/Contents/Resources/"
    cp -R "$bin/ZenzBackend.framework" "$APP/Contents/Frameworks/"
    codesign --force --sign - "$APP/Contents/Frameworks/ZenzBackend.framework"
    codesign --force --sign - "$APP"
    "$APP/Contents/MacOS/$NAME" --selftest
}

case "${1:-install}" in
build)
    build
    ;;
install)
    fetch_model
    build
    write_config
    replace_app
    "$DEST/Contents/MacOS/$NAME" --register
    # モデルの初回の読み込みは時間がかかるので、ここで済ませておく
    echo "変換テスト中……（初回は 10 秒以上かかることがあります）"
    "$DEST/Contents/MacOS/$NAME" --convert asitahakittoiihininaru 2>/dev/null
    echo "インストール完了: $DEST"
    echo "初回は、システム設定 → キーボード → 入力ソースの「編集」→「+」→ 日本語 で $NAME を追加してください"
    echo "一覧に出ない時は、一度ログアウトしてください"
    echo ""
    echo "使い方: ローマ字入力後、変換キー（既定は Ctrl+;）で変換します"
    ;;
uninstall)
    # 先に止めると、消している途中で macOS が起動し直す
    rm -rf "$DEST" "$MODEL_DIR"
    stop_ime
    echo "削除しました"
    echo "システム設定 → キーボード → 入力ソースの「編集」→ 日本語 から $NAME を「-」で削除してください"
    if [ -e "$CONFIG" ]; then echo "設定ファイルが残っています: $CONFIG"; fi
    for log in "$LOG" "$LOG.1"; do
        if [ -e "$log" ]; then echo "ログが残っています: $log"; fi
    done
    ;;
*)
    echo "使い方: $0 [install|build|uninstall]" >&2
    exit 1
    ;;
esac
