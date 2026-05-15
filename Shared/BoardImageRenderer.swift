import CoreGraphics
import CoreText
import Foundation
import os

private let renderLog = Logger(subsystem: "\(Branding.logSubsystemPrefix).widget", category: "Renderer")

/// Renders a `BoardState` into a pre-composited `CGImage` using Core Graphics.
///
/// Widgets have strict view-hierarchy limits.  Instead of building 132+
/// SwiftUI views, the timeline provider calls this renderer once and the
/// widget displays the result as a single `Image`.
enum BoardImageRenderer {

    // MARK: - Shared color space

    private static let sRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        ?? CGColorSpaceCreateDeviceRGB()

    // MARK: - Public API

    /// Renders the board at the given scale factor.
    /// - Parameters:
    ///   - boardState: The board to render.
    ///   - scale: Backing-store scale (e.g. 2.0 for Retina).
    ///   - vibrant: If `true`, produces an inverted-luminance image suitable
    ///     for WidgetKit's vibrant (monochrome) rendering mode.
    /// - Returns: A `CGImage` of the rendered board, or `nil` on failure.
    static func render(
        _ boardState: BoardState,
        scale: CGFloat = 2.0,
        vibrant: Bool = false
    ) -> CGImage? {
        let rows = boardState.rows
        let cols = boardState.columns

        let gridWidth  = CGFloat(cols) * cellWidth
            + CGFloat(max(cols - 1, 0)) * columnSpacing + boardPadding * 2
        let gridHeight = CGFloat(rows) * cellTotalHeight
            + CGFloat(max(rows - 1, 0)) * rowSpacing + boardPadding * 2

        let pxW = Int(ceil(gridWidth * scale))
        let pxH = Int(ceil(gridHeight * scale))

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,  // let CG compute optimal stride
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            renderLog.error("Failed to create CGContext (\(pxW)x\(pxH))")
            return nil
        }

        // Flip to top-left origin and apply scale.
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(true)

        // Board background
        let boardBG = vibrant ? cgClear : cgWidgetBoardBackground
        ctx.setFillColor(boardBG)
        let boardRect = CGRect(x: 0, y: 0, width: gridWidth, height: gridHeight)
        let boardPath = CGPath(roundedRect: boardRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(boardPath)
        ctx.fillPath()

        // Use the system monospaced font (guaranteed to exist).
        let glyphFontSize = cellHeight * 0.65
        let font: CTFont = {
            let desc = CTFontDescriptorCreateWithAttributes([
                kCTFontFamilyNameAttribute: "Menlo" as CFString,
                kCTFontStyleNameAttribute: "Bold" as CFString
            ] as CFDictionary)
            return CTFontCreateWithFontDescriptor(desc, glyphFontSize, nil)
        }()

        // Draw each cell
        for row in 0..<rows {
            for col in 0..<cols {
                let code = boardState.layout[row][col]
                let x = boardPadding + CGFloat(col) * (cellWidth + columnSpacing)
                let y = boardPadding + CGFloat(row) * (cellTotalHeight + rowSpacing)
                let rect = CGRect(x: x, y: y, width: cellWidth, height: cellTotalHeight)

                drawStaticCell(in: ctx, code: code, rect: rect, font: font, vibrant: vibrant)
            }
        }

        let image = ctx.makeImage()
        if image == nil {
            renderLog.error("ctx.makeImage() returned nil")
        }
        return image
    }

    // MARK: - Layout constants (matching BoardView / WidgetBoardView)

    private static let cellWidth: CGFloat = 26
    private static let cellHeight: CGFloat = 34
    private static let columnSpacing: CGFloat = 3
    private static let rowSpacing: CGFloat = 6
    private static let splitLineHeight: CGFloat = 0.5
    private static let boardPadding: CGFloat = 4
    private static let cellCornerRadius: CGFloat = 2
    private static let cellTotalHeight: CGFloat = cellHeight + splitLineHeight

    // MARK: - CG Color helpers

