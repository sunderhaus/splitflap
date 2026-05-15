import SwiftUI

/// Renders a Vestaboard as a grid of styled flap cells.
///
/// The board is drawn at a fixed intrinsic size and then scaled to fit
/// the available space while preserving the 22:6 aspect ratio.
struct BoardView: View {
    let boardState: BoardState
    /// When true, renders with an inverted palette optimised for WidgetKit's
    /// vibrant (monochrome) rendering mode.
    var isVibrant: Bool = false
    /// Optional override for the cell background (used by the widget to apply
    /// a brighter palette that survives compositor fading).
    var cellBackground: Color? = nil
    /// Override for the board frame colour (defaults to the app's dark palette).
    var boardBackground: Color = CharacterCodeMap.boardBackground

    /// Base cell dimensions (used at 1× scale)
    private let cellWidth: CGFloat = 26
    private let cellHeight: CGFloat = 34
    /// Spacing between columns (~1/4" proportional to cell size)
    private let columnSpacing: CGFloat = 3
    /// Spacing between rows (~1/2" proportional to cell size)
    private let rowSpacing: CGFloat = 6

    var body: some View {
        VStack(spacing: rowSpacing) {
            ForEach(0..<boardState.rows, id: \.self) { row in
                HStack(spacing: columnSpacing) {
                    ForEach(0..<boardState.columns, id: \.self) { col in
                        let code = boardState.layout[row][col]
                        FlapCellView(
                            code: code,
                            width: cellWidth,
                            height: cellHeight,
                            isVibrant: isVibrant,
                            cellBackground: cellBackground
                        )
                    }
                }
            }
        }
        .padding(4)
        .background(boardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .fixedSize()
    }
}

/// A single flap cell on the Vestaboard.
///
/// Each cell is drawn as two halves with a thin horizontal split line
/// across the midpoint, mimicking the physical split-flap mechanism.
struct FlapCellView: View {
    let code: Int
    let width: CGFloat
    let height: CGFloat
    /// When true, renders with an inverted palette optimised for WidgetKit's
    /// vibrant (monochrome) rendering mode.
    var isVibrant: Bool = false
    /// Optional override for the cell background (used by the widget to apply
    /// a brighter palette that survives compositor fading). Only applies to
    /// non-color-chip cells in non-vibrant mode.
    var cellBackground: Color? = nil

    /// Color of the split line between the two flap halves
    private let splitLineColor = Color(white: 0.04)
    /// Thickness of the split line
    private let splitLineHeight: CGFloat = 0.5

    var body: some View {
        let display = isVibrant
            ? CharacterCodeMap.display(for: code, vibrant: true)
            : CharacterCodeMap.display(for: code)
        let bg = (!isVibrant && !display.isColorChip && cellBackground != nil)
            ? cellBackground!
            : display.background

        ZStack {
            if isVibrant {
                // Only render a background for color chips (which carry luminance info).
                // Blank and text cells emit no Color view at all — even Color.clear
                // can be composited as an opaque grey fill in WidgetKit's vibrant pipeline.
                if display.isColorChip {
                    bg
                }
            } else {
                // Background: two halves with a subtle brightness difference
                VStack(spacing: 0) {
                    // Top half — slightly lighter
                    bg
                        .brightness(0.03)
                        .frame(height: height / 2)

                    // Split line
                    splitLineColor
                        .frame(height: splitLineHeight)

                    // Bottom half — slightly darker
                    bg
                        .brightness(-0.02)
                        .frame(height: height / 2)
                }
            }

            // Glyph on top of both halves
            if let glyph = display.glyph {
                Text(glyph)
                    .font(.system(size: height * 0.65, weight: .bold, design: .monospaced))
                    .foregroundStyle(display.foreground)
                    .minimumScaleFactor(0.5)
            }
        }
        .frame(width: width, height: height + splitLineHeight)
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

#Preview("Flagship - Hello World") {
    BoardView(boardState: .snapshot)
        .frame(width: 660, height: 240)
        .padding()
        .background(.black)
}

#Preview("Flagship - Color Bars") {
    let layout: BoardLayout = (63...68).map { code in
        Array(repeating: code, count: 22)
    }
    let state = BoardState(rows: 6, columns: 22, layout: layout)
    BoardView(boardState: state)
        .frame(width: 660, height: 240)
        .padding()
        .background(.black)
}
