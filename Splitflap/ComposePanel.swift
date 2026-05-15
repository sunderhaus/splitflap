import SwiftUI

// MARK: - Compose mode enum

enum ComposeMode: String, CaseIterable, Identifiable {
    case autoFormat = "Auto-Format"
    case matrixPaste = "Code Matrix"
    case freeform = "Freeform"
    case cursor = "Cursor"

    var id: String { rawValue }
}

// MARK: - ComposePanel

/// Toolbar-style panel that slides in below the board grid during message
/// composition.  Provides three editing modes and Send / Cancel actions.
struct ComposePanel: View {

    /// The live-preview board state — written by the panel, read by the
    /// parent's `AnimatedBoardView`.
    @Binding var previewState: BoardState
    /// Currently selected character code for freeform painting.
    @Binding var freeformSelectedCode: Int?
    /// When `true`, the next board click picks a source code and replaces
    /// all matching cells with the selected freeform character.
    @Binding var replaceArmed: Bool

    /// Called when the user taps Send.  The closure receives the final
    /// `BoardLayout` and should POST it to the Cloud API.
    var onSend: (BoardLayout) -> Void
    /// Called when the user cancels composition.
    var onCancel: () -> Void
    /// The most recent board state from history, used by the Restore button.
    var latestHistoryState: BoardState?

    /// The current compose mode, exposed so the parent can adjust
    /// transition behavior (e.g. full transition for auto-format).
    @Binding var mode: ComposeMode

    // Auto-Format state
    @State private var autoText: String = ""
    @State private var formatTask: Task<Void, Never>?

    // Matrix Paste state
    @State private var matrixText: String = ""

    // Sending state
    @State private var isSending = false
    @State private var errorMessage: String?

    // MARK: - Body

