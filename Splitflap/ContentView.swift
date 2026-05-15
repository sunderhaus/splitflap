import SwiftUI
import ObjectiveC
import WidgetKit
import notify

// MARK: - Window transparency helper

/// Configures the host NSWindow so the board is the only visible element:
/// no title bar, no traffic-light buttons, solid dark background, and
/// draggable from anywhere on the surface.
private struct FloatingPanelBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Configurator() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Configurator: NSView {
        /// Installed once; retains the monitor token for the window's lifetime.
        private static var keyMonitor: Any?
        /// Registered once; bridges the cross-process Darwin notification to
        /// the local NotificationCenter so SwiftUI's `.onReceive` can pick it up.
        private static var darwinToken: Int32 = 0
        /// Prevents re-running window configuration on subsequent
        /// viewDidMoveToWindow calls (SwiftUI triggers these on view updates).
        private static var isWindowConfigured = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }

            // Install a local key-event monitor that intercepts Cmd+T before
            // the menu system can consume it ("New Tab" is a default menu item
            // in SwiftUI WindowGroups).  Posts a notification so ContentView
            // can react without needing SwiftUI focus.
            // Register a Darwin notification observer (once) that bridges
            // the poller's cross-process signal to the local NotificationCenter.
            if Self.darwinToken == 0 {
                notify_register_dispatch(
                    "\(Branding.bundleIdPrefix).boardUpdated",
                    &Self.darwinToken,
                    DispatchQueue.main
                ) { _ in
                    NotificationCenter.default.post(name: .boardUpdated, object: nil)
                }
            }

        if Self.keyMonitor == nil {
                Self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    let editingText = NSApp.keyWindow?.firstResponder is NSText

                    // ⌘+1…4 — switch compose mode by button position.
                    // Handled before the cursor-view bypass so this works
                    // even when the cursor overlay holds first responder.
                    // Outside of compose mode the event is still consumed,
                    // which is harmless (no existing binding).
                    if mods == .command,
                       let chars = event.charactersIgnoringModifiers,
                       let digit = chars.first,
                       let index = Int(String(digit)),
                       (1...4).contains(index) {
                        NotificationCenter.default.post(
                            name: .composeModeShortcut,
                            object: nil,
                            userInfo: ["index": index - 1]
                        )
                        return nil
                    }

                    // Cursor compose mode owns its own keystroke handling
                    // (typewriter input, ⌘+Enter, Esc, arrows). Pass the
                    // event through untouched so it reaches the view.
                    if NSApp.keyWindow?.firstResponder is CursorInteractionView {
                        return event
                    }

                    // Cmd+T — toggle manual mode
                    if mods == .command, event.charactersIgnoringModifiers == "t" {
                        NotificationCenter.default.post(name: .toggleManualMode, object: nil)
                        return nil
                    }

                    // Cmd+S — toggle sound
                    if mods == .command, event.charactersIgnoringModifiers == "s" {
                        NotificationCenter.default.post(name: .toggleSound, object: nil)
                        return nil
                    }

                    // Pass all remaining events through when a text input has focus
                    // so arrow keys, plain letters, and Escape reach the field editor.
                    guard !editingText else { return event }

                    // Arrow keys — strip .numericPad and .function flags
                    // that macOS always sets on arrow key events.
                    let arrowMods = mods.subtracting([.numericPad, .function])

                    // Cmd+Arrow — skip to oldest / current
                    if arrowMods == .command {
                        switch event.keyCode {
                        case 123: // Cmd+Left arrow — skip to oldest
                            NotificationCenter.default.post(name: .skipToOldest, object: nil)
                            return nil
                        case 124: // Cmd+Right arrow — skip to current
                            NotificationCenter.default.post(name: .skipToCurrent, object: nil)
                            return nil
                        default:
                            break
                        }
                    }

                    // Arrow keys (no modifiers) — previous / next
                    if arrowMods.isEmpty {
                        switch event.keyCode {
                        case 123: // left arrow
                            NotificationCenter.default.post(name: .navigateBack, object: nil)
                            return nil
                        case 124: // right arrow
                            NotificationCenter.default.post(name: .navigateForward, object: nil)
                            return nil
                        default:
                            break
                        }
                    }

                    // U (no modifiers) — refresh from API
                    if mods.isEmpty, event.charactersIgnoringModifiers == "u" {
                        NotificationCenter.default.post(name: .refreshBoard, object: nil)
                        return nil
                    }

                    // Cmd+N — new message (only when write-enabled)
                    if mods == .command, event.charactersIgnoringModifiers == "n" {
                        if AppConfiguration.shared.isWriteEnabled {
                            NotificationCenter.default.post(name: .newMessage, object: nil)
                        }
                        return nil
                    }

                    // Escape — cancel compose or skip to current
                    if event.keyCode == 53 {
                        NotificationCenter.default.post(name: .escapePressed, object: nil)
                        return nil
                    }

                    return event
                }
            }
            // Defer to the next run-loop pass so our configuration wins over
            // whatever SwiftUI's windowStyle(.plain) sets up first.
            // Only run once — subsequent viewDidMoveToWindow calls (from SwiftUI
            // view updates) must not re-remove .titled.
            DispatchQueue.main.async { [weak self] in
                guard !Self.isWindowConfigured else { return }
                guard let w = self?.window else { return }
                Self.isWindowConfigured = true

                // Removing .titled eliminates the title bar and its glass
                // material entirely — no background, no NSVisualEffectView,
                // no buttons.  This is the only reliable way to suppress the
                // macOS Tahoe glass bar that appears even with
                // titlebarAppearsTransparent = true on a transparent window.
                // Removing .resizable prevents the user from dragging the
                // window frame larger than the content, keeping it floating-
                // panel behavior (size follows content, not user input).
                w.styleMask.remove(.titled)
                w.styleMask.remove(.resizable)

                // NSWindow refuses canBecomeKey / canBecomeMain when .titled
                // is absent.  Without key status the window can't receive
                // keyboard events (Cmd+T) or focus for mouse interaction.
                //
                // Add the overrides directly to the window's runtime class
                // instead of swapping the isa (object_setClass).  Isa-swapping
                // breaks the KVO observation chain that SwiftUI's hosting view
                // has already established, causing NSRangeException faults when
                // the style mask is later modified.
                let windowClass: AnyClass = object_getClass(w)!
                let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
                let imp = imp_implementationWithBlock(yes)
                class_addMethod(windowClass, #selector(getter: NSWindow.canBecomeKey), imp, "B@:")
                class_addMethod(windowClass, #selector(getter: NSWindow.canBecomeMain), imp, "B@:")

                // Transparent so macOS derives the shadow from the content's
                // alpha channel (rounded shape), not the rectangular frame.
                w.backgroundColor = .clear
                w.isOpaque = false
                w.hasShadow = true
                // Always off — dragging is handled explicitly by
                // WindowDragBar overlays on the frame, footer, and
                // (in non-manual mode) the board grid.
                w.isMovableByWindowBackground = false

                w.makeKeyAndOrderFront(nil)
            }
        }
    }
}

