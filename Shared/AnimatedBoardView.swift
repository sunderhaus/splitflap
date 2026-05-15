import SwiftUI

/// Renders the Vestaboard grid with a split-flap cycling animation.
///
/// Instead of 132 individual SwiftUI views, the entire board is drawn in a
/// single `Canvas` using immediate-mode `GraphicsContext` calls.  This
/// eliminates per-view diffing and compositing overhead, keeping the animation
/// smooth even when every cell is flipping simultaneously.
///
/// `TimelineView(.animation)` drives frame-accurate updates; the 3D flap
/// rotation is approximated by a vertical scale transform in the Canvas.
struct AnimatedBoardView: View {
    let targetState: BoardState
    var animator: BoardAnimator
    /// When `true`, transitions skip the pre-transition chime and its lead-time
    /// delay.  Used during compose-mode live previews.
    var quietTransitions: Bool = false
    /// When `true`, each cell flips exactly once to the target instead of
    /// cycling through the full flap sequence.
    var directTransitions: Bool = false
    /// Called when the user double-clicks the secret trigger cell (row 0, col 1).
    var onSecretTap: (() -> Void)? = nil

    // MARK: - Layout constants (must match FlapCellView / BoardView)

    private let cellWidth: CGFloat = 26
    private let cellHeight: CGFloat = 34
    private let columnSpacing: CGFloat = 3
    private let rowSpacing: CGFloat = 6
    private let splitLineHeight: CGFloat = 0.5
    private let boardPadding: CGFloat = 4
    private let cellCornerRadius: CGFloat = 2

    private let splitLineColor = Color(white: 0.04)

    /// Total height of one cell including the split line.
    private var cellTotalHeight: CGFloat { cellHeight + splitLineHeight }

    /// Compute the intrinsic size of the full board grid.
    private func gridSize(rows: Int, cols: Int) -> CGSize {
        CGSize(
            width:  CGFloat(cols) * cellWidth  + CGFloat(max(cols - 1, 0)) * columnSpacing + boardPadding * 2,
            height: CGFloat(rows) * cellTotalHeight + CGFloat(max(rows - 1, 0)) * rowSpacing  + boardPadding * 2
        )
    }

    // MARK: - Body

