import AVFoundation
import Observation

/// Plays a short mechanical click for each split-flap state change.
///
/// During mass board transitions, the number of clicks per frame is capped
/// so the sound stays proportional to the visual activity without
/// overwhelming. Single-cell clicks in manual mode are always 1:1.
@Observable
final class FlapSound {

    // MARK: - Sound mode

    private static let soundModeFile = "sound_mode.json"

    /// Current sound mode. Changing persists immediately.
    var mode: SoundMode {
        didSet { persistMode() }
    }

    /// Convenience for legacy call sites.
    var isEnabled: Bool { mode != .muted }

    // MARK: - Audio engine

    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    private var clickPlayers: [AVAudioPlayerNode] = []
    private var clickBuffers: [AVAudioPCMBuffer] = []
    private var nextPlayerIndex = 0
    private static let poolSize = 16
    private static let variationCount = 6

    /// Frames to skip after each click during transitions.
    private static let frameSkip = 4
    private var skipCounter = 0


    // Chime layer: a single player for the pre-transition tone.
    private var chimePlayer: AVAudioPlayerNode?
    private var chimeBuffer: AVAudioPCMBuffer?

    private var engineReady = false

    // MARK: - Initialisation

    init() {
        mode = Self.loadMode()
        setupEngine()
    }

    // MARK: - Public API

    /// Called once per frame tick with the number of flap steps that
    /// completed.  Throttled to one click per `clickCooldown` so the
    /// sound matches the mechanical pace of the board rather than the
    /// display refresh rate.
    func flaps(_ count: Int) {
        guard mode == .chimeAndFlap, engineReady, count > 0,
              !clickPlayers.isEmpty, !clickBuffers.isEmpty else { return }
        if skipCounter > 0 {
            skipCounter -= 1
            return
        }
        skipCounter = Self.frameSkip

        // Scale the number of simultaneous clicks with flap activity.
        // 1–2 flaps = 1 click, 3–10 = 2, 11+ = 3.  All start on the
        // same frame so they're perfectly in sync — thicker, not noisier.
        // Capped at 3 voices to avoid overwhelming Core Audio
        // (HALC_ProxyIOContext overload warnings).
        let voices: Int
        switch count {
        case 1...2:  voices = 1
        case 3...10: voices = 2
        default:     voices = 3
        }

        for _ in 0..<voices {
            let buf = clickBuffers[Int.random(in: 0..<clickBuffers.count)]
            let player = clickPlayers[nextPlayerIndex]
            nextPlayerIndex = (nextPlayerIndex + 1) % clickPlayers.count
            player.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
            if !player.isPlaying { player.play() }
        }
    }

    /// No-op kept for API compatibility with `BoardAnimator.onIdle`.
    func idleFrame() {}

    /// Plays a soft chime to signal an incoming board transition.
    func playChime() {
        guard mode != .muted, engineReady,
              let player = chimePlayer, let buf = chimeBuffer else { return }
        player.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        if !player.isPlaying { player.play() }
    }

    // MARK: - Engine setup

    private func setupEngine() {
        for _ in 0..<Self.variationCount {
            if let buf = makeClickBuffer() { clickBuffers.append(buf) }
        }
        guard !clickBuffers.isEmpty else { return }

        let mixer = engine.mainMixerNode

        // Click player pool.
        for _ in 0..<Self.poolSize {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: mixer, format: format)
            clickPlayers.append(player)
        }