// MARK: - Notifications

extension Notification.Name {
    private static let prefix = Branding.bundleIdPrefix

    static let toggleManualMode = Notification.Name("\(prefix).toggleManualMode")
    static let navigateBack = Notification.Name("\(prefix).navigateBack")
    static let navigateForward = Notification.Name("\(prefix).navigateForward")
    static let skipToCurrent = Notification.Name("\(prefix).skipToCurrent")
    static let skipToOldest = Notification.Name("\(prefix).skipToOldest")
    /// Cross-process notification posted by VestaboardPoller when a new message arrives.
    static let boardUpdated = Notification.Name("\(prefix).boardUpdated")
    /// Posted when the user toggles sound (Cmd+S or footer button).
    static let toggleSound = Notification.Name("\(prefix).toggleSound")
    /// Posted when the user requests a new message (Cmd+N or menu).
    static let newMessage = Notification.Name("\(prefix).newMessage")
    /// Posted when the user presses U to refresh the board.
    static let refreshBoard = Notification.Name("\(prefix).refreshBoard")
    /// Posted when the user presses Escape (cancel compose or skip to current).
    static let escapePressed = Notification.Name("\(prefix).escapePressed")
    /// Posted when the user presses ⌘+1…4 in compose mode to switch the
    /// active compose mode by button position. `userInfo["index"]` is 0…3.
    static let composeModeShortcut = Notification.Name("\(prefix).composeModeShortcut")
}

// MARK: - Content View

struct ContentView: View {
    @State private var boardState: BoardState
    @State private var animator: BoardAnimator
    @State private var flapSound: FlapSound
    @State private var isLoading = false
    @State private var lastRefresh: Date = .distantPast
    @State private var hasLoadedOnce = false
    /// Tracks whether the app is currently in manual mode.
    @State private var isInManualMode: Bool = false

