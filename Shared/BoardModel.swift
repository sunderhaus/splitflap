import Foundation

/// A 2D grid of Vestaboard character codes (6×22 for Flagship, 3×15 for Note).
typealias BoardLayout = [[Int]]

/// (row, column) coordinate on the board grid.
struct BoardCoordinate: Equatable, Hashable {
    let row: Int
    let col: Int
}

/// API response from `GET https://cloud.vestaboard.com/`
struct CloudAPIResponse: Decodable {
    let currentMessage: CurrentMessage
}

struct CurrentMessage: Decodable {
    /// JSON string that decodes to `BoardLayout`
    let layout: String
    let id: String
}

/// Resolved board state ready for rendering.
struct BoardState: Codable, Equatable {
    let rows: Int
    let columns: Int
    let layout: BoardLayout

    /// Flagship default: 6 rows × 22 columns, all blank
    static let placeholder = BoardState(
        rows: 6,
        columns: 22,
        layout: Array(repeating: Array(repeating: 0, count: 22), count: 6)
    )

    /// Example "HELLO WORLD" board for widget gallery snapshots
    static let snapshot: BoardState = {
        var layout = Array(repeating: Array(repeating: 0, count: 22), count: 6)
        // Row 2: "     HELLO WORLD      "
        let hello: [Int] = [0, 0, 0, 0, 0, 8, 5, 12, 12, 15, 0, 23, 15, 18, 12, 4, 0, 0, 0, 0, 0, 0]
        layout[2] = hello
        return BoardState(rows: 6, columns: 22, layout: layout)
    }()

    /// Test pattern that tiles every character in `FlapSequence` across the 6×22 grid.
    /// 132 cells / 66 characters = exactly 2 full passes through the sequence.
    static let testPattern: BoardState = {
        let codes = FlapSequence.codes
        var index = 0
        let layout: BoardLayout = (0..<6).map { _ in
            (0..<22).map { _ in
                defer { index += 1 }
                return codes[index % codes.count]
            }
        }
        return BoardState(rows: 6, columns: 22, layout: layout)
    }()
}

// MARK: - API fetch result

/// The result of a successful `fetchCurrentMessage` call, bundling the
/// decoded board layout with the message ID from the Cloud API.
struct FetchedMessage {
    /// The message UUID returned by the API (`currentMessage.id`).
    let id: String
    /// The decoded board layout.
    let boardState: BoardState
}

// MARK: - Board mutation

extension BoardState {
    /// Returns a new board with the character at (row, col) advanced one
    /// step forward in `FlapSequence` — wrapping at the end of the strip.
    func advancing(row: Int, col: Int) -> BoardState {
        guard row >= 0, row < rows, col >= 0, col < columns else { return self }
        var newLayout = layout
        newLayout[row][col] = FlapSequence.next(after: layout[row][col])
        return BoardState(rows: rows, columns: columns, layout: newLayout)
    }
}

// MARK: - Matrix text serialisation

extension BoardLayout {
    /// Serialises the layout to comma-separated character codes, one row per
    /// line — the format used by the Code Matrix composer and the "Copy Matrix"
    /// button in the info popover.
    var matrixString: String {
        map { row in row.map(String.init).joined(separator: ",") }
            .joined(separator: "\n")
    }
}

// MARK: - App Group shared storage key

enum SharedKeys {
    static let appGroup = Branding.appGroupIdentifier
    static let apiToken = "vestaboard_api_token"
    static let cachedBoard = "vestaboard_cached_board"
    static let manualMode = "vestaboard_manual_mode"
}
