import SwiftUI

/// Top bezel that replaces the bare `WindowDragBar` when the app has history.
///
/// Shows the message date, an info button (message ID popover), and
/// navigation controls (back / forward / skip-to-current).  The entire
/// header is backed by a `WindowDragBar` so the window remains draggable.
struct HeaderView: View {

    /// The history entry currently being displayed, or `nil` when showing live.
    let currentEntry: HistoryEntry?
    /// The most recent history entry (index 0) — used for the info popover
    /// when viewing the live board (`currentEntry == nil`).
    let liveEntry: HistoryEntry?
    let canGoBack: Bool
    let canGoForward: Bool
    /// 1-based position in history (1 = most recent), or `nil` when viewing live.
    let historyPosition: Int?
    /// Total number of history entries.
    let historyCount: Int
    /// `true` when the full control set should be visible (not auto-hidden).
    let controlsVisible: Bool
    /// `true` when in manual mode — hides all history UI.
    let isManualMode: Bool

    var onBack: () -> Void = {}
    var onForward: () -> Void = {}
    var onSkipToOldest: () -> Void = {}
    var onSkipToCurrent: () -> Void = {}

    @State private var showingInfo = false
    @State private var isHovering = false

    // MARK: - Formatting

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        return f
    }()

    // MARK: - Body

    var body: some View {
        ZStack {
            // Drag handle fills the entire header area.
            WindowDragBar()

            if !isManualMode {
                headerContent
                    .padding(.horizontal, 16)
            }
        }
        .frame(height: 52)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    // MARK: - Header content

    /// Controls are always visible while browsing history, briefly after
    /// returning to current (controlled by `controlsVisible`), or on hover.
    private var showControls: Bool {
        isHovering || controlsVisible || currentEntry != nil
    }

    @ViewBuilder
    private var headerContent: some View {
        HStack(spacing: 0) {
            // Left: back chevron — always visible when there's history,
            // but at reduced opacity when controls are hidden.
            HStack(spacing: 4) {
                navButton(
                    systemName: "chevron.left.2",
                    enabled: canGoBack,
                    tooltip: "Skip to oldest",
                    action: onSkipToOldest
                )

                navButton(
                    systemName: "chevron.left",
                    enabled: canGoBack,
                    tooltip: "Previous message",
                    action: onBack
                )
            }
            .opacity(showControls ? 1 : 0)

            Spacer()

            // Center: date label, position, + info button
            if let entry = currentEntry {
                HStack(spacing: 6) {
                    if let pos = historyPosition {
                        Text("\(pos) of \(historyCount)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.4))
                    }

                    Text(Self.dateFormatter.string(from: entry.fetchedAt))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))

                    Button {
                        showingInfo.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Message info")
                    .popover(isPresented: $showingInfo, arrowEdge: .bottom) {
                        infoPopover(for: entry)
                    }
                }
                .opacity(showControls ? 1 : 0)
            } else {
                Text("Current")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .overlay(alignment: .trailing) {
                        if let live = liveEntry {
                            Button {
                                showingInfo.toggle()
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .buttonStyle(.plain)
                            .help("Message info")
                            .popover(isPresented: $showingInfo, arrowEdge: .bottom) {
                                infoPopover(for: live)
                            }
                            .offset(x: 20)
                        }
                    }
                    .opacity(showControls ? 1 : 0)
            }

            Spacer()

            // Right: forward + skip-to-current
            HStack(spacing: 4) {
                navButton(
                    systemName: "chevron.right",
                    enabled: canGoForward,
                    tooltip: "Next message",
                    action: onForward
                )

                navButton(
                    systemName: "chevron.right.2",
                    enabled: currentEntry != nil,
                    tooltip: "Skip to current",
                    action: onSkipToCurrent
                )
            }
            .opacity(showControls ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.25), value: showControls)
    }

    // MARK: - Helpers

    @State private var matrixCopied = false
    @State private var jsonCopied = false

    @ViewBuilder
    private func infoPopover(for entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Message ID")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(entry.id)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
            Text("Fetched " + Self.dateFormatter.string(from: entry.fetchedAt))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            if entry.sentFromHere {
                Label("Sent from this device", systemImage: "paperplane.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.blue)
            }

            Divider()

            Button {
                let text = entry.boardState.layout.matrixString
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                matrixCopied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    matrixCopied = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: matrixCopied ? "checkmark" : "doc.on.clipboard")
                    Text(matrixCopied ? "Copied!" : "Copy Matrix")
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)

            Button {
                let payload = ["characters": entry.boardState.layout]
                let json = (try? JSONEncoder().encode(payload))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? ""
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(json, forType: .string)
                jsonCopied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    jsonCopied = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: jsonCopied ? "checkmark" : "curlybraces")
                    Text(jsonCopied ? "Copied!" : "Copy JSON")
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
    }

    @ViewBuilder
    private func navButton(
        systemName: String,
        enabled: Bool,
        tooltip: String = "",
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.8 : 0.2))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(.white.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(.white.opacity(0.12), lineWidth: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(tooltip)
        .onHover { hovering in
            if hovering && enabled {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
    }
}

#Preview("Header — viewing history") {
    HeaderView(
        currentEntry: HistoryEntry(
            id: "172c7808-52db-4eb9-9ecf-505bd00436bc",
            fetchedAt: .now.addingTimeInterval(-3600),
            boardState: .snapshot
        ),
        liveEntry: nil,
        canGoBack: true,
        canGoForward: true,
        historyPosition: 3,
        historyCount: 7,
        controlsVisible: true,
        isManualMode: false
    )
    .background(CharacterCodeMap.widgetBoardBackground)
    .frame(width: 660)
}

#Preview("Header — current (controls hidden)") {
    HeaderView(
        currentEntry: nil,
        liveEntry: HistoryEntry(
            id: "9b4f13f0-4623-4fb9-8fbf-09ae13350da1",
            fetchedAt: .now,
            boardState: .snapshot
        ),
        canGoBack: true,
        canGoForward: false,
        historyPosition: nil,
        historyCount: 5,
        controlsVisible: false,
        isManualMode: false
    )
    .background(CharacterCodeMap.widgetBoardBackground)
    .frame(width: 660)
}
