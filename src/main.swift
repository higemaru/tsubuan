// macOS 用のモードレス日本語 IME。
// ローマ字のまま打って変換キー（既定は Ctrl+;）を押すと、カーソル直前のローマ字を日本語に変換する。

import Carbon
import Cocoa
import InputMethodKit

private let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/tsubuan.log")

/// 大きくなりすぎたログを、.1 に移す。残すのは 1 世代だけ
func rotateLog(at url: URL, limit: Int) {
    guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > limit else { return }
    let old = url.appendingPathExtension("1")
    try? FileManager.default.removeItem(at: old)
    try? FileManager.default.moveItem(at: url, to: old)
}

func log(_ message: String) { log(.info, message) }

/// 軽いものから順に並べる。設定ファイルの log_level 以上のものだけを書く
enum LogLevel: String, CaseIterable {
    case debug, info, warn, error

    /// 設定ファイルを読んだ時に変わる
    static var threshold = Settings().logLevel

    var isEnabled: Bool { Self.allCases.firstIndex(of: self)! >= Self.allCases.firstIndex(of: Self.threshold)! }
}

/// アプリ名、文字数、結果だけを書く。入力した文字の中身は書かない
func log(_ level: LogLevel, _ message: String) {
    guard level.isEnabled else { return }
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = .current
    let line = Data("\(formatter.string(from: Date())) [\(level.rawValue)] \(message)\n".utf8)
    if let handle = try? FileHandle(forWritingTo: logURL) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    } else {
        try? line.write(to: logURL)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "--selftest":
    exit(selfTest() ? 0 : 1)

case "--register":
    let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
    print(status == noErr ? "入力ソースとして登録しました" : "入力ソース登録に失敗: \(status)")
    exit(status == noErr ? 0 : 1)

case "--convert", "--nonconvert":
    // 動作確認用。例: Tsubuan --convert asitahakittoiihininaru
    Converter.shared.warmUp {
        print("モデル: \(Converter.shared.hasModel ? "あり" : "なし（辞書だけで変換）")")
        for romaji in arguments.dropFirst() {
            let began = ContinuousClock.now
            let converter = Converter.shared
            let candidates = arguments.first == "--nonconvert"
                ? converter.nonconvert(romaji).texts : converter.candidates(for: romaji, leftContext: nil).texts
            let elapsed = Int((ContinuousClock.now - began) / .milliseconds(1))
            print("\(romaji) (\(elapsed)ms) → \(candidates.joined(separator: " | "))")
        }
        exit(0)
    }
    dispatchMain()

case "--candidates":
    // emacs/tsubuan.el が使う。標準入力でカーソルの前の文章を受け取り、
    // 1 行目に置き換える文字数、2 行目から候補を出す。変換するものがなければ、何も出さずに 1 で終わる
    let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    let (romaji, context) = splitTarget(text)
    guard !romaji.isEmpty, romaji.utf16.count <= maxRomaji else { exit(1) }
    Converter.shared.warmUp {
        print(romaji.utf16.count)
        Converter.shared.candidates(for: romaji, leftContext: context).texts.forEach { print($0) }
        exit(0)
    }
    dispatchMain()

case "--clauses":
    // 動作確認用。先頭の文節から、> < で移り、+ - で伸び縮み、. で次の候補
    // 例: Tsubuan --clauses kyouhahaishaniiku '>-+.'
    Converter.shared.warmUp {
        let converted = Converter.shared.candidates(for: arguments.dropFirst().first ?? "", leftContext: nil)
        // 記号一文字などには、文節がない
        guard let clauses = converted.clauses[converted.texts[0]], !clauses.isEmpty else {
            print("文節に分けられません")
            exit(1)
        }
        var list = ClauseList(clauses, focus: 0)
        let convert: ClauseList.Convert = { Converter.shared.clauseCandidates(for: $0, left: $1, right: $2) }
        func show(_ key: Character) {
            let began = ContinuousClock.now
            var note = ""
            switch key {
            case ">": list.moveFocus(by: 1)
            case "<": list.moveFocus(by: -1)
            case "+", "-": if !list.resize(by: key == "+" ? 1 : -1, convert) { note = "（動かせない）" }
            case ".": list.moveCandidate(by: 1)
            default: break
            }
            list.loadCandidates(convert)
            let elapsed = Int((ContinuousClock.now - began) / .milliseconds(1))
            let texts = list.clauses.enumerated().map { $0 == list.focus ? "《\($1.text)》" : $1.text }
            print("\(key) \(texts.joined(separator: "｜"))\(note) (\(elapsed)ms) "
                + "\(list.focused.reading) → \(list.focused.candidates.joined(separator: " | "))")
        }
        show(" ")
        arguments.dropFirst(2).first?.forEach(show)
        exit(0)
    }
    dispatchMain()

default:
    let name = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
    guard let server = IMKServer(name: name, bundleIdentifier: Bundle.main.bundleIdentifier) else {
        log(.error, "IME を起動できません（IMKServer の作成に失敗）")
        exit(1)
    }
    // 入力の邪魔をしないよう、大きさは起動した時だけ見る
    rotateLog(at: logURL, limit: 1_000_000)
    _ = Settings.load()
    log("起動")
    let began = ContinuousClock.now
    Converter.shared.warmUp {
        let elapsed = Int((ContinuousClock.now - began) / .milliseconds(1))
        log("準備完了 \(elapsed)ms モデル\(Converter.shared.hasModel ? "あり" : "なし（辞書だけで変換）")")
    }
    withExtendedLifetime(server) { NSApplication.shared.run() }
}
