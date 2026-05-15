import AppKit
import SwiftUI

/// A transparent NSView overlay that handles single-click cell assignment
/// during freeform composition mode.
///
/// Unlike `BoardInteractionOverlay`, this overlay does not repeat or handle
/// right-click — a single left-click assigns the currently selected character
/// code to the clicked cell.
struct FreeformOverlay: NSViewRepresentable {
    let rows: Int
    let cols: Int
    let onClickCell: (Int, Int) -> Void

    func makeNSView(context: Context) -> FreeformInteractionView {
        let view = FreeformInteractionView()
        view.rows = rows
        view.cols = cols
        view.onClickCell = onClickCell
        return view
    }

    func updateNSView(_ nsView: FreeformInteractionView, context: Context) {
        nsView.rows = rows
        nsView.cols = cols
        nsView.onClickCell = onClickCell
    }
}

final class FreeformInteractionView: NSView {
    var rows: Int = 6
    var cols: Int = 22
    var onClickCell: ((Int, Int) -> Void)?

    // Layout constants — must match AnimatedBoardView / BoardInteractionOverlay.
    private let cellWidth: CGFloat = 26
    private let cellHeight: CGFloat = 34
    private let columnSpacing: CGFloat = 3
    private let rowSpacing: CGFloat = 6
    private let splitLineHeight: CGFloat = 0.5
    private let boardPadding: CGFloat = 4
    private var cellTotalHeight: CGFloat { cellHeight + splitLineHeight }

    // Use top-left coordinate origin (matches SwiftUI / the board layout).
    override var isFlipped: Bool { true }

    // MARK: - Hit testing

    private func boardCell(at windowPoint: NSPoint) -> (row: Int, col: Int)? {
        let local = convert(windowPoint, from: nil)
        let x = local.x - boardPadding
        let y = local.y - boardPadding
        guard x >= 0, y >= 0 else { return nil }
        let col = Int(x / (cellWidth + columnSpacing))
        let row = Int(y / (cellTotalHeight + rowSpacing))
        guard row >= 0, row < rows, col >= 0, col < cols else { return nil }
        return (row, col)
    }

    /// Tracks the last painted cell so dragging across the same cell
    /// doesn't fire repeated callbacks.
    private var lastPaintedCell: (row: Int, col: Int)?

    // MARK: - Mouse handling

    override func mouseDown(with event: NSEvent) {
        guard let cell = boardCell(at: event.locationInWindow) else { return }
        lastPaintedCell = cell
        onClickCell?(cell.row, cell.col)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let cell = boardCell(at: event.locationInWindow) else {
            lastPaintedCell = nil
            return
        }
        // Only fire when entering a new cell.
        if let last = lastPaintedCell, last.row == cell.row, last.col == cell.col { return }
        lastPaintedCell = cell
        onClickCell?(cell.row, cell.col)
    }

    override func mouseUp(with event: NSEvent) {
        lastPaintedCell = nil
    }
}
