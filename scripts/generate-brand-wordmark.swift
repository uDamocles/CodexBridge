// Creates outlined typography around the generated icon. Requires macOS;
// the resulting SVG and PNG are committed assets, not a build prerequisite.
import AppKit
import CoreText
import Foundation

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift scripts/generate-brand-wordmark.swift PROJECT_ROOT")
}
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let assets = root.appendingPathComponent("frontend/assets/branding")
let fontURL = root.appendingPathComponent("frontend/assets/fonts/NunitoSans.ttf")
let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as! [CTFontDescriptor]

func outlined(_ text: String, size: CGFloat, weight: Double) -> CGPath {
    let descriptor = CTFontDescriptorCreateCopyWithVariation(
        descriptors[0], NSNumber(value: 0x77676874), CGFloat(weight)
    )
    let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(
        string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
    ))
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        for index in 0..<count {
            if let glyph = CTFontCreatePathForGlyph(font, glyphs[index], nil) {
                path.addPath(glyph, transform: CGAffineTransform(
                    translationX: positions[index].x, y: positions[index].y
                ))
            }
        }
    }
    return path
}

func number(_ value: CGFloat) -> String { String(format: "%.3f", Double(value)) }
func point(_ value: CGPoint) -> String { "\(number(value.x)) \(number(value.y))" }
func svgPath(_ path: CGPath) -> String {
    var parts: [String] = []
    path.applyWithBlock { pointer in
        let element = pointer.pointee
        switch element.type {
        case .moveToPoint: parts.append("M" + point(element.points[0]))
        case .addLineToPoint: parts.append("L" + point(element.points[0]))
        case .addQuadCurveToPoint: parts.append("Q" + point(element.points[0]) + " " + point(element.points[1]))
        case .addCurveToPoint: parts.append("C" + point(element.points[0]) + " " + point(element.points[1]) + " " + point(element.points[2]))
        case .closeSubpath: parts.append("Z")
        @unknown default: break
        }
    }
    return parts.joined(separator: " ")
}

let name = outlined("Codex Bridge", size: 160, weight: 850)
let endorsement = outlined("by Connectiva", size: 88, weight: 750)
let nameBounds = name.boundingBoxOfPath
let endorsementBounds = endorsement.boundingBoxOfPath
let padding: CGFloat = 12
let gap: CGFloat = 32
let lineGap: CGFloat = 16
let height = nameBounds.height + lineGap + endorsementBounds.height
let textX = padding + height + gap
let width = textX + max(nameBounds.width, endorsementBounds.width) + padding
let canvasHeight = height + padding * 2
let icon = try Data(contentsOf: assets.appendingPathComponent("codex_bridge_icon.png")).base64EncodedString()
func placement(_ path: CGPath, _ bounds: CGRect, top: CGFloat) -> String {
    "<path fill=\"#FFFFFF\" transform=\"translate(\(number(textX - bounds.minX)) \(number(top + bounds.maxY))) scale(1 -1)\" d=\"\(svgPath(path))\"/>"
}
let svg = """
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="\(number(width))" height="\(number(canvasHeight))" viewBox="0 0 \(number(width)) \(number(canvasHeight))" role="img" aria-labelledby="title">
<title id="title">Codex Bridge by Connectiva</title>
<image x="\(number(padding))" y="\(number(padding))" width="\(number(height))" height="\(number(height))" xlink:href="data:image/png;base64,\(icon)"/>
\(placement(name, nameBounds, top: padding))
\(placement(endorsement, endorsementBounds, top: padding + nameBounds.height + lineGap))
</svg>
"""
try svg.write(to: assets.appendingPathComponent("codex_bridge_logo.svg"), atomically: true, encoding: .utf8)
print("Logo SVG: \(number(width)) × \(number(canvasHeight)); name and endorsement are outlined Nunito Sans.")
