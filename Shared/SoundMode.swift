/// The three sound states, cycled by the footer button / Cmd+S.
enum SoundMode: String, Codable {
    /// Chime before transitions + flap clicks during animation.
    case chimeAndFlap
    /// Chime only — no flap clicks.
    case chimeOnly
    /// All sound off.
    case muted

    /// Advance to the next mode in the cycle.
    var next: SoundMode {
        switch self {
        case .chimeAndFlap: return .chimeOnly
        case .chimeOnly:    return .muted
        case .muted:        return .chimeAndFlap
        }
    }

    /// SF Symbol name for the footer icon.
    var iconName: String {
        switch self {
        case .chimeAndFlap: return "speaker.wave.2"
        case .chimeOnly:    return "speaker.wave.1"
        case .muted:        return "speaker.slash"
        }
    }

    /// Icon opacity for the footer button.
    var iconOpacity: Double {
        switch self {
        case .chimeAndFlap: return 0.5
        case .chimeOnly:    return 0.4
        case .muted:        return 0.25
        }
    }
}