    var body: some View {
        VStack(spacing: 8) {
            // Mode picker
            HStack(spacing: 2) {
                ForEach(ComposeMode.allCases) { m in
                    Button {
                        mode = m
                    } label: {
                        Text(m.rawValue)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(mode == m ? .white : .white.opacity(0.55))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(mode == m ? Color.blue : Color.white.opacity(0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(
                                        mode == m ? Color.clear : Color.white.opacity(0.12),
                                        lineWidth: 0.5
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Mode-specific content
            switch mode {
            case .autoFormat:
                autoFormatContent
            case .matrixPaste:
                matrixPasteContent
            case .freeform:
                freeformContent
            case .cursor:
                cursorContent
            }

            // Error display
            if let error = errorMessage {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            // Action row: Cancel, utility buttons, Send
            HStack(spacing: 10) {
                Button("Cancel") {
                    onCancel()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .font(.system(size: 12, weight: .medium))

                Spacer()

                boardUtilityButton("Clear", systemImage: "xmark.circle") {
                    previewState = .placeholder
                }

                if mode == .freeform, let code = freeformSelectedCode {
                    boardUtilityButton("Fill", systemImage: "rectangle.inset.filled") {
                        let layout = Array(repeating: Array(repeating: code, count: 22), count: 6)
                        previewState = BoardState(rows: 6, columns: 22, layout: layout)
                    }
                }

                if mode == .freeform, freeformSelectedCode != nil {
                    boardUtilityButton(
                        "Replace",
                        systemImage: replaceArmed ? "arrow.2.squarepath" : "arrow.triangle.2.circlepath",
                        highlighted: replaceArmed
                    ) {
                        replaceArmed.toggle()
                    }
                }

                if let state = latestHistoryState {
                    boardUtilityButton("Restore", systemImage: "arrow.counterclockwise") {
                        previewState = state
                        if mode == .matrixPaste {
                            matrixText = state.layout.matrixString
                        }
                    }
                }

                Spacer()

                Button {
                    onSend(previewState.layout)
                } label: {
                    if isSending {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 60)
                    } else {
                        Text("Send")
                            .frame(width: 60)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
                .disabled(isSending || previewState == .placeholder)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(CharacterCodeMap.widgetBoardBackground)
        .onAppear {
            if mode == .matrixPaste {
                matrixText = previewState.layout.matrixString
            }
        }
        .onChange(of: mode) { _, newMode in
            // Reset freeform selection when leaving freeform mode.
            if newMode != .freeform {
                freeformSelectedCode = nil
            } else {
                // Default to blank (0) when entering freeform.
                freeformSelectedCode = 0
            }
            // Sync matrix text to current board state when entering Code Matrix.
            if newMode == .matrixPaste {
                matrixText = previewState.layout.matrixString
            }
        }
    }

    // MARK: - Utility button helper

    @ViewBuilder
    private func boardUtilityButton(
        _ title: String,
        systemImage: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(highlighted ? .white : .white.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    highlighted
                        ? AnyShapeStyle(Color.blue)
                        : AnyShapeStyle(Color.clear)
                )
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Auto-Format

    private var autoFormatContent: some View {
        ZStack(alignment: .leading) {
            if autoText.isEmpty {
                Text("Type your message…")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.35))
                    .allowsHitTesting(false)
            }
            TextField("", text: $autoText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .onChange(of: autoText) { _, newValue in
                    debounceFormat(text: newValue)
                }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private func debounceFormat(text: String) {
        formatTask?.cancel()
        guard !text.isEmpty else {
            previewState = .placeholder
            return
        }
        formatTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                let layout = try await VestaboardClient().formatMessage(text)
                guard !Task.isCancelled else { return }
                let rows = layout.count
                let cols = layout.first?.count ?? 22
                previewState = BoardState(rows: rows, columns: cols, layout: layout)
                errorMessage = nil
            } catch {
                if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Matrix Paste

    private var matrixPasteContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Paste character codes (comma/space separated, optional newlines for rows):")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))

            TextEditor(text: $matrixText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white)
                .frame(height: 60)
                .scrollContentBackground(.hidden)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                )
                .onChange(of: matrixText) { _, newValue in
                    parseMatrix(newValue)
                }
        }
    }

    /// Parses a string of character codes into a `BoardLayout` and updates
    /// the preview.  Supports two formats:
    /// - With newlines: each line becomes a row.
    /// - Without newlines: flat list chunked into rows of 22.
    private func parseMatrix(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            previewState = .placeholder
            return
        }

        let lines = trimmed.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let hasNewlines = lines.count > 1
        var layout: BoardLayout

        if hasNewlines {
            // Each line → one row
            layout = lines.map { line in
                parseCodes(from: line)
            }
        } else {
            // Single stream → chunk into rows of 22
            let allCodes = parseCodes(from: trimmed)
            layout = stride(from: 0, to: allCodes.count, by: 22).map { start in
                Array(allCodes[start..<min(start + 22, allCodes.count)])
            }
        }

        // Pad / truncate to 6 rows × 22 columns
        while layout.count < 6 {
            layout.append(Array(repeating: 0, count: 22))
        }
        layout = Array(layout.prefix(6))
        layout = layout.map { row in
            var r = row
            while r.count < 22 { r.append(0) }
            return Array(r.prefix(22))
        }

        previewState = BoardState(rows: 6, columns: 22, layout: layout)
        errorMessage = nil
    }

    /// Extracts integer character codes from a string, separated by commas
    /// and/or whitespace.
    private func parseCodes(from string: String) -> [Int] {
        string
            .replacingOccurrences(of: ",", with: " ")
            .split(separator: " ")
            .compactMap { Int($0) }
            .map { max(0, min($0, 71)) }
    }

    // MARK: - Freeform

    private var freeformContent: some View {
        VStack(spacing: 4) {
            Text("Select a character, then click a cell on the board:")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))

            CharacterPicker(selectedCode: $freeformSelectedCode)
        }
    }

    // MARK: - Cursor

    private var cursorContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Click a cell on the board, then type. ⌘+Enter to send.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
            Text("Arrows move • Backspace clears • Tab cycles colors • invalid keys flash red")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Character Picker (Freeform mode)

/// A grid of all valid `FlapSequence` characters.  Tapping one selects it
/// for painting onto the board.
struct CharacterPicker: View {
    @Binding var selectedCode: Int?

    /// 22 characters per row matches the board width.
    private let columnsPerRow = 22
    private let cellSize: CGFloat = 22
    private let cellHeight: CGFloat = 28

    private var rows: [[Int]] {
        stride(from: 0, to: FlapSequence.codes.count, by: columnsPerRow).map { start in
            Array(FlapSequence.codes[start..<min(start + columnsPerRow, FlapSequence.codes.count)])
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(rows.indices, id: \.self) { rowIdx in
                HStack(spacing: 2) {
                    ForEach(rows[rowIdx], id: \.self) { code in
                        pickerCell(code: code)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func pickerCell(code: Int) -> some View {
        let display = CharacterCodeMap.display(for: code)
        let isSelected = selectedCode == code

        ZStack {
            display.background
            if let glyph = display.glyph {
                Text(glyph)
                    .font(.system(size: cellHeight * 0.55, weight: .bold, design: .monospaced))
                    .foregroundStyle(display.foreground)
                    .minimumScaleFactor(0.5)
            }
        }
        .frame(width: cellSize, height: cellHeight)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 2)
        )
        .onTapGesture {
            selectedCode = code
        }
    }
}
