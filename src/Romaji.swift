import Cocoa

/// 一度に変換するローマ字の上限。長いほど待たされ（400 文字で約 0.7 秒）、その間は入力が止まる
let maxRomaji = 400
/// 変換の手がかりとして渡す、直前の文章の長さ
let maxContext = 40

/// 半角スペース。Web の入力欄では、末尾のスペースが U+00A0 になることがある
private let halfSpaces: Set<UInt16> = [0x20, 0xA0]

/// 末尾から、ASCII の印字文字（! から ~ まで。スペースは含まない）が続く長さを返す。
/// 末尾が半角スペースなら、その 1 個か 2 個だけを対象にする（全角スペース 1 個に変換するため）
func trailingRomajiLength(_ text: String) -> Int {
    let spaces = text.utf16.reversed().prefix(2).prefix { halfSpaces.contains($0) }.count
    return spaces > 0 ? spaces : text.utf16.reversed().prefix { (0x21...0x7E).contains($0) }.count
}

/// カーソルの前の文章を、変換するローマ字と、手がかりにする文章（同じ行の直前。行の先頭なら、直前の空でない行）に分ける
func splitTarget(_ text: String) -> (romaji: String, context: String?) {
    let split = text.utf16.count - trailingRomajiLength(text)
    let line = (text as NSString).substring(to: split).split(whereSeparator: \.isNewline).last
    return ((text as NSString).substring(from: split), line.map { String($0.suffix(maxContext)) })
}

/// 変換エンジンに渡す前の下ごしらえ
/// - 末尾や記号の前の n を「ん」にする（nihon → nihonn）
/// - 文字に続く記号を日本語の記号にする（3.14 のような数字の後ろは変えない）
func normalizeRomaji(_ romaji: String) -> String {
    let symbols: [Character: Character] = ["-": "ー", ",": "、", ".": "。", "!": "！", "?": "？"]
    let brackets: [Character: Character] = ["[": "「", "]": "」"]
    var out: [Character] = []

    // n が奇数個で終わっていたら、一つ足して「ん」を確定させる
    func closeN() {
        if out.reversed().prefix(while: { $0 == "n" }).count % 2 == 1 { out.append("n") }
    }

    for c in romaji {
        if c.isLetter {
            out.append(c)
            continue
        }
        let afterN = out.last == "n"
        closeN()
        if c == "'", afterN { continue } // kin'en → きんえん
        let afterKana = out.last.map { $0.isLetter || "ー！？」".contains($0) } ?? false
        out.append(brackets[c] ?? (afterKana ? symbols[c] : nil) ?? c)
    }
    closeN()
    return String(out)
}

/// エンジンの候補の後ろに、plain（ひらがな、カタカナ、元のローマ字）を足す
/// - かなだけの候補は、第一候補でない限り、漢字の候補より後ろに回す
/// - plainLast なら、第一候補でも後ろに回す（逆回りが、必ずカタカナ、ひらがなの順になるように）
func arrangeCandidates(_ texts: [String], plain: [String], limit: Int, plainLast: Bool) -> [String] {
    let first = plainLast ? [] : Array(texts.prefix(1))
    var seen = Set<String>()
    let head = (first + texts.filter { !plain.contains($0) }).filter { seen.insert($0).inserted }.prefix(limit)
    return head + plain.filter { seen.insert($0).inserted }
}

/// 半角の英数字と記号を、全角にする
func fullWidth(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.map {
        (0x21...0x7E).contains($0.value) ? UnicodeScalar($0.value + 0xFEE0)! : $0
    }))
}

/// 無変換の候補。ひらがな、カタカナ、全角、元のローマ字の順。
/// かなにならないもの（NHK など）は、全角から始まる
func nonconvertCandidates(hiragana: String, katakana: String, romaji: String) -> [String] {
    var seen: Set = [romaji]
    return [hiragana, katakana, fullWidth(romaji)].filter { seen.insert($0).inserted } + [romaji]
}