    var body: some View {
        let rows = animator.cells.count
        let cols = animator.cells.first?.count ?? 0
        let size = gridSize(rows: rows, cols: cols)
        let flipInterval = animator.flipInterval

        // Drive the timeline directly from the animator so that external calls
        // to advanceCell() (e.g. interactive gestures) activate it without
        // needing a boardState change.
        TimelineView(.animation(paused: !animator.isAnimating)) { context in
            let _ = animator.advanceFrame(to: context.date)

            // Snapshot the cells array once per frame so the Canvas closure
            // captures a stable value-type copy (no further @Observable hits).
            let cellSnapshot = animator.cells

            Canvas { gfx, _ in
                Self.drawBoard(
                    in: gfx,
                    cells: cellSnapshot,
                    flipInterval: flipInterval,
                    cellWidth: cellWidth,
                    cellHeight: cellHeight,
                    cellTotalHeight: cellTotalHeight,
                    columnSpacing: columnSpacing,
                    rowSpacing: rowSpacing,
                    splitLineHeight: splitLineHeight,
                    boardPadding: boardPadding,
                    cellCornerRadius: cellCornerRadius,
                    splitLineColor: splitLineColor
                )
            }
            .frame(width: size.width, height: size.height)
        }
        .background(CharacterCodeMap.boardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .fixedSize()
        // Secret double-click on the second cell (row 0, col 1).
        .overlay(alignment: .topLeading) {
            if let action = onSecretTap {
                Color.clear
                    .frame(width: cellWidth, height: cellTotalHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, perform: action)
                    .offset(
                        x: boardPadding + 1 * (cellWidth + columnSpacing),
                        y: boardPadding
                    )
            }
        }
        .onChange(of: targetState) { _, newState in
            animator.transition(to: newState, quiet: quietTransitions, direct: directTransitions)
        }
    }

    // MARK: - Canvas drawing

    /// Layout geometry for a single cell, pre-computed once per frame.
    private struct CellLayout {
        let cellWidth: CGFloat
        let halfHeight: CGFloat
        let splitLineHeight: CGFloat
        let cellCornerRadius: CGFloat
        let splitLineColor: Color
    }

    /// Draws the entire board in a single pass.
    private static func drawBoard(
        in gfx: GraphicsContext,
        cells: [[BoardAnimator.CellState]],
        flipInterval: TimeInterval,
        cellWidth: CGFloat,
        cellHeight: CGFloat,
        cellTotalHeight: CGFloat,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        splitLineHeight: CGFloat,
        boardPadding: CGFloat,
        cellCornerRadius: CGFloat,
        splitLineColor: Color
    ) {
        let halfHeight = cellHeight / 2
        let glyphSize = cellHeight * 0.65
        let layout = CellLayout(
            cellWidth: cellWidth,
            halfHeight: halfHeight,
            splitLineHeight: splitLineHeight,
            cellCornerRadius: cellCornerRadius,
            splitLineColor: splitLineColor
        )

        // Collect only the character codes visible this frame,
        // then resolve just those — avoids resolving all 66 codes every frame.
        var neededCodes = Set<Int>()
        for row in cells {
            for cell in row {
                neededCodes.insert(cell.displayedCode)
                if cell.phase == .flipping {
                    if cell.directFlip {
                        neededCodes.insert(cell.targetCode)
                    } else if cell.reversing {
                        neededCodes.insert(FlapSequence.previous(before: cell.displayedCode))
                    } else {
                        neededCodes.insert(FlapSequence.next(after: cell.displayedCode))
                    }
                }
            }
        }

        var resolvedGlyphs: [Int: GraphicsContext.ResolvedText] = [:]
        resolvedGlyphs.reserveCapacity(neededCodes.count)
        let font = Font.system(size: glyphSize, weight: .bold, design: .monospaced)
        for code in neededCodes {
            let display = CharacterCodeMap.display(for: code)
            guard let glyph = display.glyph else { continue }
            resolvedGlyphs[code] = gfx.resolve(
                Text(glyph).font(font).foregroundStyle(display.foreground)
            )
        }

        for row in cells.indices {
            for col in cells[row].indices {
                let cell = cells[row][col]
                let x = boardPadding + CGFloat(col) * (cellWidth + columnSpacing)
                let y = boardPadding + CGFloat(row) * (cellTotalHeight + rowSpacing)
                let rect = CGRect(x: x, y: y, width: cellWidth, height: cellTotalHeight)

                let progress = BoardAnimator.flipProgress(for: cell, flipInterval: flipInterval)

                if progress > 0 {
                    // Compute TO code: direct flips go straight to target;
                    // sequence flips advance/reverse through FlapSequence.
                    let toCode: Int
                    if cell.directFlip {
                        toCode = cell.targetCode
                    } else if cell.reversing {
                        toCode = FlapSequence.previous(before: cell.displayedCode)
                    } else {
                        toCode = FlapSequence.next(after: cell.displayedCode)
                    }
                    drawFlippingCell(
                        in: gfx,
                        fromCode: cell.displayedCode,
                        toCode: toCode,
                        progress: progress,
                        rect: rect,
                        layout: layout,
                        glyphs: resolvedGlyphs,
                        isLastStep: cell.stepsRemaining <= 1,
                        reversing: cell.reversing
                    )
                } else {
                    drawStaticCell(
                        in: gfx,
                        code: cell.displayedCode,
                        rect: rect,
                        layout: layout,
                        glyphs: resolvedGlyphs
                    )
                }
            }
        }
    }

    // MARK: - Static cell

    /// Draws a cell at rest (not flipping).
    private static func drawStaticCell(
        in gfx: GraphicsContext,
        code: Int,
        rect: CGRect,
        layout: CellLayout,
        glyphs: [Int: GraphicsContext.ResolvedText]
    ) {
        let display = CharacterCodeMap.display(for: code)

        // Background
        let bgPath = RoundedRectangle(cornerRadius: layout.cellCornerRadius).path(in: rect)
        gfx.fill(bgPath, with: .color(display.background))

        // Top-half brightness / bottom-half darken
        let topRect = CGRect(x: rect.minX, y: rect.minY, width: layout.cellWidth, height: layout.halfHeight)
        gfx.fill(Path(topRect), with: .color(.white.opacity(0.03)))
        let botY = rect.minY + layout.halfHeight + layout.splitLineHeight
        let botRect = CGRect(x: rect.minX, y: botY, width: layout.cellWidth, height: layout.halfHeight)
        gfx.fill(Path(botRect), with: .color(.black.opacity(0.02)))

        // Glyph
        if let resolved = glyphs[code] {
            gfx.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY))
        }

