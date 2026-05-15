import Foundation
import Observation

/// Drives the split-flap animation for every cell on the board.
///
/// Each cell independently cycles **forward** through `FlapSequence` from its current
/// displayed code to its target code. Cells start with staggered delays and advance one
/// character per `flipInterval` seconds, producing the cascading mechanical effect of the
/// physical Vestaboard.
///
/// The view layer calls ``advanceFrame(to:)`` once per frame (via `TimelineView`) and
/// reads ``cells`` plus ``flipProgress(for:flipInterval:)`` to render.
@Observable
final class BoardAnimator {

    // MARK: - Per-cell state

    struct CellState {
        /// The character code at the **start** of the current flip.
        ///
        /// During a flip this is the FROM code; the TO code is derived
        /// from `displayedCode` via `next` (forward) or `previous` (reverse).
        /// The code advances only when a full flip interval elapses.
        var displayedCode: Int
        /// The final character code this cell is heading toward.
        var targetCode: Int
        /// How many steps remain (including the current in-progress flip).
        var stepsRemaining: Int
        /// Seconds to wait before this cell begins flipping.
        var delayRemaining: TimeInterval
        /// Accumulated time within the current single-flip cycle (0 … flipInterval).
        var flipElapsed: TimeInterval
        /// Current animation phase.
        var phase: Phase
        /// When `true` the cell is stepping backward through `FlapSequence`.
        var reversing: Bool
        /// When `true` the flip goes directly to `targetCode` instead of
        /// advancing through `FlapSequence`.  Used by `assignCell` and
        /// direct transitions.
        var directFlip: Bool = false

        enum Phase: Equatable {
            case idle       // at rest — no animation
            case waiting    // delay countdown before flipping begins
            case flipping   // actively cycling through characters
        }
    }

    // MARK: - Public state

    /// The full grid of cell animation states (rows × columns).
    private(set) var cells: [[CellState]] = []

    /// `true` while any cell has remaining work (waiting or flipping).
    var isAnimating: Bool {
        cells.contains { row in row.contains { $0.phase != .idle } }
    }

    // MARK: - Sound callback

    /// Called each frame tick with the number of flap steps that completed.
    ///
    /// Wire this up to a sound engine (e.g. `FlapSound.flaps(_:)`) so it
    /// can choose between a discrete click (count == 1) and a continuous
    /// shuffle texture (count >> 1).  The callback fires on the main thread.
    @ObservationIgnored
    var onFlaps: ((Int) -> Void)?

    /// Called on frame ticks where no flap steps completed (but animation is
    /// still running).  Lets the sound engine detect silence and wind down
    /// a looping shuffle texture.
    @ObservationIgnored
    var onIdle: (() -> Void)?

    /// Called when a mass board transition begins (before any flaps start).
    /// Use this to play a pre-transition chime or other cue.
    @ObservationIgnored
    var onTransitionStart: (() -> Void)?

    // MARK: - Timing parameters

    /// Duration of one character-to-character flip (seconds).
    /// ~120 ms gives each phase (falling / settling) roughly 3–4 frames at
    /// 60 fps — enough to clearly see the top flap fold down and the bottom
    /// flap settle, while still feeling brisk across the full sequence.
    let flipInterval: TimeInterval = 0.150

    /// Extra delay added to every cell when a chime precedes the transition.
    /// Gives the chime time to ring before any flaps begin moving.
    private let chimeLeadTime: TimeInterval = 0.5

    /// Timestamp of the last frame processed by ``advanceFrame(to:)``.
    /// Stored here so the view layer doesn't need its own `@State` date tracker.
    private var lastFrameDate: Date?

    // MARK: - Initialisation

    /// Create an animator pre-loaded with the given board state (no animation).
    init(initialState: BoardState) {
        jumpTo(initialState)
    }

    // MARK: - State transitions

    /// Instantly display `state` with no animation. Used for the initial load.
    func jumpTo(_ state: BoardState) {
        cells = state.layout.map { row in
            row.map { code in
                CellState(
                    displayedCode: code,
                    targetCode: code,
                    stepsRemaining: 0,
                    delayRemaining: 0,
                    flipElapsed: 0,
                    phase: .idle,
                    reversing: false
                )
            }
        }
    }

