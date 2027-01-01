import Cocoa

/// 候補の一覧が出ている間の、キーの働き
enum CandidateAction {
    case previous, next, commit, cancel
    /// 文節を選ぶ、縮める、伸ばす
    case left, right, shrink, extend

    init?(keyCode: UInt16, key: KeyCombo) {
        if key.flags.isEmpty {
            switch keyCode {
            case 126: self = .previous // ↑
            case 125: self = .next // ↓
            case 123: self = .left // ←
            case 124: self = .right // →
            case 36, 76: self = .commit // Return、テンキーの Enter
            case 53: self = .cancel // Esc
            default: return nil
            }
        } else if key.flags == .shift {
            switch keyCode {
            case 123: self = .shrink
            case 124: self = .extend
            default: return nil
            }
        } else if key.flags == .control {
            switch key.character {
            case "p": self = .previous
            case "n": self = .next
            case "m", "j": self = .commit
            default: return nil
            }
        } else {
            return nil
        }
    }
}

/// 一覧で隠さない範囲。line はカーソルのある行、first は変換した文字の先頭（取れなければ nil）
/// first の下端は、実際には文字の上端を指す（ターミナル.app と CotEditor で確認）。縦の位置は line に合わせる
func candidateAnchor(first: NSRect?, line: NSRect?) -> NSRect? {
    guard let line else {
        // どちらの行か決められないので、両方を避ける
        return first.map { NSRect(x: $0.minX, y: $0.minY - $0.height, width: $0.width, height: $0.height * 2) }
    }
    guard let first else { return line }
    // 変換した文字が折り返していると、先頭は上の行にある。その時は、カーソルの横の位置に合わせる
    let isSameLine = abs(first.minY - line.maxY) < line.height / 2
    return NSRect(x: isSameLine ? first.minX : line.minX, y: line.minY, width: line.width, height: line.height)
}

/// 一覧の左下の位置。文字のすぐ下に置き、入りきらなければ上に置く。左右は画面からはみ出さないようにする
func candidateWindowOrigin(anchor: NSRect, size: NSSize, screen: NSRect) -> NSPoint {
    let gap: CGFloat = 4
    let below = anchor.minY - gap - size.height
    let y = below >= screen.minY ? below : min(anchor.maxY + gap, screen.maxY - size.height)
    return NSPoint(x: max(screen.minX, min(anchor.minX, screen.maxX - size.width)), y: y)
}

/// 名字や名前でよく見る異体字と、常用漢字の字体。足りない字に気づいたら、ここに足す
private let variantKanji: [Character: Character] = [
    "髙": "高", "﨑": "崎", "嵜": "崎", "𠮷": "吉", "邊": "辺", "邉": "辺", "濱": "浜", "濵": "浜",
    "齋": "斎", "齊": "斉", "嶋": "島", "嶌": "島", "澤": "沢", "廣": "広", "冨": "富", "德": "徳",
    "眞": "真", "惠": "恵", "栁": "柳", "桒": "桑", "曾": "曽", "藏": "蔵", "淺": "浅", "黑": "黒",
    "瀨": "瀬", "峯": "峰", "瀧": "滝", "龍": "竜", "櫻": "桜", "國": "国", "榮": "栄", "條": "条",
    "與": "与", "學": "学", "壽": "寿", "萬": "万", "彌": "弥", "靜": "静", "嶽": "岳", "兒": "児",
    "鐵": "鉄", "豐": "豊", "繩": "縄", "傳": "伝", "邨": "村", "埜": "野",
]

/// 見分けにくい候補に付ける目印。どれも、紛らわしい相手が一覧にある時だけ付ける。「異体」は、常用漢字ではない方
func candidateNotes(_ candidates: [String]) -> [String?] {
    /// 全部が全角の英数字か記号（！ から ～ まで）なら、対応する半角
    func half(_ text: String) -> String? {
        let scalars = text.unicodeScalars
        guard !scalars.isEmpty, scalars.allSatisfy({ (0xFF01...0xFF5E).contains($0.value) }) else { return nil }
        return String(String.UnicodeScalarView(scalars.compactMap { UnicodeScalar($0.value - 0xFEE0) }))
    }
    // スペースは、全角と半角で数が違う
    if candidates.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0 == "\u{3000}" || $0 == " " } }) {
        return candidates.map { $0.contains("\u{3000}") ? "全角" : "半角" }
    }
    let all = Set(candidates)
    let halves = Set(all.compactMap(half))
    return candidates.map { text in
        if text == "ー" { return all.contains("－") ? "長音" : nil }
        if let pair = half(text) { return all.contains(pair) ? "全角" : nil }
        if halves.contains(text) { return "半角" }
        let common = String(text.map { variantKanji[$0] ?? $0 })
        return common != text && all.contains(common) ? "異体" : nil
    }
}

