import AppKit
import SwiftUI

/// A transparent NSView overlay used during the `cursor` compose mode.
///
/// Captures both mouse clicks (to position the typing cursor) and key
/// events (to write the targeted cell, navigate, and submit). Renders a
/// yellow rectangle around the cell currently under the cursor.
struct CursorOverlay: NSViewRepresentable {
    let rows: Int
    let cols: Int
    let layout: BoardLayout
    let cursor: BoardCoordinate?
    let onCursorChange: (BoardCoordinate?) -> Void
    let onWriteCell: (Int, Int, Int) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void
    let onInvalidInput: () -> Void

    func makeNSView(context: Context) -> CursorInteractionView {
        let view = CursorInteractionView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: CursorInteractionView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: CursorInteractionView) {
        view.rows = rows
        view.cols = cols
        view.layout = layout
        view.cursor = cursor
        view.onCursorChange = onCursorChange
        view.onWriteCell = onWriteCell
        view.onSubmit = onSubmit
        view.onCancel = onCancel
        view.onInvalidInput = onInvalidInput
        view.needsDisplay = true
    }
}

final class CursorInteractionView: NSView {
    var rows: Int = 6
    var cols: Int = 22
    /// Snapshot of the current board layout, kept in sync by the host so
    /// word-deletion can detect whitespace boundaries.
    var layout: BoardLayout = []
    var cursor: BoardCoordinate? {
        didSet { needsDisplay = true }
    }
    var onCursorChange: ((BoardCoordinate?) -> Void)?
    var onWriteCell: ((Int, Int, Int) -> Void)?
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onInvalidInput: (() -> Void)?

    // Layout constants — must match AnimatedBoardView / FreeformInteractionView.
    private let cellWidth: CGFloat = 26
    private let cellHeight: CGFloat = 34
    private let columnSpacing: CGFloat = 3
    private let rowSpacing: CGFloat = 6
    private let splitLineHeight: CGFloat = 0.5
    private let boardPadding: CGFloat = 4
    private var cellTotalHeight: CGFloat { cellHeight + splitLineHeight }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    // MARK: - Hit testing

    private func boardCell(at windowPoint: NSPoint) -> BoardCoordinate? {
        let local = convert(windowPoint, from: nil)
        let x = local.x - boardPadding
        let y = local.y - boardPadding
        guard x >= 0, y >= 0 else { return nil }
        let col = Int(x / (cellWidth + columnSpacing))
        let row = Int(y / (cellTotalHeight + rowSpacing))
        guard row >= 0, row < rows, col >= 0, col < cols else { return nil }
        return BoardCoordinate(row: row, col: col)
    }

    private func cellRect(for coord: BoardCoordinate) -> NSRect {
        let x = boardPadding + CGFloat(coord.col) * (cellWidth + columnSpacing)
        let y = boardPadding + CGFloat(coord.row) * (cellTotalHeight + rowSpacing)
        return NSRect(x: x, y: y, width: cellWidth, height: cellTotalHeight)
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        // Always reclaim first responder on click so subsequent keystrokes
        // route to us (e.g. after the user clicked a SwiftUI button).
        window?.makeFirstResponder(self)
        guard let coord = boardCell(at: event.locationInWindow) else { return }
        cursor = coord
        onCursorChange?(coord)
    }

    // MARK: - Key handling

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let arrowMods = mods.subtracting([.numericPad, .function])

        // ⌘+Return → submit
        if event.keyCode == 36, mods.contains(.command) {
            onSubmit?()
            return
        }

        // Escape: first press deselects the current cell; a second press
        // (with no cell selected) exits compose mode.
        if event.keyCode == 53 {
            if cursor != nil {
                cursor = nil
                onCursorChange?(nil)
            } else {
                onCancel?()
            }
            return
        }

        // Plain Return → ignored per spec (no submit, no glyph)
        if event.keyCode == 36 { return }

        // ⌘+Left / ⌘+Right behave as Home / End respectively.
        if arrowMods == .command {
            switch event.keyCode {
            case 123: jumpToRowEdge(end: false); return  // ⌘+Left → Home
            case 124: jumpToRowEdge(end: true); return   // ⌘+Right → End
            default: break
            }
        }

        // ⌥+Left / ⌥+Right jump to word boundaries.
        if arrowMods == .option {
            switch event.keyCode {
            case 123: jumpWord(forward: false); return  // start of previous word
            case 124: jumpWord(forward: true); return   // one past end of next word
            default: break
            }
        }

        // Arrow / Home / End keys (no modifier) → move cursor without mutating
        if arrowMods.isEmpty {
            switch event.keyCode {
            case 123: moveHorizontally(by: -1); return  // left
            case 124: moveHorizontally(by: +1); return  // right
            case 125: moveCursor(dRow: +1, dCol: 0); return  // down
            case 126: moveCursor(dRow: -1, dCol: 0); return  // up
            case 115: jumpToRowEdge(end: false); return  // Home
            case 119: jumpToRowEdge(end: true); return   // End
            default: break
            }
        }

