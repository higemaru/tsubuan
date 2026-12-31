import Cocoa

/// 修飾キーと文字の組み合わせ。設定ファイルには `opt+space` や `ctrl+'` のように書く
struct KeyCombo: Hashable {
    private static let modifierNames: [(name: String, flag: NSEvent.ModifierFlags)] = [
        ("ctrl", .control), ("opt", .option), ("shift", .shift), ("cmd", .command),
    ]
    /// そのまま書くと、区切りやコメントと紛れる文字
    private static let characterNames = ["space": " ", "comma": ",", "plus": "+", "hash": "#"]

    let modifiers: UInt
    /// 修飾キーを除いた文字。キーの位置ではなく文字で見るので、配列が違っても J は J になる
    let character: String

    init(modifiers: NSEvent.ModifierFlags, character: String) {
        self.modifiers = modifiers.intersection([.control, .command, .option, .shift]).rawValue
        self.character = character.lowercased()
    }

    init(event: NSEvent) {
        self.init(modifiers: event.modifierFlags, character: event.characters(byApplyingModifiers: []) ?? "")
    }

    init?(name: String) {
        var parts = name.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.popLast(), !parts.isEmpty else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts {
            guard let flag = Self.modifierNames.first(where: { $0.name == part })?.flag else { return nil }
            flags.insert(flag)
        }
        guard let character = Self.characterNames[last] ?? (last.count == 1 ? last : nil) else { return nil }
        // Shift だけとの組み合わせは、スペース以外だと大文字や記号が打てなくなる
        if flags == .shift, character != " " { return nil }
        self.init(modifiers: flags, character: character)
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var name: String {
        let key = Self.characterNames.first { $0.value == character }?.key ?? character
        return (Self.modifierNames.filter { flags.contains($0.flag) }.map(\.name) + [key]).joined(separator: "+")
    }
}

/// 押したキーの働き。step は候補を送る向き（1 か -1）
struct ConvertAction: Equatable {
    var step: Int
    /// 無変換。漢字にせず、かなと全角だけを候補にする
    var isNonconvert = false
}

struct Settings {
    var convertKeys: Set<KeyCombo> = [KeyCombo(modifiers: .control, character: ";")]
    /// 空なら、無変換は使わない
    var nonconvertKeys: Set<KeyCombo> = [KeyCombo(modifiers: [.control, .option], character: ";")]
    var logLevel = LogLevel.warn
    /// 読めなかった行や値。ログに出す
    var problems: [String] = []

    /// 変換キーと無変換キーの働き。Shift を足すと逆回り。どれでもなければ nil
    /// 設定が重なったら、設定に書いてあるキーを逆回りより優先し、その中では変換を優先する
    func action(for key: KeyCombo) -> ConvertAction? {
        func find(_ key: KeyCombo, step: Int) -> ConvertAction? {
            if convertKeys.contains(key) { return ConvertAction(step: step) }
            return nonconvertKeys.contains(key) ? ConvertAction(step: step, isNonconvert: true) : nil
        }
        if let action = find(key, step: 1) { return action }
        guard key.flags.contains(.shift) else { return nil }
        return find(KeyCombo(modifiers: key.flags.subtracting(.shift), character: key.character), step: -1)
    }

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/tsubuan/config")

    private static var lastProblems: [String] = []

    /// 毎回読み直すので、ファイルを書き換えたら次のキー入力から効く。ファイルがなければ既定値
    static func load() -> Settings {
        let settings = (try? String(contentsOf: url, encoding: .utf8)).map(parse) ?? Settings()
        LogLevel.threshold = settings.logLevel
        if settings.problems != lastProblems {
            lastProblems = settings.problems
            settings.problems.forEach { log(.error, "設定ファイル: \($0)") }
        }
        return settings
    }

    static func parse(_ text: String) -> Settings {
        var settings = Settings()
        for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let body = line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty { continue }
            let pair = body.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            switch (pair.first, pair.count) {
            case ("nonconvert_key", 2) where pair[1].lowercased() == "none":
                settings.nonconvertKeys = []
            case ("convert_key", 2), ("nonconvert_key", 2):
                let names = pair[1].split(separator: ",").map(String.init)
                let keys = names.compactMap(KeyCombo.init(name:))
                if keys.count != names.count || keys.isEmpty {
                    settings.problems.append("L\(number + 1): 利用できないキーが指定されています")
                }
                // 全部読めない時は、変換できなくならないように既定値のままにする
                if keys.isEmpty { continue }
                if pair[0] == "convert_key" {
                    settings.convertKeys = Set(keys)
                } else {
                    settings.nonconvertKeys = Set(keys)
                }
            case ("log_level", 2):
                if let level = LogLevel(rawValue: pair[1].lowercased()) {
                    settings.logLevel = level
                } else {
                    settings.problems.append("L\(number + 1): log_level には debug、info、warn、error のどれかを指定してください")
                }
            default:
                settings.problems.append("L\(number + 1): 不正な項目があります")
            }
        }
        return settings
    }
}
