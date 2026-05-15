import Foundation
import os

private let historyLog = Logger(subsystem: "\(Branding.logSubsystemPrefix).widget", category: "History")

/// A single historical Vestaboard message, captured when the app fetches from the API.
struct HistoryEntry: Identifiable, Equatable, Codable {
    /// The message UUID returned by the Vestaboard Cloud API.
    let id: String
    /// When this message was first observed by the app.
    let fetchedAt: Date
    /// The board layout at the time of fetch.
    let boardState: BoardState
    /// `true` when this message was sent from the current installation.
    let sentFromHere: Bool

    /// Backward-compatible initialiser — existing callers that don't supply
    /// `sentFromHere` default to `false`.
    init(id: String, fetchedAt: Date, boardState: BoardState, sentFromHere: Bool = false) {
        self.id = id
        self.fetchedAt = fetchedAt
        self.boardState = boardState
        self.sentFromHere = sentFromHere
    }

    // Custom Decodable so that older JSON without the key still loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        fetchedAt = try container.decode(Date.self, forKey: .fetchedAt)
        boardState = try container.decode(BoardState.self, forKey: .boardState)
        sentFromHere = try container.decodeIfPresent(Bool.self, forKey: .sentFromHere) ?? false
    }
}

/// Manages an ordered list of past Vestaboard messages, persisted to the
/// App Group shared container as `message_history.json`.
///
/// Entries are stored newest-first. Duplicates (by message `id`) are ignored,
/// and entries older than 7 days are pruned on each write.
struct MessageHistory {

    /// Maximum age of a history entry before it is pruned.
    private static let maxAge: TimeInterval = 7 * 24 * 60 * 60  // 7 days

    private static let historyFile = "message_history.json"

    /// The ordered list of entries (newest-first).
    private(set) var entries: [HistoryEntry]

    init(entries: [HistoryEntry] = []) {
        self.entries = entries
    }

    // MARK: - Mutation

    /// Appends a new entry if its `id` is not already present, then prunes old entries.
    mutating func append(_ entry: HistoryEntry) {
        guard !entries.contains(where: { $0.id == entry.id }) else {
            historyLog.info("append: skipping duplicate id \(entry.id, privacy: .public)")
            return
        }
        entries.insert(entry, at: 0)  // newest-first
        prune()
    }

    /// Removes entries older than `maxAge`.
    private mutating func prune() {
        let cutoff = Date.now.addingTimeInterval(-Self.maxAge)
        let before = entries.count
        entries.removeAll { $0.fetchedAt < cutoff }
        let removed = before - entries.count
        if removed > 0 {
            historyLog.info("prune: removed \(removed) entries older than 7 days")
        }
    }

    // MARK: - Persistence

    /// Loads history from the App Group shared container.
    static func load() -> MessageHistory {
        guard let url = VestaboardClient.sharedFileURL(historyFile),
              let data = try? Data(contentsOf: url) else {
            historyLog.info("load: no history file found")
            return MessageHistory()
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let entries = try? decoder.decode([HistoryEntry].self, from: data) else {
            historyLog.warning("load: failed to decode history")
            return MessageHistory()
        }

        historyLog.info("load: \(entries.count) entries")
        return MessageHistory(entries: entries)
    }

    /// Saves history to the App Group shared container.
    func save() {
        guard let url = VestaboardClient.sharedFileURL(Self.historyFile) else {
            historyLog.error("save: no shared container available")
            return
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(entries)
            try data.write(to: url, options: .atomic)
            historyLog.info("save: wrote \(entries.count) entries (\(data.count) bytes)")
        } catch {
            historyLog.error("save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