        // ⌥+Backspace → delete previous word
        if event.keyCode == 51, mods.contains(.option) {
            deleteWord(forward: false)
            return
        }

        // Backspace (delete) → clear current cell, move cursor left.
        // At column 0, wrap to the last column of the previous row.
        if event.keyCode == 51 {
            guard let coord = cursor else { return }
            onWriteCell?(coord.row, coord.col, 0)
            let next: BoardCoordinate
            if coord.col > 0 {
                next = BoardCoordinate(row: coord.row, col: coord.col - 1)
            } else if coord.row > 0 {
                next = BoardCoordinate(row: coord.row - 1, col: cols - 1)
            } else {
                return  // already at (0, 0) — nothing to move to
            }
            cursor = next
            onCursorChange?(next)
            return
        }

        // ⌥+Forward Delete → delete next word
        if event.keyCode == 117, mods.contains(.option) {
            deleteWord(forward: true)
            return
        }

        // Forward delete → clear current cell, cursor stays
        if event.keyCode == 117 {
            guard let coord = cursor else { return }
            onWriteCell?(coord.row, coord.col, 0)
            return
        }

        // Tab → cycle through color chip codes 63…71
        if event.keyCode == 48 {
            guard let coord = cursor else { return }
            // Need the live layout to know the current code. We don't track
            // it here; instead, we always advance by reading from the
            // host's mutation: emit a special token so the host can compute
            // the next chip. To keep the overlay self-contained, we cycle
            // based on the displayed code we last wrote — but simpler is:
            // signal +1 step on the chip range using a sentinel.
            //
            // Practical implementation: we delegate via onWriteCell with
            // a code computed from the previously cached current code.
            // Because we don't have direct access, we instead track the
            // current chip index here.
            tabChip(at: coord)
            return
        }