/// 半角スペースを変換する時の候補。1 個でも 2 個でも、全角 1 個にする。変換でも無変換でも同じ
func spaceCandidates(_ text: String) -> [String]? {
    guard (1...2).contains(text.utf16.count), text.utf16.allSatisfy(halfSpaces.contains) else { return nil }
    return ["\u{3000}", String(repeating: " ", count: text.utf16.count)]
}

/// 記号一文字だけを変換する時の候補。前にかながないと、普通の変換では日本語の記号にならないため
/// - 決めた候補の後ろに、エンジンの候補（絵文字など）を足す
/// - plainLast なら、打った記号を最後に回す（逆回りは、最後が元の文字だとみなして始まる）
func symbolCandidates(_ symbol: String, others: [String], plainLast: Bool) -> [String]? {
    let table = [
        ".": ["。", "・", "…", "．", "."], ",": ["、", "，", ","], "/": ["・", "／", "/"],
        "-": ["ー", "－", "-"], "~": ["〜", "~"], "!": ["！", "!"], "?": ["？", "?"],
    ]
    guard let fixed = table[symbol] else { return nil }
    var seen = Set<String>()
    let all = (fixed + others).filter { seen.insert($0).inserted }
    return plainLast ? all.filter { $0 != symbol } + [symbol] : all
}

/// 記号だけを変換する時、全角の候補がなければ 2 番目に足す。エンジンは {} や <> の全角を返さないため
/// 逆回りの時は、最後にある元の文字の手前に入れる
func addingFullWidth(_ texts: [String], for romaji: String, plainLast: Bool) -> [String] {
    let scalars = romaji.unicodeScalars
    guard !texts.isEmpty, !scalars.isEmpty,
          scalars.allSatisfy({ (0x21...0x7E).contains($0.value) && !$0.properties.isAlphabetic && $0.properties.numericType == nil })
    else { return texts }
    let full = fullWidth(romaji)
    guard !texts.contains(full) else { return texts }
    var result = texts
    result.insert(full, at: plainLast ? texts.count - 1 : 1)
    return result
}