    /// Begin an animated transition to `newState`.
    ///
    /// Cells whose displayed code already matches the target remain idle. All others
    /// receive a staggered start delay based on their grid position plus a small random
    /// jitter to mimic the mechanical variance of real Vestaboard motors.
    ///
    /// - Parameter quiet: When `true`, skips the pre-transition chime and its
    ///   lead-time delay.  Used for live-preview updates (e.g. auto-format typing)
    ///   where a chime on every keystroke would be disruptive.
    /// - Parameter direct: When `true`, each cell flips exactly once to land on
    ///   the target code instead of cycling through every intermediate character
    ///   in `FlapSequence`.  Used for compose-mode previews.
    func transition(to newState: BoardState, quiet: Bool = false, direct: Bool = false) {
        // Safety: if animator hasn't been configured yet, just jump.
        guard !cells.isEmpty else {
            jumpTo(newState)
            return
        }

        // Reset frame tracking so the first frame after transition doesn't
        // carry a stale delta from the previous idle period.
        lastFrameDate = nil

        let extraDelay = quiet ? 0.0 : chimeLeadTime

        // Work on a local copy so that `cells` is written exactly once,
        // firing a single @Observable notification instead of one per mutation.
        var snapshot = cells

        for row in 0..<min(snapshot.count, newState.rows) {
            for col in 0..<min(snapshot[row].count, newState.columns) {
                let target = newState.layout[row][col]

                // Skip if the cell is already at or heading toward the target
                // (e.g. an assignCell flip is already in progress).
                guard snapshot[row][col].targetCode != target else { continue }

                let current = snapshot[row][col].displayedCode

                let steps: Int
                if direct {
                    // Single flap from the current character to the target.
                    steps = 1
                    snapshot[row][col].directFlip = true
                } else {
                    steps = FlapSequence.forwardSteps(from: current, to: target)
                }

                // Stagger: top-left starts first, ripple toward bottom-right.
                let baseDelay = Double(row) * 0.06 + Double(col) * 0.012
                let jitter = Double.random(in: 0...0.10)

                snapshot[row][col].targetCode = target
                snapshot[row][col].stepsRemaining = steps
                snapshot[row][col].delayRemaining = baseDelay + jitter + extraDelay
                snapshot[row][col].flipElapsed = 0
                snapshot[row][col].phase = .waiting
            }
        }

        cells = snapshot

        // Signal that a mass transition is about to begin.
        if !quiet, cells.contains(where: { row in row.contains { $0.phase != .idle } }) {
            onTransitionStart?()
        }
    }

    /// The board state each cell is heading toward
    /// if idle).  Use this to snapshot the board for caching.
    var targetBoardState: BoardState {
        let layout = cells.map { row in row.map { $0.targetCode } }
        return BoardState(rows: cells.count, columns: cells.first?.count ?? 0, layout: layout)
    }

    // MARK: - Interactive cell advance

    /// Advances the character at (row, col) one step forward in `FlapSequence`
    /// WITHOUT resetting any in-progress animation.
    ///
    /// Use this for interactive gestures where you want to queue an additional
    /// flip on a cell that may already be animating, rather than restarting it
    /// from scratch the way ``transition(to:)`` does.
    func advanceCell(row: Int, col: Int) {
        guard row < cells.count, col < cells[row].count else { return }
        var snapshot = cells
        let nextCode = FlapSequence.next(after: snapshot[row][col].targetCode)
        snapshot[row][col].targetCode = nextCode
        snapshot[row][col].stepsRemaining += 1
        snapshot[row][col].reversing = false
        if snapshot[row][col].phase == .idle {
            snapshot[row][col].phase = .flipping
            snapshot[row][col].flipElapsed = 0
        }
        cells = snapshot
    }

    // MARK: - Freeform cell assignment

    /// Character code used as the "from" state for direct transitions
    /// (matrix paste) — a white chip provides a bright visual cue.
    private static let highlightCode = 69  // white color chip

    /// Assigns `code` to (row, col) with a single flip from the cell's
    /// current displayed character to the target.  No intermediate
    /// characters or color chips — just one mechanical flap.
    func assignCell(row: Int, col: Int, code: Int) {
        guard row < cells.count, col < cells[row].count else { return }
        var snapshot = cells
        // Keep displayedCode as-is so the flip starts from the current flap.
        snapshot[row][col].targetCode = code
        snapshot[row][col].stepsRemaining = 1
        snapshot[row][col].delayRemaining = 0
        snapshot[row][col].flipElapsed = 0
        snapshot[row][col].phase = .flipping
        snapshot[row][col].reversing = false
        snapshot[row][col].directFlip = true
        cells = snapshot
    }

