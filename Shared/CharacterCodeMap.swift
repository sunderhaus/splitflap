import SwiftUI

/// Visual representation of a single Vestaboard character code.
struct CharacterDisplay {
    /// The text glyph to show (nil for color-only cells like color chips)
    let glyph: String?
    /// Foreground color for the glyph
    let foreground: Color
    /// Background color for the cell
    let background: Color
    /// Whether this is a solid color chip (no glyph)
    let isColorChip: Bool
}

/// Maps Vestaboard character codes (0–71) to display values.
enum CharacterCodeMap {

    // MARK: - Colors matching the physical Vestaboard

    /// The dark background of each flap cell
    static let flapBackground = Color(red: 0.10, green: 0.10, blue: 0.18) // ~#1a1a2e
    /// The overall board frame
    static let boardBackground = Color(red: 0.07, green: 0.07, blue: 0.12) // ~#121220
    /// Letter/symbol foreground on a standard flap
    static let flapForeground = Color(red: 0.95, green: 0.93, blue: 0.88) // warm white

    // Color chip colors
    static let chipRed    = Color(red: 0.90, green: 0.15, blue: 0.15)
    static let chipOrange = Color(red: 0.95, green: 0.55, blue: 0.10)
    static let chipYellow = Color(red: 0.95, green: 0.85, blue: 0.15)
    static let chipGreen  = Color(red: 0.15, green: 0.75, blue: 0.30)
    static let chipBlue   = Color(red: 0.15, green: 0.45, blue: 0.90)
    static let chipViolet = Color(red: 0.55, green: 0.20, blue: 0.80)
    static let chipWhite  = Color.white
    static let chipBlack  = Color.black

    // MARK: - Lookup

    /// Returns the display info for a given character code.
    static func display(for code: Int) -> CharacterDisplay {
        switch code {
        // 0 = Blank
        case 0:
            return CharacterDisplay(glyph: nil, foreground: .clear, background: flapBackground, isColorChip: false)

        // 1–26 = A–Z
        case 1...26:
            let letter = String(UnicodeScalar(64 + code)!) // 65=A
            return CharacterDisplay(glyph: letter, foreground: flapForeground, background: flapBackground, isColorChip: false)

        // 27–36 = digits 1–9, 0
        case 27...35:
            let digit = String(code - 26) // 27→"1", 35→"9"
            return CharacterDisplay(glyph: digit, foreground: flapForeground, background: flapBackground, isColorChip: false)
        case 36:
            return CharacterDisplay(glyph: "0", foreground: flapForeground, background: flapBackground, isColorChip: false)

        // Punctuation
        case 37: return glyph("!")
        case 38: return glyph("@")
        case 39: return glyph("#")
        case 40: return glyph("$")
        case 41: return glyph("(")
        case 42: return glyph(")")
        // 43 is unused
        case 44: return glyph("-")
        // 45 is unused
        case 46: return glyph("+")
        case 47: return glyph("&")
        case 48: return glyph("=")
        case 49: return glyph(";")
        case 50: return glyph(":")
        // 51 is unused
        case 52: return glyph("'")
        case 53: return glyph("\"")
        case 54: return glyph("%")
        case 55: return glyph(",")
        case 56: return glyph(".")
        // 57, 58 unused
        case 59: return glyph("/")
        case 60: return glyph("?")
        // 61 unused
        case 62: return glyph("°") // degree / heart on Note

        // Color chips
        case 63: return colorChip(chipRed)
        case 64: return colorChip(chipOrange)
        case 65: return colorChip(chipYellow)
        case 66: return colorChip(chipGreen)
        case 67: return colorChip(chipBlue)
        case 68: return colorChip(chipViolet)
        case 69: return colorChip(chipWhite)
        case 70: return colorChip(chipBlack)
        case 71: return CharacterDisplay(glyph: nil, foreground: .clear, background: flapForeground, isColorChip: true) // "Filled"

        default:
            // Unknown code → blank
            return CharacterDisplay(glyph: nil, foreground: .clear, background: flapBackground, isColorChip: false)
        }
    }