func selfTest() -> Bool {
    let lengths: [(String, Int)] = [
        ("asita", 5), ("今日はasita", 5), ("foo bar", 3), ("a\nkyou", 4),
        ("sa-ba-,", 7), ("日本語", 0), ("asita ", 1), ("", 0), ("😀abc", 3),
        ("今日は  ", 2), ("今日は   ", 2), ("❯\u{A0}  ", 2), ("a \n  ", 2), ("  asita", 5), ("今日は\u{A0}", 1), ("今日は\u{3000}", 0), ("a\n", 0),
    ]
    // カーソルの前の文章、変換するローマ字、手がかり
    let targets: [(String, String, String?)] = [
        ("asita", "asita", nil), ("今日はasita", "asita", "今日は"), ("一行目\n😀二行目 kyou", "kyou", "😀二行目 "),
        ("今日は", "", "今日は"), ("今日は ", " ", "今日は"), ("今日は  ", "  ", "今日は"), (String(repeating: "あ", count: 50) + "a", "a", String(repeating: "あ", count: 40)),
    ]
    let failedTargets = targets.filter { splitTarget($0.0) != ($0.1, $0.2) }.map { "\($0)" }
    let romaji: [(String, String)] = [
        ("asita", "asita"), ("nihon", "nihonn"), ("nihonn", "nihonn"), ("hon.", "honn。"),
        ("sa-ba-,", "saーbaー、"), ("kin'en", "kinnenn"),("3.14", "3.14"), ("[hai]", "「hai」"),
        ("minna", "minna"), ("-1", "-1"),
    ]
    let failedLengths = lengths.filter { trailingRomajiLength($0.0) != $0.1 }.map { "\($0)" }
    let failedRomaji = romaji.filter { normalizeRomaji($0.0) != $0.1 }.map { "\($0) → \(normalizeRomaji($0.0))" }
    // 設定ファイルの中身、変換キー、問題の数
    let settings: [(String, Set<String>, Int)] = [
        ("", ["ctrl+;"], 0), ("convert_key = cmd+space\n", ["cmd+space"], 0),
        ("# メモ\nconvert_key=Shift+Space, ctrl+space # 比較中", ["shift+space", "ctrl+space"], 0),
        ("convert_key = ctrl+', ctrl+comma\nlog_level = debug", ["ctrl+'", "ctrl+comma"], 0),
        ("log_level = on", ["ctrl+;"], 1),
        ("convert_key = f13", ["ctrl+;"], 1), ("convert_key = shift+space, f13", ["shift+space"], 1),
        ("convert_key =", ["ctrl+;"], 1), ("key = shift+space", ["ctrl+;"], 1),
        ("convert_key = shift+j", ["ctrl+;"], 1), ("nonconvert_key = none", ["ctrl+;"], 0), ("nonconvert_key = f13", ["ctrl+;"], 1), ("convert_key = space", ["ctrl+;"], 1),
    ]
    let failedSettings = settings.filter {
        let result = Settings.parse($0.0)
        return Set(result.convertKeys.map(\.name)) != $0.1 || result.problems.count != $0.2
    }.map { "\($0.0) → \(Settings.parse($0.0))" }
    // 押したキーと、設定ファイルでの書き方が対応するか
    let keys: [(NSEvent.ModifierFlags, String, String)] = [
        (.option, " ", "opt+space"), (.option, "j", "opt+j"), ([.option, .capsLock], "J", "opt+j"),
        (.control, "'", "ctrl+'"), (.control, ",", "ctrl+comma"), ([.control, .shift], ";", "shift+ctrl+;"),
    ]
    let failedKeys = keys.filter {
        KeyCombo(modifiers: $0.0, character: $0.1) != KeyCombo(name: $0.2)
    }.map { "\($0)" }
    // 設定した変換キー、押したキー、その働き
    let nonconvert = ConvertAction(step: 1, isNonconvert: true)
    let steps: [(String, String, ConvertAction?)] = [
        ("ctrl+;", "ctrl+;", .init(step: 1)), ("ctrl+;", "ctrl+shift+;", .init(step: -1)),
        ("opt+space", "opt+shift+space", .init(step: -1)), ("ctrl+;, ctrl+shift+;", "ctrl+shift+;", .init(step: 1)),
        ("ctrl+shift+;", "ctrl+;", nil), ("shift+space", "shift+space", .init(step: 1)), ("ctrl+;", "opt+shift+;", nil),
        ("ctrl+;", "ctrl+opt+;", nonconvert), ("ctrl+;", "ctrl+opt+shift+;", .init(step: -1, isNonconvert: true)),
        ("ctrl+opt+;", "ctrl+opt+;", .init(step: 1)), ("ctrl+;\nnonconvert_key = ctrl+shift+;", "ctrl+shift+;", nonconvert),
        ("ctrl+;\nnonconvert_key = opt+j, ctrl+/", "ctrl+/", nonconvert), ("ctrl+;\nnonconvert_key = opt+j", "ctrl+opt+;", nil),
        ("ctrl+;\nnonconvert_key = none", "ctrl+opt+;", nil), ("ctrl+;\nnonconvert_key = f13", "ctrl+opt+;", nonconvert),
    ]
    let failedSteps = steps.filter {
        Settings.parse("convert_key = \($0.0)").action(for: KeyCombo(name: $0.1)!) != $0.2
    }.map { "\($0)" }
    // ひらがな、カタカナ、打った文字、無変換の候補
    let plains: [(String, String, String, [String])] = [
        ("やま", "ヤマ", "yama", ["やま", "ヤマ", "ｙａｍａ", "yama"]), ("NHK", "NHK", "NHK", ["ＮＨＫ", "NHK"]),
        ("ー", "ー", "-", ["ー", "－", "-"]), ("3.14", "3.14", "3.14", ["３．１４", "3.14"]),
    ]
    let failedPlains = plains.filter {
        nonconvertCandidates(hiragana: $0.0, katakana: $0.1, romaji: $0.2) != $0.3
    }.map { "\($0)" }
    // エンジンの候補、plain、plainLast、並べた結果
    let kana = ["てれび", "テレビ", "terebi"]
    let arranged: [([String], [String], Bool, [String])] = [
        (["テレビ", "照れ日", "てれび"], kana, false, ["テレビ", "照れ日", "てれび", "terebi"]),
        (["テレビ", "照れ日", "てれび"], kana, true, ["照れ日", "てれび", "テレビ", "terebi"]),
        (["照れ日", "照れ日", "照れ火", "照れ美"], kana, false, ["照れ日", "照れ火", "てれび", "テレビ", "terebi"]),
        ([], kana, true, kana), (["3"], ["3", "3", "3"], true, ["3"]),
    ]
    let failedArranged = arranged.filter {
        arrangeCandidates($0.0, plain: $0.1, limit: 2, plainLast: $0.2) != $0.3
    }.map { "\($0)" }
    // 一覧が出ている間のキー（キーの番号、修飾キーと文字）
    let actions: [(UInt16, NSEvent.ModifierFlags, String, CandidateAction?)] = [
        (126, [], "\u{F700}", .previous), (125, [], "\u{F701}", .next), (36, [], "\r", .commit), (76, [], "\u{3}", .commit),
        (53, [], "\u{1B}", .cancel), (46, .control, "m", .commit), (38, .control, "j", .commit),
        (45, .control, "n", .next), (35, .control, "p", .previous),
        (123, [], "\u{F702}", .left), (124, [], "\u{F703}", .right),
        (123, .shift, "\u{F702}", .shrink), (124, .shift, "\u{F703}", .extend), (126, .shift, "\u{F700}", nil),
        (123, .option, "\u{F702}", nil), (18, [], "1", nil), (36, .shift, "\r", nil), (38, [], "j", nil), (125, .command, "\u{F701}", nil),
    ]
    let failedActions = actions.filter {
        CandidateAction(keyCode: $0.0, key: KeyCombo(modifiers: $0.1, character: $0.2)) != $0.3
    }.map { "\($0)" }
    // 一覧の位置。下、入りきらず上、右端、左の画面
    let size = NSSize(width: 100, height: 200)
    let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
    let origins: [(NSRect, NSRect, NSPoint)] = [
        (NSRect(x: 50, y: 500, width: 10, height: 20), screen, NSPoint(x: 50, y: 296)),
        (NSRect(x: 50, y: 100, width: 10, height: 20), screen, NSPoint(x: 50, y: 124)),
        (NSRect(x: 980, y: 500, width: 10, height: 20), screen, NSPoint(x: 900, y: 296)),
        (NSRect(x: -500, y: 500, width: 0, height: 20), screen.offsetBy(dx: -1000, dy: 0), NSPoint(x: -500, y: 296)),
    ]
    let failedOrigins = origins.filter {
        candidateWindowOrigin(anchor: $0.0, size: size, screen: $0.1) != $0.2
    }.map { "\($0)" }
    // 一覧で隠さない範囲。同じ行、折り返し、片方だけ
    let line = NSRect(x: 221, y: 465, width: 1, height: 19)
    let first = NSRect(x: 200, y: 484, width: 7, height: 19)
    let anchors: [(NSRect?, NSRect?, NSRect?)] = [
        (first, line, NSRect(x: 200, y: 465, width: 1, height: 19)),
        (first.offsetBy(dx: 0, dy: 19), line, line), (nil, line, line), (nil, nil, nil),
        (first, nil, NSRect(x: 200, y: 465, width: 7, height: 38)),
    ]
    let failedAnchors = anchors.filter { candidateAnchor(first: $0.0, line: $0.1) != $0.2 }.map { "\($0)" }
    // 打った文字、エンジンの候補、逆回りか、並び
    let symbols: [(String, [String], Bool, [String]?)] = [
        (".", [".", "．"], false, ["。", "・", "…", "．", "."]), ("/", [], false, ["・", "／", "/"]),
        ("!", ["!", "！", "❗️", "!", "❗️"], false, ["！", "!", "❗️"]), ("!", ["!", "！", "❗️"], true, ["！", "❗️", "!"]),
        ("[", ["「"], false, nil), ("a.", [], false, nil), ("..", [], false, nil),
    ]
    let failedSymbols = symbols.filter { symbolCandidates($0.0, others: $0.1, plainLast: $0.2) != $0.3 }.map { "\($0)" }
    let spaces: [(String, [String]?)] = [(" ", ["\u{3000}", " "]), ("\u{A0}", ["\u{3000}", " "]), ("  ", ["\u{3000}", "  "]), ("   ", nil), (" a", nil), ("", nil)]
    let failedSpaces = spaces.filter { spaceCandidates($0.0) != $0.1 }.map { "スペース: \($0)" }
    // 元の候補、打った文字、逆回りか、全角を足した並び
    let widths: [([String], String, Bool, [String])] = [
        (["{}", "()"], "{}", false, ["{}", "｛｝", "()"]), (["()", "{}"], "{}", true, ["()", "｛｝", "{}"]),
        (["!?"], "!?", false, ["!?", "！？"]), (["!?"], "!?", true, ["！？", "!?"]),
        (["「」", "［］", "[]"], "[]", false, ["「」", "［］", "[]"]),
        (["3.14"], "3.14", false, ["3.14"]), (["a/b"], "a/b", false, ["a/b"]), (["12"], "12", false, ["12"]),
    ]
    let failedWidths = widths.filter { addingFullWidth($0.0, for: $0.1, plainLast: $0.2) != $0.3 }.map { "\($0)" }
    // 候補と、付く目印
    let notes: [([String], [String?])] = [
        (["。", "．", "."], [nil, "全角", "半角"]), (["ー", "－", "-"], ["長音", "全角", "半角"]),
        (["()", "（）", "「」"], ["半角", "全角", nil]), (["３.14", "3.14"], [nil, nil]), (["\u{3000}", " "], ["全角", "半角"]), (["\u{3000}", "  "], ["全角", "半角"]),
        (["山崎", "山﨑", "山咲"], [nil, "異体", nil]), (["渡辺", "渡邊", "渡邉"], [nil, "異体", "異体"]), (["髙橋"], [nil]),
        (["〜", "~"], [nil, nil]), (["．", "。"], [nil, nil]), (["明日", "あした", "asita"], [nil, nil, nil]),
    ]
    let failedNotes = notes.filter { candidateNotes($0.0) != $0.1 }.map { "\($0)" }
    let failedClauses = clauseTests()
    let logs = logTests()
    let failed = failedLengths + failedTargets + failedRomaji + failedSettings + failedKeys + failedSteps + failedArranged
        + failedActions + failedOrigins + failedAnchors + failedClauses.failed + logs.failed + failedSymbols + failedNotes + failedWidths + failedPlains + failedSpaces
    // 一つの長い足し算にすると、型の推論が終わらず、ビルドが失敗する
    let counts: [Int] = [
        lengths.count, targets.count, romaji.count, settings.count, keys.count, steps.count, arranged.count,
        actions.count, origins.count, anchors.count, failedClauses.count, logs.count, symbols.count, notes.count,
        widths.count, plains.count, spaces.count,
    ]
    let count = counts.reduce(0, +)
    print(failed.isEmpty ? "selftest OK (\(count))" : "selftest NG: \(failed)")
    return failed.isEmpty
}

