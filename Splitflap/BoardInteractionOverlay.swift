import AppKit
import SwiftUI

/// A transparent NSView overlay that handles mouse interaction in manual mode.
///
/// - Left-click / drag: advances the hovered cell forward once immediately,
///   then keeps repeating every `flipInterval` seconds while held.
///   Moving to a new cell restarts the repeat timer on the new cell.
/// - Two-finger click (right-click): steps the clicked cell one position
///   backward in `FlapSequence`.
struct BoardInteractionOverlay: NSViewRepresentable {
    let rows: Int
    let cols: Int
    let onForwardCell: (Int, Int) -> Void
    let onReverseCell: (Int, Int) -> Void

    func makeNSView(context: Context) -> BoardInteractionView {
        let view = BoardInteractionView()
        view.rows = rows
        view.cols = cols
        view.onForwardCell = onForwardCell
        view.onReverseCell = onReverseCell
        return view
    }

    func updateNSView(_ nsView: BoardInteractionView, context: Context) {
        nsView.rows = rows
        nsView.cols = cols
        nsView.onForwardCell = onForwardCell
        nsView.onReverseCell = onReverseCell
    }
}

final class BoardInteractionView: NSView {
    var rows: Int = 6
    var cols: Int = 22
    var onForwardCell: ((Int, Int) -> Void)?
    var onReverseCell: ((Int, Int) -> Void)?

    // Layout constants — must match AnimatedBoardView / ContentView.
    private let cellWidth: CGFloat = 26
    private let cellHeight: CGFloat = 34
    private let columnSpacing: CGFloat = 3
    private let rowSpacing: CGFloat = 6
    private let splitLineHeight: CGFloat = 0.5
    private let boardPadding: CGFloat = 4
    private var cellTotalHeight: CGFloat { cellHeight + splitLineHeight }

    /// Repeat interval matching the flap animation duration.
    private let repeatInterval: TimeInterval = 0.150

    private var currentCell: (row: Int, col: Int)?
    private var repeatTimer: Timer?

    private var currentReverseCell: (row: Int, col: Int)?
    private var reverseTimer: Timer?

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

    // MARK: - Forward (left-click / drag)

    override func mouseDown(with event: NSEvent) {
        currentCell = boardCell(at: event.locationInWindow)
        fireForward()
        startRepeat()
    }

    override func mouseDragged(with event: NSEvent) {
        let newCell = boardCell(at: event.locationInWindow)
        guard let new = newCell else {
            currentCell = nil
            stopRepeat()
            return
        }
        // Only restart if we moved to a different cell.
        if let cur = currentCell, cur.row == new.row, cur.col == new.col { return }
        currentCell = new
        stopRepeat()
        fireForward()
        startRepeat()
    }

    override func mouseUp(with event: NSEvent) {
        currentCell = nil
        stopRepeat()
    }

    private func fireForward() {
        guard let (row, col) = currentCell else { return }
        onForwardCell?(row, col)
    }

    private func startRepeat() {
        repeatTimer = Timer.scheduledTimer(withTimeInterval: repeatInterval,
                                           repeats: true) { [weak self] _ in
            self?.fireForward()
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    // MARK: - Reverse (right-click / two-finger click hold + drag)

    override func rightMouseDown(with event: NSEvent) {
        currentReverseCell = boardCell(at: event.locationInWindow)
        fireReverse()
        startReverseRepeat()
        // Intentionally do NOT call super — prevents the system context menu.
    }

    override func rightMouseDragged(with event: NSEvent) {
        let newCell = boardCell(at: event.locationInWindow)
        guard let new = newCell else {
            currentReverseCell = nil
            stopReverseRepeat()
            return
        }
        if let cur = currentReverseCell, cur.row == new.row, cur.col == new.col { return }
        currentReverseCell = new
        stopReverseRepeat()
        fireReverse()
        startReverseRepeat()
    }

    override func rightMouseUp(with event: NSEvent) {
        currentReverseCell = nil
        stopReverseRepeat()
    }

    private func fireReverse() {
        guard let (row, col) = currentReverseCell else { return }
        onReverseCell?(row, col)
    }

    private func startReverseRepeat() {
        reverseTimer = Timer.scheduledTimer(withTimeInterval: repeatInterval,
                                            repeats: true) { [weak self] _ in
            self?.fireReverse()
        }
    }

    private func stopReverseRepeat() {
        reverseTimer?.invalidate()
        reverseTimer = nil
    }
}
