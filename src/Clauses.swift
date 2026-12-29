/// 文節。読みと、いま選んでいる表記を持つ
struct Clause: Equatable {
    /// ひらがな。伸び縮みは、この文字数で数える
    var reading: String
    var text: String
    /// 選ばれるまでは空
    var candidates: [String] = []
    var index = 0
}

/// 文節の並び。区切りはエンジンに指定できないので、ここで持ち、文節ごとに変換し直す
struct ClauseList: Equatable {
    /// 読みと、前後の文章から、候補をよい順に返す
    typealias Convert = (_ reading: String, _ left: String, _ right: String) -> [String]

    private(set) var clauses: [Clause]
    private(set) var focus: Int

    /// clauses は空でないこと
    init(_ clauses: [Clause], focus: Int) {
        self.clauses = clauses
        self.focus = focus
    }

    var text: String { clauses.map(\.text).joined() }
    var focused: Clause { clauses[focus] }
    /// 選んでいる文節の先頭が、全体の何文字目か（UTF-16 単位）
    var focusOffset: Int { clauses[..<focus].map(\.text.utf16.count).reduce(0, +) }

    /// 隣の文節を選ぶ。端まで来たら反対側へ回る
    mutating func moveFocus(by step: Int) {
        focus = (focus + step + clauses.count) % clauses.count
    }

    /// 選んでいる文節の候補を用意する。いまの表記は変えない
    mutating func loadCandidates(_ convert: Convert) {
        guard focused.candidates.isEmpty else { return }
        var candidates = convert(focused.reading, joinedText(..<focus), joinedText((focus + 1)...))
        if !candidates.contains(focused.text) { candidates.insert(focused.text, at: 0) }
        clauses[focus].index = candidates.firstIndex(of: focused.text) ?? 0
        clauses[focus].candidates = candidates
    }

    /// 選んでいる文節を、隣の候補に替える
    mutating func moveCandidate(by step: Int) {
        let count = focused.candidates.count
        guard count > 0 else { return }
        clauses[focus].index = (focused.index + step + count) % count
        clauses[focus].text = focused.candidates[focused.index]
    }

    /// 選んでいる文節を、かな 1 文字ぶん伸ばす（1）か縮める（-1）。この文節と次の文節だけを変換し直す。
    /// これ以上動かせなければ false
    mutating func resize(by step: Int, _ convert: Convert) -> Bool {
        let next = focus + 1
        var reading = focused.reading
        var nextReading = next < clauses.count ? clauses[next].reading : ""
        if step > 0 {
            guard !nextReading.isEmpty else { return false }
            reading.append(nextReading.removeFirst())
        } else {
            guard reading.count > 1 else { return false }
            nextReading.insert(reading.removeLast(), at: nextReading.startIndex)
        }
        let rest = next + 1 < clauses.count ? joinedText((next + 1)...) : ""
        // 次の文節はまだ変換し直していないので、読みのまま手がかりにする
        let left = joinedText(..<focus)
        clauses[focus] = converted(reading, left, nextReading + rest, convert)
        let changed = nextReading.isEmpty ? [] : [converted(nextReading, left + focused.text, rest, convert)]
        clauses.replaceSubrange(next..<min(next + 1, clauses.count), with: changed)
        return true
    }

    private func converted(_ reading: String, _ left: String, _ right: String, _ convert: Convert) -> Clause {
        let candidates = convert(reading, left, right)
        return Clause(reading: reading, text: candidates.first ?? reading, candidates: candidates)
    }

    private func joinedText(_ range: some RangeExpression<Int>) -> String {
        clauses[range].map(\.text).joined()
    }
}

/// 表記と読みの文字数の並びから、文節を作る。読みは reading から切り出す。文字数が合わなければ全体で 1 文節にする
/// （エンジンの読みはカタカナで、ひらがなに戻すと「ー」が母音に変わることがある）
func makeClauses(_ parts: [(text: String, count: Int)], reading: String) -> [Clause] {
    guard parts.map(\.count).reduce(0, +) == reading.count, parts.allSatisfy({ $0.count > 0 }), !parts.isEmpty else {
        return [Clause(reading: reading, text: parts.isEmpty ? reading : parts.map(\.text).joined())]
    }
    var rest = Substring(reading)
    return parts.map { part in
        defer { rest = rest.dropFirst(part.count) }
        return Clause(reading: String(rest.prefix(part.count)), text: part.text)
    }
}