/// ログの入れ替えと、書く種類。上限までは触らず、超えたら .1 に移し、前の .1 は上書きする
private func logTests() -> (failed: [String], count: Int) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tsubuan-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("test.log")
    let old = url.appendingPathExtension("1")
    func run(_ text: String) -> [String?] {
        try? text.write(to: url, atomically: true, encoding: .utf8)
        rotateLog(at: URL(fileURLWithPath: url.path), limit: 3)
        return [url, old].map { try? String(contentsOf: $0, encoding: .utf8) }
    }
    func enabled(_ config: String) -> [LogLevel] {
        let before = LogLevel.threshold
        defer { LogLevel.threshold = before }
        LogLevel.threshold = Settings.parse(config).logLevel
        return LogLevel.allCases.filter(\.isEnabled)
    }
    let checks = [
        ("既定は warn 以上", enabled("") == [.warn, .error]),
        ("debug は全部", enabled("log_level = debug") == LogLevel.allCases),
        ("info", enabled("log_level = Info") == [.info, .warn, .error]),
        ("error だけ", enabled("log_level = error") == [.error]),
        ("上限まで", run("abc") == ["abc", nil]),
        ("超えたら移す", run("abcd") == [nil, "abcd"]),
        ("前の .1 は上書き", run("efgh") == [nil, "efgh"]),
    ]
    return (checks.filter { !$0.1 }.map { "ログ: \($0.0)" }, checks.count)
}