    // MARK: - Widget palette
    //
    // macOS fades background widgets via the compositor.  The faithful dark
    // palette (luminance ≈ 0.08–0.12) collapses to a uniform grey when faded.
    // These brighter variants keep the grid structure legible while still
    // reading as a dark Vestaboard in full-color mode.

    /// Cell background for widget rendering — brighter than `flapBackground`
    /// so individual cells remain distinguishable after the compositor fade.
    static let widgetFlapBackground = Color(red: 0.22, green: 0.22, blue: 0.33)

    /// Board frame/gap colour for widgets — darker than the cells to maximise
    /// the luminance delta that survives the fade.
    static let widgetBoardBackground = Color(red: 0.04, green: 0.04, blue: 0.07)

    // MARK: - Vibrant mode support

    /// Board background for vibrant (monochrome) widget rendering.
    /// Clear lets the desktop blur show through the grid gaps.
    static let vibrantBoardBackground = Color.clear

    /// Returns display info remapped for WidgetKit's vibrant rendering mode.
    ///
    /// The system converts luminance → opacity: bright content appears as
    /// frosted white; dark content becomes transparent.  We invert the palette
    /// so cells render as visible bright rectangles with dark character cutouts.
    static func display(for code: Int, vibrant: Bool) -> CharacterDisplay {
        let standard = display(for: code)
        guard vibrant else { return standard }

        if standard.isColorChip {
            // Map color chips to distinct luminance levels so they remain
            // visually distinguishable even without hue information.
            let luminance: Double = switch code {
            case 63: 0.55   // Red
            case 64: 0.65   // Orange
            case 65: 0.85   // Yellow
            case 66: 0.50   // Green
            case 67: 0.40   // Blue
            case 68: 0.35   // Violet
            case 69: 1.0    // White
            case 70: 0.15   // Black
            case 71: 0.80   // Filled
            default: 0.50
            }
            return CharacterDisplay(
                glyph: nil, foreground: .clear,
                background: Color(white: luminance), isColorChip: true
            )
        }

        if standard.glyph == nil {
            // Blank cells: fully transparent so they disappear in vibrant mode
            return CharacterDisplay(
                glyph: nil, foreground: .clear,
                background: .clear, isColorChip: false
            )
        }
        // Text cells: bright glyph on transparent background
        return CharacterDisplay(
            glyph: standard.glyph,
            foreground: .white,
            background: .clear,
            isColorChip: false
        )
    }

    // MARK: - Reverse lookup (keystroke → code)

    /// Maps a typed keystroke character to its Vestaboard character code.
    /// Returns `nil` when the character is not part of the Vestaboard
    /// character set (https://docs.vestaboard.com/docs/charactercodes/).
    /// Color chips (63–71) are not keystroke-addressable.
    static func code(forKeystroke character: Character) -> Int? {
        // Letters: case-insensitive A–Z → 1…26
        if character.isLetter, let scalar = character.uppercased().unicodeScalars.first {
            let v = Int(scalar.value)
            if v >= 65 && v <= 90 { return v - 64 }
        }
        // Digits: 1–9 → 27…35, 0 → 36
        switch character {
        case "0": return 36
        case "1": return 27
        case "2": return 28
        case "3": return 29
        case "4": return 30
        case "5": return 31
        case "6": return 32
        case "7": return 33
        case "8": return 34
        case "9": return 35
        case " ": return 0
        case "!": return 37
        case "@": return 38
        case "#": return 39
        case "$": return 40
        case "(": return 41
        case ")": return 42
        case "-": return 44
        case "+": return 46
        case "&": return 47
        case "=": return 48
        case ";": return 49
        case ":": return 50
        case "'": return 52
        case "\"": return 53
        case "%": return 54
        case ",": return 55
        case ".": return 56
        case "/": return 59
        case "?": return 60
        case "°": return 62
        default: return nil
        }
    }

    // MARK: - Helpers

    private static func glyph(_ char: String) -> CharacterDisplay {
        CharacterDisplay(glyph: char, foreground: flapForeground, background: flapBackground, isColorChip: false)
    }

    private static func colorChip(_ color: Color) -> CharacterDisplay {
        CharacterDisplay(glyph: nil, foreground: .clear, background: color, isColorChip: true)
    }
}