        // Split line — drawn last so the physical gap is visible through the
        // character, matching the real board where each letter is printed on
        // two separate flap halves with a gap between them.
        let splitRect = CGRect(x: rect.minX, y: rect.minY + layout.halfHeight,
                               width: layout.cellWidth, height: layout.splitLineHeight)
        gfx.fill(Path(splitRect), with: .color(layout.splitLineColor))
    }

    // MARK: - Flipping cell (the real split-flap mechanic)

    /// Draws a cell mid-flip with three layers:
    ///
    /// 1. **Static TO-char top half** — revealed as the top flap falls away.
    /// 2. **Static FROM-char bottom half** — visible until the settling flap covers it.
    /// 3. **Animated flap** —
    ///    - Phase 1 (progress 0…0.5): FROM-char's top half compresses toward the
    ///      hinge (midline), simulating the physical flap folding forward.
    ///    - Phase 2 (progress 0.5…1): TO-char's bottom half expands downward from
    ///      the hinge, simulating the back of the flap settling into place.
    ///
    /// When `isLastStep` is true (single-cell interactive advance), higher-fidelity
    /// physics curves are used: a cosine gravity fall and a spring-bounce settle.
    private static func drawFlippingCell(
        in gfx: GraphicsContext,
        fromCode: Int,
        toCode: Int,
        progress: Double,
        rect: CGRect,
        layout: CellLayout,
        glyphs: [Int: GraphicsContext.ResolvedText],
        isLastStep: Bool = false,
        reversing: Bool = false
    ) {
        let fromDisplay = CharacterCodeMap.display(for: fromCode)
        let toDisplay   = CharacterCodeMap.display(for: toCode)

        let x = rect.minX
        let y = rect.minY
        let w = layout.cellWidth
        let hh = layout.halfHeight
        let slh = layout.splitLineHeight

        let hingeY    = y + hh
        let topRect   = CGRect(x: x, y: y, width: w, height: hh)
        let botRect   = CGRect(x: x, y: hingeY + slh, width: w, height: hh)
        let splitRect = CGRect(x: x, y: hingeY, width: w, height: slh)
        let glyphCenter = CGPoint(x: rect.midX, y: rect.midY)

        if !reversing {
            // ---- Forward: TO top (behind falling flap), FROM bottom (behind settling flap) ----
            drawCharacterHalf(in: gfx, code: toCode, display: toDisplay,
                              clipRect: topRect, glyphCenter: glyphCenter, glyphs: glyphs)
            drawCharacterHalf(in: gfx, code: fromCode, display: fromDisplay,
                              clipRect: botRect, glyphCenter: glyphCenter, glyphs: glyphs)
        } else {
            // ---- Reverse: FROM top (behind rising top flap), TO bottom (behind rising bottom flap) ----
            drawCharacterHalf(in: gfx, code: fromCode, display: fromDisplay,
                              clipRect: topRect, glyphCenter: glyphCenter, glyphs: glyphs)
            drawCharacterHalf(in: gfx, code: toCode, display: toDisplay,
                              clipRect: botRect, glyphCenter: glyphCenter, glyphs: glyphs)
        }

        // ---- Split line ----
        gfx.fill(Path(splitRect), with: .color(layout.splitLineColor))

        // ---- Layer 3: Animated flap ----
        if reversing {
            // Reverse animation: two flaps RISE instead of fall.
            // Phase 1 (progress 0…0.5): FROM bottom half rises back up to hingeY.
            // Phase 2 (progress 0.5…1): FROM top half rises back up away from hingeY.
            if progress < 0.5 {
                let t = progress * 2
                let flapScale = isLastStep
                    ? CGFloat(cos(t * .pi / 2))      // gravity-like deceleration rising
                    : CGFloat(1.0 - t)               // linear for speed
                guard flapScale > 0.005 else { return }

                var ctx = gfx
                ctx.clip(to: Path(botRect))
                let flapHingeY = botRect.minY
                ctx.translateBy(x: 0, y: flapHingeY)
                ctx.scaleBy(x: 1, y: flapScale)
                ctx.translateBy(x: 0, y: -flapHingeY)
                ctx.fill(Path(rect), with: .color(fromDisplay.background))
                if let resolved = glyphs[fromCode] { ctx.draw(resolved, at: glyphCenter) }

                let shadowIntensity = Double(0.3 * flapScale)
                gfx.fill(Path(CGRect(x: x, y: hingeY + slh, width: w, height: 3)),
                         with: .color(.black.opacity(shadowIntensity)))
            } else {
                let t = (progress - 0.5) * 2
                let flapScale = isLastStep
                    ? CGFloat(cos(t * .pi / 2))
                    : CGFloat(1.0 - t)
                guard flapScale > 0.005 else { return }

                var ctx = gfx
                ctx.clip(to: Path(topRect))
                ctx.translateBy(x: 0, y: hingeY)
                ctx.scaleBy(x: 1, y: flapScale)
                ctx.translateBy(x: 0, y: -hingeY)
                ctx.fill(Path(rect), with: .color(fromDisplay.background))
                if let resolved = glyphs[fromCode] { ctx.draw(resolved, at: glyphCenter) }

                let shadowIntensity = Double(0.15 * flapScale)
                gfx.fill(Path(CGRect(x: x, y: hingeY + slh, width: w, height: 2)),
                         with: .color(.black.opacity(shadowIntensity)))
            }
            return
        }

        // ---- Forward animation (original) ----
        if progress < 0.5 {
            // Phase 1 — FROM char's top half folds down toward the hinge.
            let t = progress * 2  // 0…1 within phase

            let flapScale: CGFloat
            if isLastStep {
                // Cosine curve: physically accurate gravity.
                // Near horizontal the torque is small (slow start);
                // it accelerates as the card approaches vertical.
                flapScale = CGFloat(cos(t * .pi / 2))
            } else {
                // Fast cubic — keeps rapid multi-cell transitions snappy.
                flapScale = CGFloat((1 - t) * (1 - t) * (1 - t))
            }
            guard flapScale > 0.005 else { return }

            var ctx = gfx
            ctx.clip(to: Path(topRect))
            ctx.translateBy(x: 0, y: hingeY)
            ctx.scaleBy(x: 1, y: flapScale)
            ctx.translateBy(x: 0, y: -hingeY)

            ctx.fill(Path(rect), with: .color(fromDisplay.background))
            if let resolved = glyphs[fromCode] {
                ctx.draw(resolved, at: glyphCenter)
            }

            // Shadow grows as the flap approaches edge-on.
            // In hi-fi mode, use a sinusoidal peak for a more natural arc.
            let shadowIntensity: Double = isLastStep
                ? Double(0.45 * sin(CGFloat(t) * .pi / 2))  // peaks at edge-on
                : Double(0.3 * (1 - flapScale))
            let shadowH: CGFloat = isLastStep ? 4 : 3
            let shadowRect = CGRect(x: x, y: hingeY + slh, width: w, height: shadowH)
            gfx.fill(Path(shadowRect), with: .color(.black.opacity(shadowIntensity)))

        } else {
            // Phase 2 — TO char's bottom half settles down from the hinge.
            let t = (progress - 0.5) * 2  // 0…1 within phase

            let flapScale: CGFloat
            if isLastStep {
                // Spring-bounce settle:
                // The flap snaps down briskly past the resting position
                // (overshoot) then springs back — mimicking the mechanical
                // rebound of a physical flap hitting the bottom stop.
                if t < 0.6 {
                    // Snap phase: ease-out acceleration to 112% of full height.
                    let snap = t / 0.6
                    flapScale = CGFloat(1.0 - pow(1.0 - snap, 3)) * 1.12
                } else {
                    // Rebound phase: ease back from 112% to 100%.
                    let recoil = CGFloat((t - 0.6) / 0.4)
                    flapScale = 1.12 - 0.12 * (1.0 - pow(1.0 - recoil, 2))
                }
            } else {
                // Fast ease-in-out — snappy for multi-cell transitions.
                let eased: Double = t < 0.5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t)
                flapScale = CGFloat(eased)
            }
            guard flapScale > 0.005 else { return }

            var ctx = gfx
            ctx.clip(to: Path(botRect))
            let flapHingeY = botRect.minY
            ctx.translateBy(x: 0, y: flapHingeY)
            ctx.scaleBy(x: 1, y: flapScale)
            ctx.translateBy(x: 0, y: -flapHingeY)

            ctx.fill(Path(rect), with: .color(toDisplay.background))
            if let resolved = glyphs[toCode] {
                ctx.draw(resolved, at: glyphCenter)
            }

            // Shadow fades as the flap covers the bottom half.
            let shadowIntensity: Double = isLastStep
                ? Double(0.35 * cos(CGFloat(t) * .pi / 2))  // starts bright, fades smoothly
                : Double(0.15 * (1 - flapScale))
            let shadowH: CGFloat = isLastStep ? 4 : 2
            let shadowRect = CGRect(x: x, y: hingeY + slh, width: w, height: shadowH)
            gfx.fill(Path(shadowRect), with: .color(.black.opacity(shadowIntensity)))
        }
    }

    // MARK: - Half-character helper

    /// Draws one half of a character (clipped to `clipRect`).
    /// Uses a simple rect fill (no rounded-rect path creation) since
    /// the corners are not visible in a half-cell region.
    private static func drawCharacterHalf(
        in gfx: GraphicsContext,
        code: Int,
        display: CharacterDisplay,
        clipRect: CGRect,
        glyphCenter: CGPoint,
        glyphs: [Int: GraphicsContext.ResolvedText]
    ) {
        var ctx = gfx
        ctx.clip(to: Path(clipRect))
        ctx.fill(Path(clipRect), with: .color(display.background))

        if let resolved = glyphs[code] {
            ctx.draw(resolved, at: glyphCenter)
        }
    }
}

// MARK: - Previews

#Preview("Animated Board – Idle") {
    AnimatedBoardView(
        targetState: .snapshot,
        animator: BoardAnimator(initialState: .snapshot)
    )
    .frame(width: 660, height: 240)
    .padding()
    .background(.black)
}