    // MARK: - Composition state

    /// `true` while the compose panel is visible.
    @State private var isComposing = false
    /// Board state before composition began — restored on cancel.
    @State private var preComposeState: BoardState? = nil
    /// History index before composition began — restored on cancel.
    @State private var preComposeHistoryIndex: Int? = nil
    /// Character code selected in freeform mode (`nil` when not in freeform).
    @State private var freeformSelectedCode: Int? = nil
    /// The active compose mode (drives transition behavior).
    @State private var composeMode: ComposeMode = .autoFormat
    /// When `true`, the next freeform board click replaces all matching cells.
    @State private var replaceArmed = false
    /// Error from the last send attempt, shown in the compose panel.
    @State private var sendError: String? = nil
    /// Stays true briefly when returning from history so the transition
    /// uses direct mode instead of cycling through FlapSequence.
    @State private var returningFromHistory = false
    /// Cursor position during cursor compose mode (`nil` until the user
    /// clicks a cell).
    @State private var cursorPosition: BoardCoordinate? = nil
    /// Incremented each time the user types a character outside the
    /// Vestaboard set — drives the red shake feedback.
    @State private var cursorInvalidPulseToken: Int = 0

    // MARK: - History navigation state

    /// The persisted message history (newest-first).
    @State private var history: MessageHistory
    /// Index into `history.entries` when browsing past messages.
    /// `nil` means "viewing the current/live board".
    @State private var historyIndex: Int? = nil
    /// Whether the full set of nav controls is visible (vs auto-hidden).
    @State private var controlsVisible = false
    /// Manages the auto-hide delay when returning to the current state.
    @State private var controlsFadeTask: Task<Void, Never>? = nil
    /// The ID of the most recently fetched message (current/live).
    @State private var currentMessageID: String? = nil

    private var isViewingHistory: Bool { historyIndex != nil }

    private var canGoBack: Bool {
        if let idx = historyIndex {
            return idx < history.entries.count - 1
        }
        // From "current", need at least 2 entries — index 0 is the
        // current message itself, so the first distinct past entry is [1].
        return history.entries.count >= 2
    }

    private var canGoForward: Bool {
        guard let idx = historyIndex else { return false }
        return idx > 0
    }

    /// The history entry currently displayed, or `nil` for live.
    private var displayedEntry: HistoryEntry? {
        guard let idx = historyIndex else { return nil }
        guard idx >= 0, idx < history.entries.count else { return nil }
        return history.entries[idx]
    }

    private let cooldown: TimeInterval = 10
    /// Background polling interval (seconds).
    private let pollInterval: Duration = .seconds(300)

