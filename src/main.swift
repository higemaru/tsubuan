// モードレス IME の試作。
// ローマ字のまま打って変換キー（既定は Ctrl+;）を押すと、カーソル直前のローマ字を日本語に変換する。

import Carbon
import Cocoa
import InputMethodKit

/// アプリ名、文字数、結果だけを書く。入力した文字の中身は書かない
func log(_ message: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/tsubuan.log")
    let line = Data("\(ISO8601DateFormatter().string(from: Date())) \(message)\n".utf8)
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    } else {
        try? line.write(to: url)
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

case "--convert":
    // 動作確認用。例: Tsubuan --convert asitahakittoiihininaru
    Converter.shared.warmUp {
        print("モデル: \(Converter.shared.hasModel ? "あり" : "なし（辞書だけで変換）")")
        for romaji in arguments.dropFirst() {
            let began = ContinuousClock.now
            let candidates = Converter.shared.candidates(for: romaji, leftContext: nil).texts
            let elapsed = Int((ContinuousClock.now - began) / .milliseconds(1))
            print("\(romaji) (\(elapsed)ms) → \(candidates.joined(separator: " | "))")
        }
        exit(0)
    }
    dispatchMain()

case "--clauses":
    // 動作確認用。先頭の文節から、> < で移り、+ - で伸び縮み、. で次の候補
    // 例: Tsubuan --clauses kyouhahaishaniiku '>-+.'
    Converter.shared.warmUp {
        let converted = Converter.shared.candidates(for: arguments.dropFirst().first ?? "", leftContext: nil)
        var list = ClauseList(converted.clauses[converted.texts[0]] ?? [], focus: 0)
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
        log("IMKServer を作れない")
        exit(1)
    }
    log("起動")
    let began = ContinuousClock.now
    Converter.shared.warmUp {
        let elapsed = Int((ContinuousClock.now - began) / .milliseconds(1))
        log("準備完了 \(elapsed)ms モデル\(Converter.shared.hasModel ? "あり" : "なし（辞書だけで変換）")")
    }
    withExtendedLifetime(server) { NSApplication.shared.run() }
}
