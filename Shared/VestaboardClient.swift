import Foundation
import os

private let storageLog = Logger(subsystem: "\(Branding.logSubsystemPrefix).widget", category: "Storage")

/// Fetches the current board state from the Vestaboard Cloud API.
struct VestaboardClient {

    enum ClientError: LocalizedError {
        case noToken
        case invalidResponse(Int)
        case decodingFailed(String)

        var errorDescription: String? {
            switch self {
            case .noToken:
        return "No API token configured. Provision the api_token file in the App Group shared container."
            case .invalidResponse(let status):
                return "Vestaboard API returned status \(status)."
            case .decodingFailed(let detail):
                return "Failed to decode board state: \(detail)"
            }
        }
    }

    private let baseURL = URL(string: "https://cloud.vestaboard.com/")!

    // MARK: - Format endpoint

    private let formatURL = URL(string: "https://vbml.vestaboard.com/format")!

    /// Converts plain text into a 6×22 character codes layout via the
    /// Vestaboard format API.  No auth required.
    func formatMessage(_ text: String) async throws -> BoardLayout {
        var request = URLRequest(url: formatURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["message": text])

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ClientError.invalidResponse(status)
        }

        return try JSONDecoder().decode(BoardLayout.self, from: data)
    }

    // MARK: - Send message

    /// Response returned by the Cloud API after a successful message POST.
    struct SendMessageResponse: Decodable {
        let id: String
    }

    /// Sends a character-code layout to the Vestaboard Cloud API.
    /// - Returns: The `SendMessageResponse` containing the new message ID.
    func sendMessage(characters: BoardLayout, token: String) async throws -> SendMessageResponse {
        guard !token.isEmpty else { throw ClientError.noToken }

        var request = URLRequest(url: baseURL)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: "X-Vestaboard-Token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["characters": characters])

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ClientError.invalidResponse(status)
        }

        return try JSONDecoder().decode(SendMessageResponse.self, from: data)
    }

    // MARK: - Fetch current message

    /// Fetches the current message from the Cloud API.
    /// - Parameter token: The `X-Vestaboard-Token` value.
    /// - Returns: A `FetchedMessage` containing the board state and API message ID.
    func fetchCurrentMessage(token: String) async throws -> FetchedMessage {
        guard !token.isEmpty else { throw ClientError.noToken }

        var request = URLRequest(url: baseURL)
        request.setValue(token, forHTTPHeaderField: "X-Vestaboard-Token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse(0)
        }
        guard (200...299).contains(http.statusCode) else {
            throw ClientError.invalidResponse(http.statusCode)
        }

        let apiResponse = try JSONDecoder().decode(CloudAPIResponse.self, from: data)

        // The `layout` field is a JSON string containing a 2D array.
        guard let layoutData = apiResponse.currentMessage.layout.data(using: .utf8) else {
            throw ClientError.decodingFailed("layout is not valid UTF-8")
        }

        let layout = try JSONDecoder().decode(BoardLayout.self, from: layoutData)

        let rows = layout.count
        let columns = layout.first?.count ?? 22

        return FetchedMessage(
            id: apiResponse.currentMessage.id,
            boardState: BoardState(rows: rows, columns: columns, layout: layout)
        )
    }

    // MARK: - Shared storage (App Group file container)
    //
    // The API token, board cache, and manual-mode flag are all stored as
    // files inside the App Group shared container so the app, widget
    // extension, and poller can all access them.

    private static let tokenFile = "api_token"

    /// Reads the API token from the App Group shared container.
    static func storedToken() -> String? {
        guard let url = sharedFileURL(tokenFile) else {
            storageLog.warning("storedToken: no shared container available")
            return nil
        }
        guard let data = try? Data(contentsOf: url),
              let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            storageLog.warning("storedToken: nil (no file at \(url.path, privacy: .public))")
            return nil
        }
        storageLog.info("storedToken: found (\(token.count, privacy: .public) chars)")
        return token
    }

    /// Saves the API token to the App Group shared container.
    static func storeToken(_ token: String) {
        guard let url = sharedFileURL(tokenFile) else {
            storageLog.error("storeToken: no shared container available")
            return
        }
        do {
            try token.data(using: .utf8)!.write(to: url, options: .atomic)
            storageLog.info("storeToken: wrote to \(url.path, privacy: .public)")
        } catch {
            storageLog.error("storeToken failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// URL of the App Group shared container directory.
    ///
    /// Both the app and widget extension share this directory when their
    /// provisioning profiles authorise the App Group named in `branding.yml`.
    /// Files are written atomically so a reader never sees a partial write.
    private static let containerURL: URL? = {
        guard let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedKeys.appGroup
        ) else {
            storageLog.error("FileManager returned nil for App Group '\(SharedKeys.appGroup)'")
            return nil
        }
        storageLog.info("App Group container: \(url.path, privacy: .public)")
        // On macOS the URL is always non-nil, but the directory may not exist
        // if the provisioning profile is wrong.
        if !FileManager.default.fileExists(atPath: url.path) {
            storageLog.warning("App Group container directory does not exist at \(url.path, privacy: .public)")
        }
        // Note: FileManager.isWritableFile(atPath:) returns false for App Group
        // containers on macOS even when they are actually writable — skip that
        // check to avoid a misleading warning.
        return url
    }()

    /// Resolved path for a named file inside the shared container.
    /// Visible to `MessageHistory` for history persistence.
    static func sharedFileURL(_ filename: String) -> URL? {
        containerURL?.appendingPathComponent(filename)
    }

    // MARK: - Manual mode flag

    private static let manualModeFile = "manual_mode.json"

    /// Sets or clears the cross-process manual mode flag.
    static func setManualMode(_ enabled: Bool) {
        guard let url = sharedFileURL(manualModeFile) else { return }
        do {
            let data = try JSONEncoder().encode(enabled)
            try data.write(to: url, options: .atomic)
            storageLog.info("setManualMode: \(enabled) → \(url.path, privacy: .public)")
        } catch {
            storageLog.error("setManualMode failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Reads the cross-process manual mode flag.
    static func isManualMode() -> Bool {
        guard let url = sharedFileURL(manualModeFile),
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Bool.self, from: data) else {
            return false
        }
        return value
    }

    // MARK: - Board cache

    private static let boardCacheFile = "cached_board.json"

    /// Caches a board state for offline widget rendering.
    static func cacheBoardState(_ state: BoardState) {
        guard let url = sharedFileURL(boardCacheFile) else {
            storageLog.error("cacheBoardState: no shared container available")
            return
        }
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: url, options: .atomic)
            storageLog.info("cacheBoardState: wrote \(data.count) bytes to \(url.path, privacy: .public)")
        } catch {
            storageLog.error("cacheBoardState failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Reads the cached board state.
    static func cachedBoardState() -> BoardState? {
        guard let url = sharedFileURL(boardCacheFile) else {
            storageLog.warning("cachedBoardState: no shared container available")
            return nil
        }
        guard let data = try? Data(contentsOf: url) else {
            storageLog.warning("cachedBoardState: no file at \(url.path, privacy: .public)")
            return nil
        }
        storageLog.info("cachedBoardState: read \(data.count) bytes from \(url.path, privacy: .public)")
        return try? JSONDecoder().decode(BoardState.self, from: data)
    }
}
