import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 文全体の候補と、それぞれの文節
struct Conversions {
    let texts: [String]
    /// 候補の表記から引く
    let clauses: [String: [Clause]]
}

/// azooKey の変換エンジン（+ Zenzai）を包む。エンジンには、専用のキューからだけ触る
final class Converter: @unchecked Sendable {
    static let shared = Converter()

    /// エンジンが出す候補の数。この後ろに、ひらがな・カタカナ・元のローマ字が付く
    private let maxCandidates = 9
    /// Zenzai の推論回数の上限。1 だと同音異義語の精度が落ちた
    private let inferenceLimit = 5

    private let queue = DispatchQueue(label: "Tsubuan.converter", qos: .userInteractive)
    private var engine: KanaKanjiConverter?
    private let modelURL: URL
    let hasModel: Bool
    /// メインスレッドからだけ読み書きする
    private(set) var isReady = false

    private init() {
        modelURL = ProcessInfo.processInfo.environment["TSUBUAN_ZENZ_MODEL"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Tsubuan/zenz.gguf")
        hasModel = FileManager.default.fileExists(atPath: modelURL.path)
    }

    /// 辞書とモデルを読み込む。初回は 10 秒以上かかることがあるので、裏で行う
    func warmUp(completion: @escaping @MainActor () -> Void) {
        queue.async {
            self.engine = .withDefaultDictionary()
            _ = self.convert("tesuto", leftContext: nil)
            DispatchQueue.main.async {
                self.isReady = true
                completion()
            }
        }
    }

    /// 候補を、よい順に返す。空にはならない。plainLast の意味は arrangeCandidates を参照
    func candidates(for romaji: String, leftContext: String?, plainLast: Bool = false) -> Conversions {
        queue.sync { convert(romaji, leftContext: leftContext, plainLast: plainLast) }
    }

    /// 無変換の候補。エンジンの変換は使わない
    func nonconvert(_ romaji: String) -> Conversions {
        if let texts = spaceCandidates(romaji) { return Conversions(texts: texts, clauses: [:]) }
        let hiragana = Self.composing(romaji).convertTarget
        let texts = nonconvertCandidates(hiragana: hiragana, katakana: Self.katakana(hiragana), romaji: romaji)
        return Conversions(texts: texts, clauses: [:])
    }

    /// 文節の候補を、よい順に返す。空にはならない。前後の文章を手がかりにする
    func clauseCandidates(for reading: String, left: String, right: String) -> [String] {
        queue.sync {
            guard let engine else { return [reading] }
            var composing = ComposingText()
            composing.insertAtCursorPosition(reading, inputStyle: .direct)
            let katakana = Self.katakana(reading)
            let results = requestAll(composing, reading: katakana, engine: engine, left: left, right: right)
            return arrangeCandidates(
                results.map(\.text), plain: [reading, katakana], limit: maxCandidates, plainLast: false
            )
        }
    }

    private static func composing(_ romaji: String) -> ComposingText {
        var composing = ComposingText()
        composing.insertAtCursorPosition(normalizeRomaji(romaji), inputStyle: .roman2kana)
        return composing
    }

    private static func katakana(_ hiragana: String) -> String {
        hiragana.applyingTransform(.hiraganaToKatakana, reverse: false) ?? hiragana
    }

    private func convert(_ romaji: String, leftContext: String?, plainLast: Bool = false) -> Conversions {
        if let texts = spaceCandidates(romaji) { return Conversions(texts: texts, clauses: [:]) }
        guard let engine else { return Conversions(texts: [romaji], clauses: [:]) }
        let composing = Self.composing(romaji)
        let hiragana = composing.convertTarget
        let katakana = Self.katakana(hiragana)
        let results = requestAll(composing, reading: katakana, engine: engine, left: leftContext, right: nil)

        if let texts = symbolCandidates(romaji, others: results.map(\.text), plainLast: plainLast) {
            return Conversions(texts: texts, clauses: [:])
        }

        var clauses: [String: [Clause]] = [:]
        for result in results where clauses[result.text] == nil {
            clauses[result.text] = makeClauses(Self.split(result), reading: hiragana)
        }
        // かなとローマ字には区切りがないので、第一候補の区切りを借りる
        let top = results.first.flatMap { clauses[$0.text] } ?? makeClauses([], reading: hiragana)
        clauses[romaji] = clauses[romaji] ?? top
        clauses[hiragana] = clauses[hiragana] ?? top.map { Clause(reading: $0.reading, text: $0.reading) }
        clauses[katakana] = clauses[katakana]
            ?? top.map { Clause(reading: $0.reading, text: Self.katakana($0.reading)) }

        let texts = arrangeCandidates(
            results.map(\.text), plain: [hiragana, katakana, romaji], limit: maxCandidates, plainLast: plainLast
        )
        return Conversions(texts: addingFullWidth(texts, for: romaji, plainLast: plainLast), clauses: clauses)
    }

    /// 単語の並びを、エンジンの判定で文節にまとめる
    private static func split(_ candidate: Candidate) -> [(text: String, count: Int)] {
        var rest = candidate.data[...]
        var parts: [(text: String, count: Int)] = []
        while !rest.isEmpty {
            let words = rest.prefix(max(1, Candidate.makePrefixClauseCandidate(data: rest).data.count))
            parts.append((words.map(\.word).joined(), words.map(\.ruby.count).reduce(0, +)))
            rest = rest.dropFirst(words.count)
        }
        return parts
    }

    /// Zenzai は文だと候補をほとんど出さないので、辞書だけの変換結果を後ろに足す
    private func requestAll(
        _ composing: ComposingText, reading: String, engine: KanaKanjiConverter, left: String?, right: String?
    ) -> [Candidate] {
        var results: [Candidate] = []
        if hasModel {
            results += request(composing, reading: reading, engine: engine, zenzaiMode: .on(
                weight: modelURL,
                inferenceLimit: inferenceLimit,
                personalizationMode: nil,
                versionDependentMode: .v3(.init(leftSideContext: left, rightSideContext: right))
            ))
        }
        return results + request(composing, reading: reading, engine: engine, zenzaiMode: .off)
    }

    private func request(
        _ composing: ComposingText, reading: String, engine: KanaKanjiConverter,
        zenzaiMode: ConvertRequestOptions.ZenzaiMode
    ) -> [Candidate] {
        let unused = URL(fileURLWithPath: "")
        let options = ConvertRequestOptions(
            N_best: maxCandidates,
            requireJapanesePrediction: .disabled,
            requireEnglishPrediction: .disabled,
            keyboardLanguage: .ja_JP,
            englishCandidateInRoman2KanaInput: false,
            fullWidthRomanCandidate: false,
            halfWidthKanaCandidate: false,
            learningType: .nothing,
            maxMemoryCount: 0,
            shouldResetMemory: false,
            memoryDirectoryURL: unused,
            sharedContainerURL: unused,
            textReplacer: .empty,
            specialCandidateProviders: [],
            zenzaiMode: zenzaiMode,
            metadata: .init(versionString: "Tsubuan")
        )
        let results = engine.requestCandidates(composing, options: options).mainResults
        engine.stopComposition()

        // 入力の一部だけを変換した候補を採ると、残りの文字が消える。読みが全体と一致するものだけを残す
        return results.filter { $0.data.map(\.ruby).joined() == reading }
    }
}
