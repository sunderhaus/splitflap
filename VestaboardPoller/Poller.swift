import Foundation
import os
import WidgetKit
import notify

private let log = Logger(subsystem: "\(Branding.logSubsystemPrefix).poller", category: "Poller")

/// Lightweight command-line tool intended to be run by a launchd Launch Agent.
///
/// On each invocation it:
/// 1. Reads the API token from the Keychain.
/// 2. Fetches the current board from the Vestaboard Cloud API.
/// 3. Writes the board to the App Group shared container (cache + history).
/// 4. Exits.
///
/// The companion app and widget extension read the shared container to
/// pick up fresh data without needing to be running themselves.
@main
struct Poller {
    static func main() async {
        log.info("Poller started")

        // Skip if the companion app is in manual mode — the user is
        // actively editing the board and we must not overwrite the cache.
        guard !VestaboardClient.isManualMode() else {
            log.info("Manual mode active — skipping poll")
            return
        }

        guard let token = VestaboardClient.storedToken(), !token.isEmpty else {
            log.warning("No API token found — skipping poll")
            return
        }
        log.info("Token found (\(token.count, privacy: .public) chars)")

        do {
            log.info("Fetching current message from Vestaboard Cloud API…")
            let fetched = try await VestaboardClient().fetchCurrentMessage(token: token)
            log.info("API response OK — message id: \(fetched.id, privacy: .public), board: \(fetched.boardState.rows, privacy: .public)×\(fetched.boardState.columns, privacy: .public)")

            // Update the board cache (read by both widget and app).
            VestaboardClient.cacheBoardState(fetched.boardState)
            log.info("Board cache updated")

            // Append to history (deduplicates by message ID).
            var history = MessageHistory.load()
            let countBefore = history.entries.count
            let entry = HistoryEntry(
                id: fetched.id,
                fetchedAt: .now,
                boardState: fetched.boardState
            )
            history.append(entry)
            history.save()

            let isNew = history.entries.count > countBefore
            if isNew {
                log.info("New message appended to history (\(history.entries.count, privacy: .public) entries total)")

                // Signal the widget to reload from the updated cache.
                WidgetCenter.shared.reloadAllTimelines()
                log.info("Widget timeline reload requested")

                // Signal the companion app (if running) via Darwin notification.
                // Darwin notifications are kernel-level IPC — no permissions prompt.
                notify_post("\(Branding.bundleIdPrefix).boardUpdated")
                log.info("Darwin notification posted to companion app")
            } else {
                log.info("Message already in history — no change (\(history.entries.count, privacy: .public) entries total)")
            }

            log.info("Poll complete")
        } catch {
            log.error("Poll failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