        // --- Chime buffer + player ---
        if let buf = makeChimeBuffer() {
            chimeBuffer = buf
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: mixer, format: format)
            chimePlayer = player
        }

        do {
            try engine.start()
            for player in clickPlayers { player.play() }
            chimePlayer?.play()
            engineReady = true
        } catch {
            clickPlayers.removeAll()
            clickBuffers.removeAll()
            chimePlayer = nil
            chimeBuffer = nil
        }
    }

    // MARK: - Click synthesis

    /// ~45 ms pink-noise burst shaped by exponential decay.
    /// Each variation has a slightly different decay rate so the
    /// repeated clicks feel natural.
    private func makeClickBuffer() -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let frameCount = AVAudioFrameCount(sampleRate * 0.045)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channelData = buffer.floatChannelData else { return nil }
        buffer.frameLength = frameCount
        let ptr = channelData[0]

        let decayRate = Float.random(in: 37...47)
        let amplitude: Float = 0.18

        // 0.5 ms raised-cosine attack softens the initial transient
        // so stacked voices don't produce a harsh combined click.
        let attackSamples = Int(sampleRate * 0.0005)

        var b0: Float = 0, b1: Float = 0, b2: Float = 0
        var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0

        for i in 0..<Int(frameCount) {
            let t = Float(i) / Float(frameCount)
            let white = Float.random(in: -1...1)

            b0 = 0.99886 * b0 + white * 0.0555179
            b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520
            b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522
            b5 = -0.7616 * b5 - white * 0.0168980
            let pink = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362) * 0.11
            b6 = white * 0.115926

            let envelope = exp(-t * decayRate)
            var sample = pink * envelope * amplitude
            if i < attackSamples {
                sample *= 0.5 * (1.0 - cos(.pi * Float(i) / Float(attackSamples)))
            }
            ptr[i] = sample
        }
        return buffer
    }

    // MARK: - Chime synthesis

    /// ~800 ms train-station departure chime.
    ///
    /// The same bell tone (Bb4) struck twice, 150 ms apart, each with a
    /// fundamental + soft 2nd and 3rd harmonics for rich metallic
    /// resonance. A 3 ms raised-cosine attack softens the onset.
    private func makeChimeBuffer() -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.8  // seconds
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channelData = buffer.floatChannelData else { return nil }
        buffer.frameLength = frameCount
        let ptr = channelData[0]

        let twoPi_SR = 2.0 * Float.pi / Float(sampleRate)
        let attackSamples = Int(sampleRate * 0.003)

        let freq: Float = 466.16  // Bb4

        // Strike 1: starts at t=0
        let decay1: Float = 4.5
        let onset1 = 0

        // Strike 2: same note, 150 ms later
        let decay2: Float = 4.0
        let onset2 = Int(sampleRate * 0.15)

        let amplitude: Float = 0.30

        for i in 0..<Int(frameCount) {
            var sample: Float = 0

            // --- Strike 1 ---
            if i >= onset1 {
                let n = Float(i - onset1)
                let t = n / Float(sampleRate)
                let env = exp(-t * decay1)
                let tone = sin(n * twoPi_SR * freq)
                         + 0.5  * sin(n * twoPi_SR * freq * 2)
                         + 0.25 * sin(n * twoPi_SR * freq * 3)
                var s = tone * env * amplitude * 0.45
                let a = i - onset1
                if a < attackSamples {
                    s *= 0.5 * (1.0 - cos(.pi * Float(a) / Float(attackSamples)))
                }
                sample += s
            }

            // --- Strike 2 ---
            if i >= onset2 {
                let n = Float(i - onset2)
                let t = n / Float(sampleRate)
                let env = exp(-t * decay2)
                let tone = sin(n * twoPi_SR * freq)
                         + 0.5  * sin(n * twoPi_SR * freq * 2)
                         + 0.25 * sin(n * twoPi_SR * freq * 3)
                var s = tone * env * amplitude * 0.45
                let a = i - onset2
                if a < attackSamples {
                    s *= 0.5 * (1.0 - cos(.pi * Float(a) / Float(attackSamples)))
                }
                sample += s
            }

            ptr[i] = sample
        }
        return buffer
    }

    // MARK: - Persistence

    private func persistMode() {
        guard let url = VestaboardClient.sharedFileURL(Self.soundModeFile) else { return }
        let data = try? JSONEncoder().encode(mode)
        try? data?.write(to: url, options: .atomic)
    }

    private static func loadMode() -> SoundMode {
        guard let url = sharedFileURL(soundModeFile),
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(SoundMode.self, from: data) else {
            return .chimeAndFlap
        }
        return value
    }

    private static func sharedFileURL(_ filename: String) -> URL? {
        VestaboardClient.sharedFileURL(filename)
    }
}
