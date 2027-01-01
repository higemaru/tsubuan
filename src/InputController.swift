import Carbon
import Cocoa
import InputMethodKit

/// 直前を何文字（UTF-16 単位）読むか。全部ローマ字だった時だけ、maxRomaji を超えるまで読み直す
private let usualScan = 100
/// 直前の文章が、プロンプトなど日本語の文脈でないアプリ
private let noContextApps: Set<String> = ["com.apple.Terminal"]
/// 本文を直接置き換えず、変換中の文字にしてから確定するアプリ。
/// - Firefox は、直接の置き換えをページに変換として伝えない。X の入力欄では、消しても文字が画面に残った
/// - 縦式は、直接の置き換えだと、元のローマ字が残った
private let composeFirstApps: Set<String> = ["org.mozilla.firefox", "jp.gidget.TateShikiForMac"]
/// 置き換えた後で読み直し、一致しなかった時のログ
private let mismatch = "要確認: 変換した文字が、アプリに正しく入力されていない可能性があります"
/// 置き換える場所を指定しない（カーソルの位置、または変換中の文字に入れる）
private let atCursor = NSRange(location: NSNotFound, length: NSNotFound)

@objc(TsubuanInputController)
final class TsubuanInputController: IMKInputController {
    /// 直前に変換した場所。続けて変換キーが押されたら、次の候補に替える
    private struct Conversion {
        var location: Int
        /// 変換する前の文字。取り消す時に戻す
        let original: String
        var candidates: [String]
        var index = 0
        /// 候補の表記から引く、文節の区切り
        let splits: [String: [Clause]]
        /// 変換の手がかりに渡した、直前の文章
        let context: String
        /// 無変換キーで変換したか
        let isNonconvert: Bool
        /// 文節を選んでいる間だけ入る。その間、文全体の候補（candidates）は使わない
        var clauses: ClauseList?
        var text: String { clauses?.text ?? candidates[index] }
        var range: NSRange { NSRange(location: location, length: text.utf16.count) }
    }

    private var last: Conversion?
    /// 候補の一覧を出す場所。一覧が出ている間は、文節を選んだ時だけ動かす
    private var anchor: NSRect?
    /// 一覧が出ている間は、候補を「変換中の文字」として出す。本文にはまだ入っていない。
    /// こうしないと、Enter、Esc、矢印キーが IME に届かないアプリがある（ターミナル.app）
    private var isComposing = false