        // Otherwise: try to map the typed character to a Vestaboard code.
        guard let chars = event.charactersIgnoringModifiers, let first = chars.first else {
            return
        }
        guard let coord = cursor else {
            // No cursor placed yet — ignore (no shake; user hasn't started).
            return
        }
        if let code = CharacterCodeMap.code(forKeystroke: first) {
            onWriteCell?(coord.row, coord.col, code)
            advanceCursorAfterWrite(from: coord)
        } else {
            onInvalidInput?()
        }
    }

    // MARK: - Cursor movement helpers

    /// Horizontal movement with row wrapping: stepping past the right edge
    /// jumps to the start of the next row; stepping past the left edge
    /// jumps to the end of the previous row. Clamped at the first/last cell
    /// of the board.
    private func moveHorizontally(by delta: Int) {
        guard let coord = cursor else {
            let origin = BoardCoordinate(row: 0, col: 0)
            cursor = origin
            onCursorChange?(origin)
            return
        }
        var newRow = coord.row
        var newCol = coord.col + delta
        if newCol >= cols {
            newCol = 0
            newRow += 1
            if newRow >= rows {
                newRow = rows - 1
                newCol = cols - 1
            }
        } else if newCol < 0 {
            newCol = cols - 1
            newRow -= 1
            if newRow < 0 {
                newRow = 0
                newCol = 0
            }
        }
        let next = BoardCoordinate(row: newRow, col: newCol)
        guard next != coord else { return }
        cursor = next
        onCursorChange?(next)
    }

    /// Home / End: jump to the start (`end: false`) or last column
    /// (`end: true`) of the current row. With no cursor placed yet, drops
    /// the cursor at the corresponding edge of row 0.
    private func jumpToRowEdge(end: Bool) {
        let row = cursor?.row ?? 0
        let col = end ? cols - 1 : 0
        let next = BoardCoordinate(row: row, col: col)
        guard cursor != next else { return }
        cursor = next
        onCursorChange?(next)
    }

    private func moveCursor(dRow: Int, dCol: Int) {
        // No cursor placed yet: an arrow press drops it at the first cell.
        guard let coord = cursor else {
            let origin = BoardCoordinate(row: 0, col: 0)
            cursor = origin
            onCursorChange?(origin)
            return
        }
        let newRow = max(0, min(rows - 1, coord.row + dRow))
        let newCol = max(0, min(cols - 1, coord.col + dCol))
        let next = BoardCoordinate(row: newRow, col: newCol)
        guard next != coord else { return }
        cursor = next
        onCursorChange?(next)
    }

    private func advanceCursorAfterWrite(from coord: BoardCoordinate) {
        var nextCol = coord.col + 1
        var nextRow = coord.row
        if nextCol >= cols {
            nextCol = 0
            nextRow += 1
            if nextRow >= rows {
                // End of board: stop at the last cell.
                nextRow = rows - 1
                nextCol = cols - 1
            }
        }
        let next = BoardCoordinate(row: nextRow, col: nextCol)
        cursor = next
        onCursorChange?(next)
    }

    // MARK: - Word deletion

    /// Word boundary: blank cells (code 0) and color chips (63–71) count
    /// as whitespace and are never cleared by ⌥+Backspace / ⌥+Delete.
    private func isWhitespace(_ code: Int) -> Bool {
        code == 0 || (63...71).contains(code)
    }

    private func code(at coord: BoardCoordinate) -> Int {
        guard coord.row >= 0, coord.row < layout.count else { return 0 }
        let row = layout[coord.row]
        guard coord.col >= 0, coord.col < row.count else { return 0 }
        return row[coord.col]
    }

    /// Step one cell back (`forward: false`) or forward (`forward: true`)
    /// with row wrapping. Returns nil at the board edge.
    private func step(_ coord: BoardCoordinate, forward: Bool) -> BoardCoordinate? {
        if forward {
            if coord.col < cols - 1 {
                return BoardCoordinate(row: coord.row, col: coord.col + 1)
            }
            if coord.row < rows - 1 {
                return BoardCoordinate(row: coord.row + 1, col: 0)
            }
            return nil
        } else {
            if coord.col > 0 {
                return BoardCoordinate(row: coord.row, col: coord.col - 1)
            }
            if coord.row > 0 {
                return BoardCoordinate(row: coord.row - 1, col: cols - 1)
            }
            return nil
        }
    }

    /// Deletes one word in the given direction.
    /// Phase 1: skip over whitespace adjacent to the cursor (preserved).
    /// Phase 2: clear contiguous word characters until the next whitespace
    /// boundary or the board edge.
    /// On backward deletion, the cursor lands on the boundary (or (0, 0)
    /// at the start of the board); on forward deletion it stays put.
    private func deleteWord(forward: Bool) {
        guard let start = cursor else { return }
        var pos = start

        // Phase 1: walk through whitespace without clearing.
        while isWhitespace(code(at: pos)) {
            guard let next = step(pos, forward: forward) else {
                if !forward {
                    cursor = pos
                    onCursorChange?(pos)
                }
                return
            }
            pos = next
        }

        // Phase 2: clear word characters until the next whitespace
        // boundary or the board edge.
        while !isWhitespace(code(at: pos)) {
            onWriteCell?(pos.row, pos.col, 0)
            guard let next = step(pos, forward: forward) else {
                // Hit the board edge mid-word — cursor lands on the cell
                // we just cleared (the first character of the word).
                if !forward {
                    cursor = pos
                    onCursorChange?(pos)
                }
                return
            }
            // Backward: if the next cell is whitespace, the cell we just
            // cleared was the first character of the word — land there.
            if !forward, isWhitespace(code(at: next)) {
                cursor = pos
                onCursorChange?(pos)
                return
            }
            pos = next
        }

        // Forward: cursor stays at the original position (matches plain
        // forward-delete). Backward case is handled inside the loop above.
    }

    // MARK: - Word navigation

    /// Jumps the cursor by one word in the given direction.
    /// - Forward: skip any whitespace under the cursor, then walk through
    ///   the word, landing on the cell one past its last character (the
    ///   first whitespace cell after the word, or the last cell on the
    ///   board if the word runs to the end).
    /// - Backward: step back one cell, skip preceding whitespace, then
    ///   walk back to the first character of that word.
    private func jumpWord(forward: Bool) {
        guard let start = cursor else {
            let origin = BoardCoordinate(row: 0, col: 0)
            cursor = origin
            onCursorChange?(origin)
            return
        }

        if forward {
            var pos = start
            // Skip whitespace at/after the cursor.
            while isWhitespace(code(at: pos)) {
                guard let next = step(pos, forward: true) else {
                    cursor = pos
                    onCursorChange?(pos)
                    return
                }
                pos = next
            }
            // Walk through the word.
            while !isWhitespace(code(at: pos)) {
                guard let next = step(pos, forward: true) else {
                    // Word ran to the end of the board — clamp.
                    cursor = pos
                    onCursorChange?(pos)
                    return
                }
                pos = next
            }
            cursor = pos
            onCursorChange?(pos)
        } else {
            // Step back at least one cell — skipping the cell currently
            // under the cursor — so being on the first char of a word
            // jumps to the previous word.
            guard var pos = step(start, forward: false) else {
                return  // already at (0, 0)
            }
            // Skip whitespace.
            while isWhitespace(code(at: pos)) {
                guard let prev = step(pos, forward: false) else {
                    cursor = pos
                    onCursorChange?(pos)
                    return
                }
                pos = prev
            }
            // Walk back to the first character of this word.
            while let prev = step(pos, forward: false), !isWhitespace(code(at: prev)) {
                pos = prev
            }
            cursor = pos
            onCursorChange?(pos)
        }
    }

    /// Tracks the most recently chosen chip code per cell so Tab cycles
    /// monotonically. Resets when the cell is overwritten by a glyph.
    private var chipState: [BoardCoordinate: Int] = [:]

    private func tabChip(at coord: BoardCoordinate) {
        let last = chipState[coord]
        let next: Int
        if let last, last >= 63 && last < 71 {
            next = last + 1
        } else if last == 71 {
            next = 63
        } else {
            next = 63
        }
        chipState[coord] = next
        onWriteCell?(coord.row, coord.col, next)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let coord = cursor else { return }
        let rect = cellRect(for: coord).insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        path.lineWidth = 2
        NSColor.systemYellow.setStroke()
        path.stroke()
    }
}
