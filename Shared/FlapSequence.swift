import Foundation

/// Defines the circular order of character codes on the Vestaboard's split-flap mechanism.
///
/// Each physical flap module has a strip of characters arranged in a loop. When the motor
/// engages, flaps advance **forward** through this fixed sequence until the target character
/// is reached — the strip never reverses. This type models that circular linked list so the
/// animation can faithfully reproduce the mechanical cycling behavior.
enum FlapSequence {

    // MARK: - The circular sequence

    /// All valid character codes in the order they appear on the physical flap strip.
    /// This is the "linked list" — index *n*'s successor is index *(n+1) % count*.
    static let codes: [Int] = {
        var c: [Int] = [0]                                      // blank
        c.append(contentsOf: 1...26)                             // A–Z
        c.append(contentsOf: 27...36)                            // 1–9, 0
        c.append(contentsOf: [37, 38, 39, 40, 41, 42])          // ! @ # $ ( )
        c.append(44)                                             // -
        c.append(contentsOf: [46, 47, 48, 49, 50])              // + & = ; :
        c.append(contentsOf: [52, 53, 54, 55, 56])              // ' " % , .
        c.append(contentsOf: [59, 60])                           // / ?
        c.append(62)                                             // °
        c.append(contentsOf: 63...71)                            // color chips
        return c
    }()

    /// O(1) lookup: character code → position in the circular sequence.
    private static let indexOfCode: [Int: Int] = {
        Dictionary(uniqueKeysWithValues: codes.enumerated().map { ($1, $0) })
    }()

    /// Total number of distinct positions in the sequence.
    static var count: Int { codes.count }

    // MARK: - Traversal

    /// Returns the next character code in the circular sequence.
    ///
    /// If `code` is not part of the sequence (e.g. an unused Vestaboard code),
    /// the sequence wraps back to blank (0).
    static func next(after code: Int) -> Int {
        guard let idx = indexOfCode[code] else { return 0 }
        return codes[(idx + 1) % codes.count]
    }

    /// Returns the previous character code in the circular sequence.
    static func previous(before code: Int) -> Int {
        guard let idx = indexOfCode[code] else { return 0 }
        return codes[(idx - 1 + codes.count) % codes.count]
    }

    /// Number of **forward** steps required to reach `target` from `current`.
    ///
    /// Because the strip only moves in one direction, this always counts forward
    /// around the loop. Returns 0 when the codes are identical.
    static func forwardSteps(from current: Int, to target: Int) -> Int {
        guard let ci = indexOfCode[current], let ti = indexOfCode[target] else { return 0 }
        if ci == ti { return 0 }
        return (ti - ci + codes.count) % codes.count
    }
}