/// 候補の一覧。表示だけを受け持ち、キーは TsubuanInputController が受ける
final class CandidateWindow {
    static let shared = CandidateWindow()

    private let panel: NSPanel
    private let list = CandidateListView()

    private init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = list
    }

    /// anchor は、変換した文字の画面上の位置
    func show(_ candidates: [String], selected: Int, anchor: NSRect, level: Int) {
        guard let screen = Self.screen(for: anchor)?.visibleFrame else { return }
        list.candidates = candidates
        list.selected = selected
        let size = list.fittingSize(maxWidth: screen.width)
        panel.level = NSWindow.Level(rawValue: max(level + 1, NSWindow.Level.popUpMenu.rawValue))
        panel.setFrame(
            NSRect(origin: candidateWindowOrigin(anchor: anchor, size: size, screen: screen), size: size), display: true
        )
        list.needsDisplay = true
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
    }

    /// 位置が取れないアプリは、大きさのない矩形や、画面の外を返すことがある
    static func screen(for anchor: NSRect) -> NSScreen? {
        guard anchor.height > 0 else { return nil }
        return NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.minX, y: anchor.midY)) }
    }
}

final class CandidateListView: NSView {
    var candidates: [String] = [] {
        didSet { notes = candidateNotes(candidates) }
    }
    private var notes: [String?] = []
    var selected = 0

    private let font = NSFont.systemFont(ofSize: 15)
    private let noteFont = NSFont.systemFont(ofSize: 10)
    private let noteGap: CGFloat = 12
    private let rowHeight: CGFloat = 24
    private let padding: CGFloat = 5
    private let textInset: CGFloat = 8

    override var isFlipped: Bool { true }

    /// 目印の欄の幅。目印がなければ 0
    private var noteWidth: CGFloat {
        let widest = notes.compactMap { $0 }.map { ($0 as NSString).size(withAttributes: [.font: noteFont]).width }.max()
        return widest.map { ceil($0) + noteGap } ?? 0
    }

    func fittingSize(maxWidth: CGFloat) -> NSSize {
        let widest = candidates.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return NSSize(
            width: min(ceil(widest) + noteWidth + (padding + textInset) * 2, maxWidth),
            height: rowHeight * CGFloat(candidates.count) + padding * 2
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.setFill()
        frame.fill()
        NSColor.separatorColor.setStroke()
        frame.stroke()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let textHeight = ceil(font.ascender - font.descender + font.leading)
        let noteWidth = noteWidth
        for (index, text) in candidates.enumerated() {
            let row = NSRect(
                x: padding, y: padding + rowHeight * CGFloat(index),
                width: bounds.width - padding * 2, height: rowHeight
            )
            if index == selected {
                NSColor.selectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill()
            }
            (text as NSString).draw(
                in: NSRect(
                    x: row.minX + textInset, y: row.minY + (rowHeight - textHeight) / 2,
                    width: row.width - textInset * 2 - noteWidth + 1, height: textHeight
                ),
                withAttributes: [
                    .font: font, .paragraphStyle: style,
                    .foregroundColor: index == selected ? NSColor.alternateSelectedControlTextColor : .labelColor,
                ]
            )
            guard let note = notes[index] as NSString? else { continue }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: noteFont,
                .foregroundColor: index == selected
                    ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .secondaryLabelColor,
            ]
            let size = note.size(withAttributes: attributes)
            note.draw(
                at: NSPoint(x: row.maxX - textInset - size.width, y: row.midY - size.height / 2),
                withAttributes: attributes
            )
        }
    }
}