/// 文節の操作。変換の代わりに、手がかりと読みをそのまま並べて返し、何が渡ったかを見る
private func clauseTests() -> (failed: [String], count: Int) {
    let convert: ClauseList.Convert = { ["[\($1)|\($0)|\($2)]", $0] }
    let start = makeClauses([("今日", 3), ("サーバー", 4), ("へ", 1)], reading: "きょうさーばーへ")
    func run(_ focus: Int, _ body: (inout ClauseList) -> Void) -> ClauseList {
        var list = ClauseList(start, focus: focus)
        body(&list)
        return list
    }
    func readings(_ list: ClauseList) -> String { list.clauses.map(\.reading).joined(separator: "/") }
    let shrunk = run(0) { _ = $0.resize(by: -1, convert) }
    let loaded = run(1) { $0.loadCandidates(convert) }
    let checks: [(String, Bool)] = [
        ("読みの切り出し", start.map(\.reading) == ["きょう", "さーばー", "へ"]),
        ("文字数が合わない", makeClauses([("今日", 2)], reading: "きょう") == [Clause(reading: "きょう", text: "今日")]),
        ("候補がない", makeClauses([], reading: "あ") == [Clause(reading: "あ", text: "あ")]),
        ("端から反対側へ", run(2) { $0.moveFocus(by: 1) }.focus == 0 && run(0) { $0.moveFocus(by: -1) }.focus == 2),
        ("文節の位置", run(2) { _ in }.focusOffset == 6),
        ("候補を用意しても表記は同じ", loaded.text == "今日サーバーへ" && loaded.focused.index == 0),
        ("候補に渡す前後の文", loaded.focused.candidates == ["サーバー", "[今日|さーばー|へ]", "さーばー"]),
        ("候補を戻ると最後へ", run(1) { $0.loadCandidates(convert); $0.moveCandidate(by: -1) }.text == "今日さーばーへ"),
        ("縮める", readings(shrunk) == "きょ/うさーばー/へ" && shrunk.clauses[2].text == "へ"),
        ("縮めた時に渡す前後の文", shrunk.clauses[0].text == "[|きょ|うさーばーへ]"
            && shrunk.clauses[1].text == "[[|きょ|うさーばーへ]|うさーばー|へ]"),
        ("伸ばす", readings(run(0) { _ = $0.resize(by: 1, convert) }) == "きょうさ/ーばー/へ"),
        ("伸ばして次がなくなる", readings(run(1) { _ = $0.resize(by: 1, convert) }) == "きょう/さーばーへ"),
        ("末尾は伸ばせない", readings(run(2) { if $0.resize(by: 1, convert) { $0.moveFocus(by: 1) } }) == "きょう/さーばー/へ"),
        ("1 文字は縮められない", { var l = ClauseList(start, focus: 2); return !l.resize(by: -1, convert) }()),
        ("末尾を縮めると増える", readings(run(1) {
            _ = $0.resize(by: 1, convert); _ = $0.resize(by: -1, convert)
        }) == "きょう/さーばー/へ"),
    ]
    return (checks.filter { !$0.1 }.map { "文節: \($0.0)" }, checks.count)
}
