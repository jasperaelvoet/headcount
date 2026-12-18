import AppKit
import CoreGraphics
import CoreText

let out = CommandLine.arguments[1]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, a])!
}
let pitch = 0x0C0C0D, paper = 0xF4F3EF, green = 0x46E083, deep = 0x0A7D48

func canvas(_ w: Int, _ h: Int) -> CGContext {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)   // top-left origin
    c.setLineCap(.round); c.setLineJoin(.round)
    return c
}
func save(_ c: CGContext, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
func fill(_ c: CGContext, top: Int, bottom: Int) {
    let g = CGGradient(colorsSpace: space, colors: [rgb(top), rgb(bottom)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 1024), options: [])
}
func circle(_ p: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r) }

/// The app's marker: a ring with a ticked badge on its lower right. `gap` is cut out of the ring around the badge.
func marker(_ c: CGContext, at p: CGPoint, r: CGFloat, stroke: CGFloat, ring: CGColor, badge: CGColor, tick: CGColor, badgeScale: CGFloat = 0.40, gap: CGFloat = 0.11) {
    let b = CGPoint(x: p.x + r * 0.7071, y: p.y + r * 0.7071), br = r * badgeScale
    c.saveGState()
    c.addRect(CGRect(x: -100, y: -100, width: 1300, height: 1300)); c.addEllipse(in: circle(b, br + r * gap)); c.clip(using: .evenOdd)
    c.setStrokeColor(ring); c.setLineWidth(stroke); c.strokeEllipse(in: circle(p, r))
    c.restoreGState()
    c.setFillColor(badge); c.fillEllipse(in: circle(b, br))
    c.setStrokeColor(tick); c.setLineWidth(br * 0.24)
    c.move(to: CGPoint(x: b.x - br * 0.42, y: b.y + br * 0.04))
    c.addLine(to: CGPoint(x: b.x - br * 0.12, y: b.y + br * 0.34))
    c.addLine(to: CGPoint(x: b.x + br * 0.44, y: b.y - br * 0.30))
    c.strokePath()
}
func ring(_ c: CGContext, at p: CGPoint, r: CGFloat, stroke: CGFloat, color: CGColor) {
    c.setStrokeColor(color); c.setLineWidth(stroke); c.strokeEllipse(in: circle(p, r))
}

var icons: [(String, String)] = []
func icon(_ name: String, _ title: String, _ draw: (CGContext) -> Void) {
    let c = canvas(1024, 1024); draw(c); save(c, name); icons.append((name, title))
}

icon("mark_dark", "Mark") { c in
    fill(c, top: 0x1C1C1F, bottom: 0x09090A)
    marker(c, at: CGPoint(x: 496, y: 496), r: 262, stroke: 72, ring: rgb(green), badge: rgb(green), tick: rgb(pitch))
}
icon("mark_paper", "Mark, paper") { c in
    fill(c, top: 0xFAF9F6, bottom: 0xECEAE4)
    marker(c, at: CGPoint(x: 496, y: 496), r: 262, stroke: 72, ring: rgb(pitch), badge: rgb(deep), tick: rgb(paper))
}
icon("mark_green", "Mark, green") { c in
    fill(c, top: 0x5AEA93, bottom: 0x2FCB6E)
    marker(c, at: CGPoint(x: 496, y: 496), r: 262, stroke: 72, ring: rgb(pitch), badge: rgb(pitch), tick: rgb(green))
}
icon("finder", "Viewfinder") { c in
    fill(c, top: 0x1C1C1F, bottom: 0x09090A)
    let i: CGFloat = 190, arm: CGFloat = 150, rad: CGFloat = 70
    c.setStrokeColor(rgb(paper)); c.setLineWidth(46)
    for (sx, sy) in [(1.0, 1.0), (-1.0, 1.0), (1.0, -1.0), (-1.0, -1.0)] as [(CGFloat, CGFloat)] {
        let x = sx > 0 ? i : 1024 - i, y = sy > 0 ? i : 1024 - i
        c.move(to: CGPoint(x: x, y: y + sy * arm))
        c.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + sx * arm, y: y), radius: rad)
        c.addLine(to: CGPoint(x: x + sx * arm, y: y)); c.strokePath()
    }
    marker(c, at: CGPoint(x: 500, y: 500), r: 172, stroke: 52, ring: rgb(green), badge: rgb(green), tick: rgb(pitch))
}