    /// Steps the character at (row, col) one position backward in `FlapSequence`,
    /// animating the flap rising instead of falling.
    func reverseCell(row: Int, col: Int) {
        guard row < cells.count, col < cells[row].count else { return }
        var snapshot = cells
        // Commit any in-progress forward animation so we start cleanly.
        if !snapshot[row][col].reversing && snapshot[row][col].stepsRemaining > 0 {
            snapshot[row][col].displayedCode = snapshot[row][col].targetCode
            snapshot[row][col].stepsRemaining = 0
            snapshot[row][col].flipElapsed = 0
        }
        let prevCode = FlapSequence.previous(before: snapshot[row][col].targetCode)
        snapshot[row][col].targetCode = prevCode
        snapshot[row][col].stepsRemaining += 1
        snapshot[row][col].reversing = true
        if snapshot[row][col].phase == .idle {
            snapshot[row][col].phase = .flipping
            snapshot[row][col].flipElapsed = 0
        }
        cells = snapshot
    }

    // MARK: - Frame update

    /// Called once per display frame from the `TimelineView` content closure.
    ///
    /// Computes the delta since the last frame and advances all cell states.
    /// On the very first call after a ``transition(to:)`` the delta is zero
    /// (no time has passed yet), which avoids a stale-delta jump.
    func advanceFrame(to date: Date) {
        if let last = lastFrameDate {
            let delta = date.timeIntervalSince(last)
            if delta > 0 {
                tick(deltaTime: delta)
            }
        }
        lastFrameDate = date
    }

    /// Advance the animation by `deltaTime` seconds.
    ///
    /// All mutations happen on a local copy of `cells`; the single write-back
    /// at the end fires exactly one `@Observable` notification per frame.
    private func tick(deltaTime: TimeInterval) {
        let dt = min(deltaTime, 0.1)
        var snapshot = cells
        var flapsLanded = 0

        for row in snapshot.indices {
            for col in snapshot[row].indices {
                switch snapshot[row][col].phase {
                case .idle:
                    continue

                case .waiting:
                    snapshot[row][col].delayRemaining -= dt
                    if snapshot[row][col].delayRemaining <= 0 {
                        snapshot[row][col].phase = .flipping
                        snapshot[row][col].flipElapsed = -snapshot[row][col].delayRemaining
                        snapshot[row][col].delayRemaining = 0
                        let before = snapshot[row][col].stepsRemaining
                        Self.advanceFlip(&snapshot[row][col], flipInterval: flipInterval, dt: 0)
                        flapsLanded += before - snapshot[row][col].stepsRemaining
                    }

                case .flipping:
                    let before = snapshot[row][col].stepsRemaining
                    Self.advanceFlip(&snapshot[row][col], flipInterval: flipInterval, dt: dt)
                    flapsLanded += before - snapshot[row][col].stepsRemaining
                }
            }
        }

        cells = snapshot

        // Report how many flaps landed this frame so the sound engine can
        // choose the right behavior: discrete click for 1–2, continuous
        // shuffle texture for mass transitions.
        if flapsLanded > 0 {
            onFlaps?(flapsLanded)
        } else {
            onIdle?()
        }
    }

    /// Core flip logic for a single cell.
    ///
    /// The character advances at the **end** of each full flip interval
    /// (not at the midpoint).  This means `displayedCode` is always the
    /// FROM code during the visual flip, and `next(after: displayedCode)`
    /// is the TO code — both are available for the split-flap drawing.
    private static func advanceFlip(_ cell: inout CellState, flipInterval: TimeInterval, dt: TimeInterval) {
        cell.flipElapsed += dt

        while cell.flipElapsed >= flipInterval && cell.stepsRemaining > 0 {
            if cell.directFlip {
                // Direct flip lands on targetCode in one step.
                cell.displayedCode = cell.targetCode
            } else if cell.reversing {
                cell.displayedCode = FlapSequence.previous(before: cell.displayedCode)
            } else {
                cell.displayedCode = FlapSequence.next(after: cell.displayedCode)
            }
            cell.stepsRemaining -= 1
            cell.flipElapsed -= flipInterval
        }

        if cell.stepsRemaining == 0 {
            cell.phase = .idle
            cell.flipElapsed = 0
            cell.displayedCode = cell.targetCode
            cell.reversing = false
            cell.directFlip = false
        }
    }

    // MARK: - Visual helpers

    /// Normalised flip progress (0…1) within the current single-character flip.
    static func flipProgress(for cell: CellState, flipInterval: TimeInterval) -> Double {
        guard cell.phase == .flipping else { return 0 }
        return min(cell.flipElapsed / flipInterval, 1.0)
    }
}
