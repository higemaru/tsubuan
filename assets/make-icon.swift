// 入力メニューのアイコン（黒い角丸に、白抜きの「つ」）を作る
// 使い方: swift assets/make-icon.swift assets/icon.tiff
import AppKit

let size = NSSize(width: 22, height: 16)

func draw(scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    NSColor.black.setFill()
    NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 4, yRadius: 4).fill()

    // 字の余白ではなく、見えている形を基準に中央へ置く
    let base = NSFont(name: "HiraginoSans-W6", size: 14)!
    var character: [UniChar] = Array("つ".utf16)
    var glyph = CGGlyph()
    CTFontGetGlyphsForCharacters(base, &character, &glyph, 1)
    let path = CTFontCreatePathForGlyph(base, glyph, nil)!
    let box = path.boundingBoxOfPath
    let cg = context.cgContext
    cg.translateBy(x: size.width / 2 - box.midX, y: size.height / 2 - box.midY)
    // 塗らずに抜く。テンプレート画像は、透明かどうかだけが使われる
    cg.setBlendMode(.clear)
    cg.addPath(path)
    cg.fillPath()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let data = NSBitmapImageRep.representationOfImageReps(
    in: [draw(scale: 1), draw(scale: 2)], using: .tiff, properties: [:])!
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
