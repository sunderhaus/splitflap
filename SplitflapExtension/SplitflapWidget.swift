import WidgetKit
import SwiftUI
import os

private let widgetLog = Logger(subsystem: "\(Branding.logSubsystemPrefix).widget", category: "Widget")

// MARK: - Timeline Entry

/// A single snapshot of the Vestaboard's state, stored as the raw board model.
struct VestaboardEntry: TimelineEntry {
    let date: Date
    let boardState: BoardState
}

// MARK: - Timeline Provider

/// Provides timeline entries for the Vestaboard widget.
///
/// On each timeline refresh the provider attempts to fetch the latest board
/// state directly from the Vestaboard Cloud API.  If the fetch succeeds the
/// result is cached to the App Group shared container so the companion app
/// also sees fresh data.  If the fetch fails (no token, network error, etc.)
/// the provider falls back to whatever the companion app last cached.
struct VestaboardTimelineProvider: TimelineProvider {

    typealias Entry = VestaboardEntry

    func placeholder(in context: Context) -> VestaboardEntry {
        widgetLog.info("placeholder: returning .snapshot")
        return VestaboardEntry(date: .now, boardState: .snapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (VestaboardEntry) -> Void) {
        let cached = VestaboardClient.cachedBoardState()
        let state = cached ?? .snapshot
        widgetLog.info("getSnapshot: cached=\(cached != nil, privacy: .public)")
        completion(VestaboardEntry(date: .now, boardState: state))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<VestaboardEntry>) -> Void) {
        Task {
            let state = await Self.fetchOrFallback()

            let nonBlank = state.layout.flatMap { $0 }.filter { $0 != 0 }.count
            widgetLog.info("getTimeline: \(nonBlank, privacy: .public) non-blank cells out of \(state.rows * state.columns, privacy: .public)")

            let entry = VestaboardEntry(date: .now, boardState: state)
            // The companion app polls every 5 minutes and pushes updates
            // via reloadAllTimelines().  This fallback interval only matters
            // when the app isn't running.
            let refresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now)!
            completion(Timeline(entries: [entry], policy: .after(refresh)))
        }
    }

    /// Attempts a live API fetch; falls back to the cached file on failure.
    ///
    /// When manual mode is active the app is continuously writing interactive
    /// board state to the cache — we must not overwrite it with an API fetch.
    private static func fetchOrFallback() async -> BoardState {
        // In manual mode the app owns the cache — just read it.
        if VestaboardClient.isManualMode() {
            widgetLog.info("getTimeline: manual mode active — using cache")
            return VestaboardClient.cachedBoardState() ?? .placeholder
        }

        guard let token = VestaboardClient.storedToken(), !token.isEmpty else {
            widgetLog.warning("getTimeline: no API token — using cache")
            return VestaboardClient.cachedBoardState() ?? .placeholder
        }

        do {
            let fetched = try await VestaboardClient().fetchCurrentMessage(token: token)
            VestaboardClient.cacheBoardState(fetched.boardState)
            widgetLog.info("getTimeline: fetched fresh board from API (id: \(fetched.id, privacy: .public))")
            return fetched.boardState
        } catch {
            widgetLog.warning("getTimeline: API fetch failed (\(error.localizedDescription, privacy: .public)) — using cache")
            return VestaboardClient.cachedBoardState() ?? .placeholder
        }
    }
}

// MARK: - Entry View

/// Renders the Vestaboard as a static SwiftUI `BoardView` for whichever
/// WidgetKit rendering mode is active.
///
/// ## Tahoe Liquid Glass rendering modes
///
/// - `.fullColor` — Full-colour compositing.  We show the widget-bright palette
///   so cells remain distinguishable after the macOS compositor fade.
/// - `.vibrant` — Desaturates to monochrome.  We supply an inverted-luminance
///   board (bright cell backgrounds, dark glyphs) so the system's vibrancy
///   treatment produces a legible result.
/// - `.accented` — Removes background; tints opaque content via glass.  Same
///   inverted-luminance board, plus `.widgetAccentedRenderingMode(.desaturated)`
///   so the system maps luminance → alpha (bright cells → opaque white panels,
///   dark glyphs → transparent cutouts).
struct VestaboardWidgetEntryView: View {

    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: VestaboardEntry

    var body: some View {
        boardContent
            .containerBackground(for: .widget) {
                switch renderingMode {
                case .accented, .vibrant:
                    Color.clear
                default:
                    CharacterCodeMap.widgetBoardBackground
                }
            }
    }

    // MARK: - Rendering mode dispatch

    @ViewBuilder
    private var boardContent: some View {
        switch renderingMode {
        case .accented, .vibrant:
            // Liquid Glass / vibrant — render as a single CGImage with
            // transparent blank cells and white glyphs.  The system’s
            // glass treatment preserves the alpha channel so only actual
            // content (text + colour chips) is visible.
            if let cgImage = BoardImageRenderer.render(entry.boardState, vibrant: true) {
                Image(decorative: cgImage, scale: 2.0)
                    .widgetAccentedRenderingMode(.desaturated)
            } else {
                BoardView(
                    boardState: entry.boardState,
                    isVibrant: true,
                    boardBackground: .clear
                )
            }
        default:
            // .fullColor — standard desktop widget with the split-flap palette.
            BoardView(
                boardState: entry.boardState,
                cellBackground: CharacterCodeMap.widgetFlapBackground,
                boardBackground: CharacterCodeMap.widgetBoardBackground
            )
        }
    }
}

// MARK: - Widget Configuration

struct SplitflapWidget: Widget {

    let kind = "\(Branding.bundleIdPrefix).widget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: VestaboardTimelineProvider()) { entry in
            VestaboardWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Vestaboard")
        .description("Displays your Vestaboard's current message.")
        .supportedFamilies([.systemExtraLarge])
    }
}

// MARK: - Bundle Entry Point

@main
struct SplitflapWidgetBundle: WidgetBundle {
    var body: some Widget {
        SplitflapWidget()
    }
}

// MARK: - Preview

#Preview("Vestaboard – Extra Large", as: .systemExtraLarge) {
    SplitflapWidget()
} timeline: {
    VestaboardEntry(date: .now, boardState: .snapshot)
}