    /// Create an sRGB CGColor (using the shared color space so it's always valid).
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: sRGB, components: [r, g, b, a])
            ?? CGColor(gray: (r + g + b) / 3.0, alpha: a)  // grayscale fallback
    }

    // Widget palette (brighter to survive macOS compositor fade)
    private static let cgWidgetFlapBG       = rgb(0.22, 0.22, 0.33)
    private static let cgWidgetBoardBackground = rgb(0.04, 0.04, 0.07)
    private static let cgFlapForeground     = rgb(0.95, 0.93, 0.88)
    private static let cgSplitLine          = rgb(0.04, 0.04, 0.04)
    private static let cgClear              = rgb(0, 0, 0, 0)

    // Color chip CG equivalents
    private static let cgChipRed    = rgb(0.90, 0.15, 0.15)
    private static let cgChipOrange = rgb(0.95, 0.55, 0.10)
    private static let cgChipYellow = rgb(0.95, 0.85, 0.15)
    private static let cgChipGreen  = rgb(0.15, 0.75, 0.30)
    private static let cgChipBlue   = rgb(0.15, 0.45, 0.90)
    private static let cgChipViolet = rgb(0.55, 0.20, 0.80)
    private static let cgWhite      = rgb(1, 1, 1)
    private static let cgBlack      = rgb(0, 0, 0)

    // MARK: - Cell drawing

    private static func drawStaticCell(
        in ctx: CGContext,
        code: Int,
        rect: CGRect,
        font: CTFont,
        vibrant: Bool
    ) {
        let (bg, fg, glyph, isChip) = resolveCode(code, vibrant: vibrant)
        let effectiveBG = (!vibrant && !isChip) ? cgWidgetFlapBG : bg

        // Cell background (rounded rect)
        let cellPath = CGPath(
            roundedRect: rect,
            cornerWidth: cellCornerRadius,
            cornerHeight: cellCornerRadius,
            transform: nil
        )
        ctx.saveGState()
        ctx.addPath(cellPath)
        ctx.clip()

        ctx.setFillColor(effectiveBG)
        ctx.fill(rect)

        let halfH = cellHeight / 2

        if !vibrant {
            // Top-half: slight brightness boost
            let topRect = CGRect(x: rect.minX, y: rect.minY, width: cellWidth, height: halfH)
            ctx.setFillColor(rgb(1, 1, 1, 0.03))
            ctx.fill(topRect)

            // Bottom-half: slight darken
            let botY = rect.minY + halfH + splitLineHeight
            let botRect = CGRect(x: rect.minX, y: botY, width: cellWidth, height: halfH)
            ctx.setFillColor(rgb(0, 0, 0, 0.02))
            ctx.fill(botRect)
        }

        // Glyph
        if let glyph {
            drawGlyph(glyph, in: ctx, at: CGPoint(x: rect.midX, y: rect.midY),
                      font: font, color: fg)
        }

        // Split line (drawn last — on top of the glyph, matching the real board)
        if !vibrant {
            let splitRect = CGRect(
                x: rect.minX, y: rect.minY + halfH,
                width: cellWidth, height: splitLineHeight
            )
            ctx.setFillColor(cgSplitLine)
            ctx.fill(splitRect)
        }

        ctx.restoreGState()
    }

    // MARK: - Glyph rendering via Core Text

    private static func drawGlyph(
        _ glyph: String,
        in ctx: CGContext,
        at center: CGPoint,
        font: CTFont,
        color: CGColor
    ) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let attrStr = NSAttributedString(string: glyph, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)

        // Measure to center the glyph
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        // CG text drawing uses a bottom-left origin within the flipped context.
        // After our global flip (translateBy + scaleBy -1), "y increases downward"
        // in our coordinate space, but Core Text still expects its own unflipped
        // baseline. We temporarily un-flip to draw text.
        ctx.saveGState()
        ctx.translateBy(x: center.x - width / 2, y: center.y + (ascent - descent) / 2)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: - Code → CG colors

    /// Returns (background, foreground, glyph, isColorChip) for a character code.
    private static func resolveCode(
        _ code: Int,
        vibrant: Bool
    ) -> (CGColor, CGColor, String?, Bool) {
        if vibrant {
            return resolveVibrant(code)
        }
        return resolveFullColor(code)
    }

    private static func resolveFullColor(
        _ code: Int
    ) -> (CGColor, CGColor, String?, Bool) {
        switch code {
        case 0:
            return (cgWidgetFlapBG, cgClear, nil, false)
        case 1...26:
            let letter = String(UnicodeScalar(64 + code)!)
            return (cgWidgetFlapBG, cgFlapForeground, letter, false)
        case 27...35:
            return (cgWidgetFlapBG, cgFlapForeground, String(code - 26), false)
        case 36:
            return (cgWidgetFlapBG, cgFlapForeground, "0", false)
        case 37: return (cgWidgetFlapBG, cgFlapForeground, "!", false)
        case 38: return (cgWidgetFlapBG, cgFlapForeground, "@", false)
        case 39: return (cgWidgetFlapBG, cgFlapForeground, "#", false)
        case 40: return (cgWidgetFlapBG, cgFlapForeground, "$", false)
        case 41: return (cgWidgetFlapBG, cgFlapForeground, "(", false)
        case 42: return (cgWidgetFlapBG, cgFlapForeground, ")", false)
        case 44: return (cgWidgetFlapBG, cgFlapForeground, "-", false)
        case 46: return (cgWidgetFlapBG, cgFlapForeground, "+", false)
        case 47: return (cgWidgetFlapBG, cgFlapForeground, "&", false)
        case 48: return (cgWidgetFlapBG, cgFlapForeground, "=", false)
        case 49: return (cgWidgetFlapBG, cgFlapForeground, ";", false)
        case 50: return (cgWidgetFlapBG, cgFlapForeground, ":", false)
        case 52: return (cgWidgetFlapBG, cgFlapForeground, "'", false)
        case 53: return (cgWidgetFlapBG, cgFlapForeground, "\"", false)
        case 54: return (cgWidgetFlapBG, cgFlapForeground, "%", false)
        case 55: return (cgWidgetFlapBG, cgFlapForeground, ",", false)
        case 56: return (cgWidgetFlapBG, cgFlapForeground, ".", false)
        case 59: return (cgWidgetFlapBG, cgFlapForeground, "/", false)
        case 60: return (cgWidgetFlapBG, cgFlapForeground, "?", false)
        case 62: return (cgWidgetFlapBG, cgFlapForeground, "°", false)
        // Color chips
        case 63: return (cgChipRed,    cgClear, nil, true)
        case 64: return (cgChipOrange, cgClear, nil, true)
        case 65: return (cgChipYellow, cgClear, nil, true)
        case 66: return (cgChipGreen,  cgClear, nil, true)
        case 67: return (cgChipBlue,   cgClear, nil, true)
        case 68: return (cgChipViolet, cgClear, nil, true)
        case 69: return (cgWhite,      cgClear, nil, true)
        case 70: return (cgBlack,      cgClear, nil, true)
        case 71: return (cgFlapForeground, cgClear, nil, true)
        default:
            return (cgWidgetFlapBG, cgClear, nil, false)
        }
    }

    private static func resolveVibrant(
        _ code: Int
    ) -> (CGColor, CGColor, String?, Bool) {
        let full = resolveFullColor(code)
        let isChip = full.3

        if isChip {
            // Spread luminance wide so chips are distinguishable after
            // the system's accented tinting compresses the range.
            let luminance: CGFloat = switch code {
            case 63: 0.75   // Red
            case 64: 0.80   // Orange
            case 65: 0.95   // Yellow
            case 66: 0.70   // Green
            case 67: 0.85   // Blue
            case 68: 0.60   // Violet
            case 69: 1.0    // White
            case 70: 0.20   // Black
            case 71: 0.90   // Filled
            default: 0.65
            }
            return (CGColor(gray: luminance, alpha: 1), cgClear, nil, true)
        }

        // Blank cells: fully transparent so they disappear in vibrant mode
        if full.2 == nil {
            return (cgClear, cgClear, nil, false)
        }
        // Text cells: bright glyph on transparent background
        return (cgClear, cgWhite, full.2, false)
    }
}