    init() {
        let inTest = VestaboardClient.isManualMode()
        let initial: BoardState = inTest
            ? .testPattern
            : (VestaboardClient.cachedBoardState() ?? .placeholder)
        let sound = FlapSound()
        let anim = BoardAnimator(initialState: initial)
        // Wire the flap sound callback.  Both are class instances so the
        // closure captures a strong (non-cycling) reference to `sound`.
        anim.onFlaps = { count in sound.flaps(count) }
        anim.onIdle = { sound.idleFrame() }
        anim.onTransitionStart = { sound.playChime() }
        _boardState = State(initialValue: initial)
        _animator = State(initialValue: anim)
        _flapSound = State(initialValue: sound)
        _isInManualMode = State(initialValue: inTest)
        _history = State(initialValue: MessageHistory.load())
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Top bezel — header with date, info, and navigation controls.
            HeaderView(
                currentEntry: displayedEntry,
                liveEntry: history.entries.first,
                canGoBack: canGoBack,
                canGoForward: canGoForward,
                historyPosition: historyIndex.map { $0 + 1 },
                historyCount: history.entries.count,
                controlsVisible: controlsVisible,
                isManualMode: isInManualMode,
                onBack: navigateBack,
                onForward: navigateForward,
                onSkipToOldest: skipToOldest,
                onSkipToCurrent: skipToCurrent
            )

            AnimatedBoardView(
                targetState: boardState,
                animator: animator,
                quietTransitions: isComposing || isViewingHistory || returningFromHistory,
                directTransitions: isComposing || isViewingHistory || returningFromHistory
            )
            .overlay {
                if isComposing, composeMode == .cursor {
                    CursorOverlay(
                        rows: boardState.rows,
                        cols: boardState.columns,
                        layout: boardState.layout,
                        cursor: cursorPosition,
                        onCursorChange: { cursorPosition = $0 },
                        onWriteCell: { row, col, code in
                            guard boardState.layout[row][col] != code else { return }
                            animator.assignCell(row: row, col: col, code: code)
                            var layout = boardState.layout
                            layout[row][col] = code
                            boardState = BoardState(rows: boardState.rows, columns: boardState.columns, layout: layout)
                        },
                        onSubmit: {
                            sendComposedMessage(boardState.layout)
                        },
                        onCancel: cancelCompose,
                        onInvalidInput: {
                            cursorInvalidPulseToken &+= 1
                        }
                    )
                } else if isComposing, freeformSelectedCode != nil {
                    // Freeform compose: click/drag assigns the selected code.
                    // Uses assignCell for a white-chip → target flip instead
                    // of cycling through the FlapSequence.
                    FreeformOverlay(
                        rows: boardState.rows,
                        cols: boardState.columns,
                        onClickCell: { row, col in
                            guard let code = freeformSelectedCode else { return }

                            if replaceArmed {
                                // Replace mode: use the clicked cell's code as the
                                // source and replace all matching cells.
                                // Update boardState and let transition(to:) handle
                                // the staggered animation.
                                let sourceCode = boardState.layout[row][col]
                                guard sourceCode != code else {
                                    replaceArmed = false
                                    return
                                }
                                var layout = boardState.layout
                                for r in 0..<layout.count {
                                    for c in 0..<layout[r].count {
                                        if layout[r][c] == sourceCode {
                                            layout[r][c] = code
                                        }
                                    }
                                }
                                boardState = BoardState(rows: boardState.rows, columns: boardState.columns, layout: layout)
                                replaceArmed = false
                                return
                            }

                            // Normal freeform: no-op if already matching.
                            guard boardState.layout[row][col] != code else { return }
                            animator.assignCell(row: row, col: col, code: code)
                            var layout = boardState.layout
                            layout[row][col] = code
                            boardState = BoardState(rows: boardState.rows, columns: boardState.columns, layout: layout)
                        }
                    )
                } else if isInManualMode {
                    // Manual mode: left-click/drag advances cells forward
                    // (with repeat timer); right-click / two-finger click reverses.
                    BoardInteractionOverlay(
                        rows: boardState.rows,
                        cols: boardState.columns,
                        onForwardCell: { row, col in
                            animator.advanceCell(row: row, col: col)
                            VestaboardClient.cacheBoardState(animator.targetBoardState)
                            WidgetCenter.shared.reloadAllTimelines()
                        },
                        onReverseCell: { row, col in
                            animator.reverseCell(row: row, col: col)
                            VestaboardClient.cacheBoardState(animator.targetBoardState)
                            WidgetCenter.shared.reloadAllTimelines()
                        }
                    )
                } else if !isComposing {
                    // Normal mode: board grid is a drag handle.
                    // Tap (without dragging) triggers a refresh.
                    WindowDragBar {
                        guard !isLoading,
                              Date.now.timeIntervalSince(lastRefresh) >= cooldown
                        else { return }
                        Task { await refresh() }
                    }
                }
            }
            .shake(on: cursorInvalidPulseToken)

            // Composition panel
            if isComposing {
                ComposePanel(
                    previewState: $boardState,
                    freeformSelectedCode: $freeformSelectedCode,
                    replaceArmed: $replaceArmed,
                    onSend: { layout in sendComposedMessage(layout) },
                    onCancel: cancelCompose,
                    latestHistoryState: history.entries.first?.boardState,
                    mode: $composeMode
                )
            }

            // Suppress "Updating…" in manual mode — loading state is irrelevant there.
            FooterView(
                isLoading: !isInManualMode && (isLoading || animator.isAnimating),
                soundMode: flapSound.mode,
                onToggleSound: { flapSound.mode = flapSound.mode.next }
            )
        }
        .fixedSize()
        .padding([.horizontal, .bottom], 16)
        .background(CharacterCodeMap.widgetBoardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        // Remove title bar chrome and lock down the window style.
        .background(FloatingPanelBackground())
        .onReceive(NotificationCenter.default.publisher(for: .toggleManualMode)) { _ in
            toggleManualMode()
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateBack)) { _ in
            navigateBack()
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateForward)) { _ in
            navigateForward()
        }
        .onReceive(NotificationCenter.default.publisher(for: .skipToCurrent)) { _ in
            skipToCurrent()
        }
        .onReceive(NotificationCenter.default.publisher(for: .skipToOldest)) { _ in
            skipToOldest()
        }
        .onReceive(NotificationCenter.default.publisher(for: .escapePressed)) { _ in
            if isComposing {
                cancelCompose()
            } else {
                skipToCurrent()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .composeModeShortcut)) { note in
            guard isComposing,
                  let index = note.userInfo?["index"] as? Int,
                  ComposeMode.allCases.indices.contains(index) else { return }
            composeMode = ComposeMode.allCases[index]
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .boardUpdated)
        ) { _ in
            guard !isInManualMode else { return }
            // Poller wrote new data — reload from cache.
            reloadFromCache()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleSound)) { _ in
            flapSound.mode = flapSound.mode.next
        }
        .onReceive(NotificationCenter.default.publisher(for: .newMessage)) { _ in
            beginCompose()
        }
        .onReceive(NotificationCenter.default.publisher(for: .refreshBoard)) { _ in
            guard !isInManualMode, !isComposing else { return }
            Task { await refresh() }
        }
        .task {
            if !isInManualMode { await refresh() }
            // Background poll loop — silently checks for new messages.
            while !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                guard !Task.isCancelled, !isInManualMode else { continue }
                await poll()
            }
        }
    }

    // MARK: - History navigation

    private func navigateBack() {
        guard !isInManualMode, canGoBack else { return }
        controlsFadeTask?.cancel()
        controlsVisible = true

        if let idx = historyIndex {
            historyIndex = idx + 1
        } else {
            // From "current" → skip index 0 (same as current) and go
            // straight to the first distinct past message.
            historyIndex = 1
        }

        if let entry = displayedEntry {
            boardState = entry.boardState
        }
    }

    private func navigateForward() {
        guard !isInManualMode, canGoForward else { return }
        controlsFadeTask?.cancel()

        if let idx = historyIndex {
            if idx <= 1 {
                // Index 0 is the current message — go back to live.
                skipToCurrent()
            } else {
                historyIndex = idx - 1
                controlsVisible = true
                if let entry = displayedEntry {
                    boardState = entry.boardState
                }
            }
        }
    }

    private func skipToOldest() {
        guard !isInManualMode, canGoBack else { return }
        controlsFadeTask?.cancel()
        controlsVisible = true
        historyIndex = history.entries.count - 1
        if let entry = displayedEntry {
            boardState = entry.boardState
        }
    }

    private func skipToCurrent() {
        guard !isInManualMode else { return }
        guard historyIndex != nil else { return }

        // Keep direct transition active while we update boardState.
        returningFromHistory = true
        historyIndex = nil

        // Restore the live board state.
        let live = VestaboardClient.cachedBoardState() ?? .placeholder
        boardState = live

        // Clear the flag after the transition has been set up.
        DispatchQueue.main.async {
            returningFromHistory = false
        }

        // Auto-hide controls after a short delay.
        scheduleControlsFade()
    }

    /// Shows controls for ~2 seconds, then fades them out.
    private func scheduleControlsFade() {
        controlsFadeTask?.cancel()
        controlsVisible = true
        controlsFadeTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) {
                controlsVisible = false
            }
        }
    }

    // MARK: - Composition

    /// Opens the compose panel, saving the current board state for restore.
    private func beginCompose() {
        guard AppConfiguration.shared.isWriteEnabled else { return }
        guard !isComposing else { return }
        // Exit manual mode / history browsing first.
        if isInManualMode { toggleManualMode() }
        preComposeHistoryIndex = historyIndex
        historyIndex = nil
        controlsVisible = false

        preComposeState = boardState
        isComposing = true
        animateWindowResize()
    }

    /// Cancels composition and restores the previous board state.
    private func cancelCompose() {
        returningFromHistory = true
        isComposing = false
        animateWindowResize()
        freeformSelectedCode = nil
        cursorPosition = nil
        sendError = nil
        if let saved = preComposeState {
            boardState = saved
        }
        preComposeState = nil
        historyIndex = preComposeHistoryIndex
        preComposeHistoryIndex = nil
        if historyIndex != nil {
            controlsVisible = true
        }
        DispatchQueue.main.async {
            returningFromHistory = false
        }
    }

    /// Sends the composed layout to the Vestaboard Cloud API.
    /// On success, writes to history with `sentFromHere = true`.
    private func sendComposedMessage(_ layout: BoardLayout) {
        guard let token = VestaboardClient.storedToken(), !token.isEmpty else {
            sendError = VestaboardClient.ClientError.noToken.localizedDescription
            return
        }

        Task {
            do {
                let response = try await VestaboardClient().sendMessage(characters: layout, token: token)

                // Write to history only on success.
                let state = BoardState(rows: 6, columns: 22, layout: layout)
                let entry = HistoryEntry(
                    id: response.id,
                    fetchedAt: .now,
                    boardState: state,
                    sentFromHere: true
                )
                history.append(entry)
                history.save()

                VestaboardClient.cacheBoardState(state)
                WidgetCenter.shared.reloadAllTimelines()

                // Close the compose panel.
                isComposing = false
                animateWindowResize()
                freeformSelectedCode = nil
                cursorPosition = nil
                sendError = nil
                preComposeState = nil
                preComposeHistoryIndex = nil
                lastRefresh = .now
            } catch {
                sendError = error.localizedDescription
            }
        }
    }

    /// Smoothly animates the window frame to its new content size.
    /// Called after toggling `isComposing` so the panel appears instantly
    /// in position while the window grows/shrinks around it.
    private func animateWindowResize() {
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                // Let the window’s content determine the new size on the
                // next layout pass — the animator interpolates the frame.
                window.animator().setFrame(window.frame, display: true)
            }
        }
    }

    // MARK: - Manual mode

    /// Toggles manual mode. Cmd+T to enter or exit.
    /// While in manual mode: left-click/drag advances cells, right-click reverses.
    private func toggleManualMode() {
        hasLoadedOnce = true
        let entering = !isInManualMode
        isInManualMode = entering
        VestaboardClient.setManualMode(entering)
        if entering {
            historyIndex = nil
            controlsVisible = false
            boardState = .testPattern
            VestaboardClient.cacheBoardState(.testPattern)
        } else {
            Task { await refresh() }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Fetching

    /// Reloads board state and history from the shared container.
    /// Called when the poller signals that new data is available.
    private func reloadFromCache() {
        history = MessageHistory.load()

        guard let state = VestaboardClient.cachedBoardState() else { return }
        currentMessageID = history.entries.first?.id

        if !isViewingHistory {
            boardState = state
        }
        lastRefresh = .now
    }

    /// Silent background poll — fetches and updates only if the message changed.
    /// No loading indicator shown.
    private func poll() async {
        guard let token = VestaboardClient.storedToken(), !token.isEmpty else { return }
        guard let fetched = try? await VestaboardClient().fetchCurrentMessage(token: token) else { return }

        // Only update if this is a new message.
        guard fetched.id != currentMessageID else { return }

        let state = fetched.boardState
        currentMessageID = fetched.id

        if !isViewingHistory {
            boardState = state
        }

        let entry = HistoryEntry(id: fetched.id, fetchedAt: .now, boardState: state)
        history.append(entry)
        history.save()

        VestaboardClient.cacheBoardState(state)
        WidgetCenter.shared.reloadAllTimelines()
        lastRefresh = .now
    }

    /// Minimum time the "Updating…" text stays visible so humans can read it.
    private let minimumLoadingDuration: Duration = .milliseconds(1200)

    private func refresh() async {
        guard let token = VestaboardClient.storedToken(), !token.isEmpty else { return }

        isLoading = true
        let clock = ContinuousClock()
        let start = clock.now

        if let fetched = try? await VestaboardClient().fetchCurrentMessage(token: token) {
            let state = fetched.boardState
            currentMessageID = fetched.id

            if hasLoadedOnce {
                // Only update the displayed board if viewing live (not browsing history).
                if !isViewingHistory {
                    boardState = state
                }
            } else {
                animator.jumpTo(state)
                boardState = state
                hasLoadedOnce = true
            }

            // Persist to history and cache.
            let entry = HistoryEntry(id: fetched.id, fetchedAt: .now, boardState: state)
            history.append(entry)
            history.save()

            VestaboardClient.cacheBoardState(state)
            WidgetCenter.shared.reloadAllTimelines()
        }

        let elapsed = clock.now - start
        if elapsed < minimumLoadingDuration {
            try? await Task.sleep(for: minimumLoadingDuration - elapsed)
        }

        isLoading = false
        lastRefresh = .now
    }
}

#Preview {
    ContentView()
}