    /// true を返すと IME が処理したことになり、false ならアプリにそのまま渡る
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        // 普通の文字入力では、設定ファイルを読みに行かない
        let hasModifier = !event.modifierFlags.intersection([.control, .command, .option, .shift]).isEmpty
        let key = KeyCombo(event: event)
        let settings = hasModifier ? Settings.load() : nil
        guard let settings, let action = settings.action(for: key) else {
            if isComposing, let client = sender as? IMKTextInput,
               let action = CandidateAction(keyCode: event.keyCode, key: key), perform(action, client: client) {
                return true
            }
            commitComposing(sender as? IMKTextInput)
            finish()
            if !key.flags.subtracting(.shift).isEmpty {
                log(.debug, "\((sender as? IMKTextInput)?.bundleIdentifier() ?? "?") [\(key.name)] キー入力を検知（変換キーにも無変換キーにも設定されていません）")
            }
            return false
        }
        guard let client = sender as? IMKTextInput else {
            log(.error, "? 入力中のアプリが分かりません")
            return false
        }
        if !convert(client, key: key, action: action) { NSSound.beep() }
        return true
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposing(sender as? IMKTextInput)
        finish()
        super.deactivateServer(sender)
    }

    /// クリックなどで、変換を終えるように頼まれた時に呼ばれる
    override func commitComposition(_ sender: Any!) {
        guard isComposing else { return }
        commitComposing(sender as? IMKTextInput)
        finish()
    }

    /// 変換中の文字があれば、本文に入れる
    private func commitComposing(_ sender: IMKTextInput?) {
        guard isComposing, let last, let client = sender ?? client() else { return }
        isComposing = false
        client.insertText(last.text, replacementRange: atCursor)
        let app = client.bundleIdentifier() ?? "?"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let ok = client.attributedSubstring(from: last.range)?.string == last.text
            log(ok ? .info : .warn, "\(app) [候補の一覧] アプリに入力 \(ok ? "OK" : mismatch)")
        }
    }

    /// 一覧を閉じて、変換した場所を忘れる
    private func finish() {
        last = nil
        isComposing = false
        anchor = nil
        CandidateWindow.shared.hide()
    }

    /// 変換した後で、文字もカーソルも動いていないか
    private func isUntouched(_ conversion: Conversion, client: IMKTextInput) -> Bool {
        let selection = client.selectedRange()
        return selection.length == 0 && selection.location == NSMaxRange(conversion.range)
            && client.attributedSubstring(from: conversion.range)?.string == conversion.text
    }

    /// 一覧が出ている間のキー。false なら、キーをアプリに渡す
    private func perform(_ action: CandidateAction, client: IMKTextInput) -> Bool {
        guard let current = last else { return false }
        let app = client.bundleIdentifier() ?? "?"
        switch action {
        case .previous: move(current, by: -1, client: client, app: "\(app) [候補の一覧]")
        case .next: move(current, by: 1, client: client, app: "\(app) [候補の一覧]")
        case .left: selectClause(current, by: -1, client: client, app: "\(app) [候補の一覧]")
        case .right: selectClause(current, by: 1, client: client, app: "\(app) [候補の一覧]")
        case .shrink: resizeClause(current, by: -1, client: client, app: "\(app) [候補の一覧]")
        case .extend: resizeClause(current, by: 1, client: client, app: "\(app) [候補の一覧]")
        case .commit:
            commitComposing(client)
            finish()
            log("\(app) [候補の一覧] 確定")
        case .cancel:
            isComposing = false
            client.insertText(current.original, replacementRange: atCursor)
            finish()
            log("\(app) [候補の一覧] 取り消し")
        }
        return true
    }

    /// 隣の候補に替えて、一覧を出す
    private func move(_ current: Conversion, by step: Int, client: IMKTextInput, app: String) {
        if var clauses = current.clauses {
            clauses.moveCandidate(by: step)
            showClauses(clauses, of: current, client: client, app: app)
            return
        }
        var next = current
        next.index = (next.index + step + next.candidates.count) % next.candidates.count
        showList(next, replacing: current, client: client, app: app)
    }

    /// current を next に替えて、変換中の文字として出し、一覧を出す
    private func showList(_ next: Conversion, replacing current: Conversion, client: IMKTextInput, app: String) {
        if anchor == nil { anchor = findAnchor(current, client: client, app: app) }
        let note = "\(app) 候補 \(next.index + 1)/\(next.candidates.count)"
        guard let anchor else {
            replace(current.range, with: next, client: client, note: note)
            return
        }
        // 最初の一回は、本文に入っている候補を、変換中の文字に置き換える
        let target = isComposing ? atCursor : current.range
        isComposing = true
        last = next
        client.setMarkedText(
            next.text, selectionRange: NSRange(location: next.text.utf16.count, length: 0), replacementRange: target
        )
        log("\(note) 変換中")
        CandidateWindow.shared.show(
            next.candidates, selected: next.index, anchor: anchor, level: Int(client.windowLevel())
        )
    }

    /// 隣の文節を選んで、一覧をその文節の候補に替える。文全体の候補からは、→ で先頭、← で末尾の文節に入る
    private func selectClause(_ current: Conversion, by step: Int, client: IMKTextInput, app: String) {
        guard var clauses = current.clauses ?? split(current, atEnd: step < 0) else { return NSSound.beep() }
        if current.clauses != nil { clauses.moveFocus(by: step) }
        clauses.loadCandidates(converter(for: current))
        showClauses(clauses, of: current, client: client, app: app)
    }

    /// 選んでいる文節を伸び縮みさせる。文全体の候補からは、先頭の文節に入る
    private func resizeClause(_ current: Conversion, by step: Int, client: IMKTextInput, app: String) {
        guard var clauses = current.clauses ?? split(current, atEnd: false),
              clauses.resize(by: step, converter(for: current)) else { return NSSound.beep() }
        showClauses(clauses, of: current, client: client, app: app)
    }

    private func split(_ conversion: Conversion, atEnd: Bool) -> ClauseList? {
        guard let clauses = conversion.splits[conversion.text], !clauses.isEmpty else { return nil }
        return ClauseList(clauses, focus: atEnd ? clauses.count - 1 : 0)
    }

    private func converter(for conversion: Conversion) -> ClauseList.Convert {
        { Converter.shared.clauseCandidates(for: $0, left: conversion.context + $1, right: $2) }
    }

    /// 文節に分けた変換中の文字を出し、選んでいる文節のそばに一覧を出す
    private func showClauses(_ clauses: ClauseList, of current: Conversion, client: IMKTextInput, app: String) {
        var next = current
        next.clauses = clauses
        last = next
        let marked = NSMutableAttributedString()
        for (index, clause) in clauses.clauses.enumerated() {
            let underline: NSUnderlineStyle = index == clauses.focus ? .thick : .single
            marked.append(NSAttributedString(string: clause.text, attributes: [
                .underlineStyle: underline.rawValue, .markedClauseSegment: index,
            ]))
        }
        client.setMarkedText(
            marked, selectionRange: NSRange(location: clauses.focusOffset, length: 0), replacementRange: atCursor
        )
        let clause = clauses.focused
        log("\(app) 文節 \(clauses.focus + 1)/\(clauses.clauses.count) 候補 \(clause.index + 1)/\(clause.candidates.count)")
        anchor = findAnchor(next, offset: clauses.focusOffset, client: client, app: app) ?? anchor
        guard let anchor else { return }
        CandidateWindow.shared.show(
            clause.candidates, selected: clause.index, anchor: anchor, level: Int(client.windowLevel())
        )
    }

    /// 変換した文字の、画面上の位置。offset は、変換した文字の何文字目か。取れなければ nil
    private func findAnchor(
        _ conversion: Conversion, offset: Int = 0, client: IMKTextInput, app: String
    ) -> NSRect? {
        var actual = NSRange()
        let first = client.firstRect(
            forCharacterRange: NSRange(location: conversion.location + offset, length: 1), actualRange: &actual
        )
        var line = NSRect.zero
        _ = client.attributes(forCharacterIndex: offset, lineHeightRectangle: &line)
        let usable = { (rect: NSRect) in CandidateWindow.screen(for: rect) == nil ? nil : rect }
        let found = candidateAnchor(first: usable(first), line: usable(line))
        log(found == nil ? .warn : .info, "\(app) 候補の表示位置 \(found == nil ? "取得できないため、候補の一覧を表示しません" : "OK") 文字=\(first) 行=\(line)")
        return found
    }

    /// 打ったローマ字の候補を作る。逆回りの時は、最後の候補（元のローマ字）にいるとみなし、その一つ前から始める
    private func makeConversion(_ romaji: String, at location: Int, context: String?, action: ConvertAction) -> Conversion {
        let converted = action.isNonconvert
            ? Converter.shared.nonconvert(romaji)
            : Converter.shared.candidates(for: romaji, leftContext: context, plainLast: action.step < 0)
        return Conversion(
            location: location, original: romaji, candidates: converted.texts,
            index: action.step > 0 ? 0 : max(0, converted.texts.count - 2),
            splits: converted.clauses, context: context ?? "", isNonconvert: action.isNonconvert
        )
    }

    /// 変換した直後に、もう一度キーが押された時。同じ種類のキーなら隣の候補へ、
    /// 変換と無変換が替わったら、元のローマ字からやり直す
    private func advance(_ current: Conversion, action: ConvertAction, client: IMKTextInput, app: String) {
        if current.isNonconvert == action.isNonconvert {
            move(current, by: action.step, client: client, app: app)
            return
        }
        let context = current.context.isEmpty ? nil : current.context
        let next = makeConversion(current.original, at: current.location, context: context, action: action)
        if isComposing {
            showList(next, replacing: current, client: client, app: app)
        } else {
            replace(current.range, with: next, client: client, note: "\(app) 切り替え 候補 \(next.index + 1)/\(next.candidates.count)")
        }
    }

    private func convert(_ client: IMKTextInput, key: KeyCombo, action: ConvertAction) -> Bool {
        let bundleID = client.bundleIdentifier() ?? "?"
        let app = "\(bundleID) [\(key.name)]"
        guard Converter.shared.isReady else {
            log("\(app) 準備中: 辞書とモデルを読み込んでいます")
            return false
        }
        if isComposing, let last {
            advance(last, action: action, client: client, app: app)
            return true
        }
        let selection = client.selectedRange()
        guard selection.location != NSNotFound else {
            log(.error, "\(app) アプリからカーソルの位置を取得できません")
            return false
        }

        // 変換した直後で、文字もカーソルも動いていなければ、隣の候補へ
        if let last, isUntouched(last, client: client) {
            advance(last, action: action, client: client, app: app)
            return true
        }
        finish()

        // 選択があればその範囲、なければカーソルの直前を読む
        let hasSelection = selection.length > 0
        func before(_ count: Int) -> NSRange {
            let start = max(0, selection.location - count)
            return NSRange(location: start, length: selection.location - start)
        }
        var scan = hasSelection ? selection : before(usualScan)
        guard scan.length > 0 else {
            log("\(app) 対象外: 直前に文字がありません")
            return false
        }
        guard var text = read(scan, client: client, app: app) else { return false }
        var length = trailingRomajiLength(text)
        if !hasSelection, length == scan.length, scan.location > 0 {
            // ローマ字がまだ前に続いているかもしれない
            scan = before(maxRomaji + maxContext)
            guard let longer = read(scan, client: client, app: app) else { return false }
            text = longer
            length = trailingRomajiLength(text)
        }
        guard length > 0, !hasSelection || length == scan.length else {
            log("\(app) 対象外: ローマ字でも半角スペースでもありません")
            return false
        }
        // 途中で切って変換すると、単語が割れる。超えたら何もしない
        guard length <= maxRomaji else {
            log("\(app) 対象外: 長すぎます（\(maxRomaji) 文字まで）")
            return false
        }

        let split = scan.length - length
        let (romaji, before) = splitTarget(text)
        let context = noContextApps.contains(bundleID) ? nil : before

        let began = ContinuousClock.now
        let next = makeConversion(romaji, at: scan.location + split, context: context, action: action)
        let elapsed = (ContinuousClock.now - began) / .milliseconds(1)
        replace(
            NSRange(location: scan.location + split, length: length),
            with: next,
            client: client,
            note: "\(app) \(action.isNonconvert ? "無変換" : "変換") \(length) 文字 \(Int(elapsed))ms 候補 \(next.index + 1)/\(next.candidates.count)"
        )
        return true
    }

    private func read(_ range: NSRange, client: IMKTextInput, app: String) -> String? {
        guard let text = client.attributedSubstring(from: range)?.string else {
            log(.error, "\(app) アプリからカーソル直前の文字を読み取れません")
            return nil
        }
        // 頼んだ長さと違うと、置き換える位置がずれる。別の文字を壊さないよう、ここで止める
        guard text.utf16.count == range.length else {
            log(.error, "\(app) カーソル直前の文字を正しく読み取れません（\(range.length) 文字のうち \(text.utf16.count) 文字）")
            return nil
        }
        return text
    }

    private func replace(_ target: NSRange, with next: Conversion, client: IMKTextInput, note: String) {
        if composeFirstApps.contains(client.bundleIdentifier() ?? "") {
            client.setMarkedText(
                next.text, selectionRange: NSRange(location: next.text.utf16.count, length: 0), replacementRange: target
            )
            client.insertText(next.text, replacementRange: atCursor)
        } else {
            client.insertText(next.text, replacementRange: target)
        }
        last = next
        // 読み直して、本当に置き換わったかを確かめる（反映が遅れるアプリがあるので、少し待つ）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            // 待つ間に次の候補へ進んでいたら、比べる意味がない
            guard let now = self?.last, now.location == next.location, now.text == next.text else { return }
            let ok = client.attributedSubstring(from: next.range)?.string == next.text
            log(ok ? .info : .warn, "\(note) \(ok ? "OK" : mismatch)")
        }
    }
}