/// One line: a head whose outline is cut by a large tick.
func ringTick(_ c: CGContext, ring: CGColor, tick: CGColor) {
    let w: CGFloat = 74
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 512, y: 560)); path.addLine(to: CGPoint(x: 636, y: 690)); path.addLine(to: CGPoint(x: 852, y: 398))
    c.saveGState()
    c.addRect(CGRect(x: -100, y: -100, width: 1300, height: 1300))
    c.addPath(path.copy(strokingWithWidth: w + 76, lineCap: .round, lineJoin: .round, miterLimit: 10))
    c.clip(using: .evenOdd)
    c.setStrokeColor(ring); c.setLineWidth(w); c.strokeEllipse(in: circle(CGPoint(x: 452, y: 500), 262))
    c.restoreGState()
    c.setStrokeColor(tick); c.setLineWidth(w); c.addPath(path); c.strokePath()
}
icon("tick_dark", "Head and tick") { c in
    fill(c, top: 0x1C1C1F, bottom: 0x09090A)
    ringTick(c, ring: rgb(paper), tick: rgb(green))
}
icon("tick_green", "Head and tick, green") { c in
    fill(c, top: 0x5AEA93, bottom: 0x2FCB6E)
    ringTick(c, ring: rgb(pitch), tick: rgb(pitch))
}
icon("duo", "Two heads") { c in
    fill(c, top: 0x1C1C1F, bottom: 0x09090A)
    let front = CGPoint(x: 580, y: 570), r: CGFloat = 214, w: CGFloat = 62
    c.saveGState()
    c.addRect(CGRect(x: -100, y: -100, width: 1300, height: 1300)); c.addEllipse(in: circle(front, r + w / 2 + 30)); c.clip(using: .evenOdd)
    ring(c, at: CGPoint(x: 372, y: 392), r: 178, stroke: 56, color: rgb(paper))
    c.restoreGState()
    marker(c, at: front, r: r, stroke: w, ring: rgb(green), badge: rgb(green), tick: rgb(pitch))
}

// Contact sheet: each icon masked like the home screen, large and at real size.
let cols = 4, cell: CGFloat = 400, big: CGFloat = 280, rows = (icons.count + cols - 1) / cols
let sheet = canvas(Int(cell) * cols, Int(cell + 20) * rows)
sheet.setFillColor(rgb(0x2A2B30)); sheet.fill(CGRect(x: 0, y: 0, width: cell * CGFloat(cols), height: (cell + 20) * CGFloat(rows)))
func place(_ name: String, _ rect: CGRect) {
    let img = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: "\(out)/\(name).png")))!.cgImage!
    sheet.saveGState()
    sheet.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil)); sheet.clip()
    sheet.translateBy(x: rect.minX, y: rect.maxY); sheet.scaleBy(x: 1, y: -1)
    sheet.interpolationQuality = .high
    sheet.draw(img, in: CGRect(origin: .zero, size: rect.size))
    sheet.restoreGState()
}
for (n, (name, title)) in icons.enumerated() {
    let x = CGFloat(n % cols) * cell, y = CGFloat(n / cols) * (cell + 20)
    place(name, CGRect(x: x + 30, y: y + 40, width: big, height: big))
    place(name, CGRect(x: x + 30 + big + 16, y: y + 40 + big - 60, width: 60, height: 60))
    let text = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: 0.9)])
    let line = CTLineCreateWithAttributedString(text)
    sheet.saveGState(); sheet.textMatrix = CGAffineTransform(scaleX: 1, y: -1); sheet.textPosition = CGPoint(x: x + 30, y: y + 40 + big + 38); CTLineDraw(line, sheet); sheet.restoreGState()
}
save(sheet, "contact")
