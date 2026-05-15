import SwiftUI

/// Drag handle: intercepts mouseDown/mouseDragged and repositions the
/// window via `setFrameOrigin`.  Used on the footer bar and top bezel
/// so the window remains draggable even when `isMovableByWindowBackground`
/// is disabled in manual mode.
struct WindowDragBar: NSViewRepresentable {
    /// Optional closure fired when the user clicks without dragging.
    var onTap: (() -> Void)? = nil

    func makeNSView(context: Context) -> NSView {
        let view = DragView()
        view.onTap = onTap
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? DragView)?.onTap = onTap
    }

    private final class DragView: NSView {
        var onTap: (() -> Void)?
        private var startOrigin: NSPoint = .zero
        private var startMouse: NSPoint = .zero
        /// Movement below this threshold (points) counts as a tap, not a drag.
        private let tapThreshold: CGFloat = 3

        override func mouseDown(with event: NSEvent) {
            guard let w = window else { return super.mouseDown(with: event) }
            startOrigin = w.frame.origin
            startMouse = NSEvent.mouseLocation
        }

        override func mouseDragged(with event: NSEvent) {
            guard let w = window else { return }
            let now = NSEvent.mouseLocation
            w.setFrameOrigin(NSPoint(
                x: startOrigin.x + now.x - startMouse.x,
                y: startOrigin.y + now.y - startMouse.y
            ))
        }

        override func mouseUp(with event: NSEvent) {
            let end = NSEvent.mouseLocation
            let dx = abs(end.x - startMouse.x)
            let dy = abs(end.y - startMouse.y)
            if dx < tapThreshold, dy < tapThreshold {
                onTap?()
            }
        }
    }
}

struct FooterView: View {
    var isLoading: Bool = false
    var soundMode: SoundMode = .chimeAndFlap
    var onToggleSound: () -> Void = {}
    @State private var isHovering = false
    @State private var flashTask: Task<Void, Never>?
    /// `true` while the steady-state `Branding.appName` label is shown;
    /// `false` while the co-brand (`{coBrandPrimary} × {coBrandSecondary}`)
    /// is shown during loading. Only used when `Branding.coBrandPrimary`
    /// is non-nil; otherwise the same single label pulses for both states.
    @State private var showAppBrand = true
    /// Opacity of whichever brand label is currently active. Driven by
    /// the transition / pulse Tasks so loading flips run sequentially
    /// (fade out → swap → fade in) with no crossfade.
    @State private var brandOpacity: Double = 1.0
    /// Long-running pulse Task while loading; cancelled when loading
    /// ends or the loading transition is interrupted.
    @State private var pulseTask: Task<Void, Never>? = nil
    /// Single-flight Task that runs a fade-out / swap / fade-in
    /// transition between the two brand labels.
    @State private var transitionTask: Task<Void, Never>? = nil

    /// Whether the sound button should be visible (hover or temporary flash).
    private var showSoundButton: Bool {
        isHovering || flashTask != nil
    }

    var body: some View {
        ZStack {
            // Drag handle — bottom layer so content receives hit tests first.
            WindowDragBar()

            // Center: brand label / loading indicator.
            HStack(spacing: 8) {
                Spacer()
                ZStack {
                    if let primary = Branding.coBrandPrimary, !primary.isEmpty {
                        HStack(spacing: 8) {
                            Text(primary)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))

                            Text(Branding.coBrandSeparator)
                                .font(.system(size: 13, weight: .light))
                                .foregroundStyle(.white.opacity(0.5))

                            Text(Branding.coBrandSecondary)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .opacity(showAppBrand ? 0 : brandOpacity)
                    }

                    Text(Branding.appName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .opacity(showAppBrand ? brandOpacity : 0)
                }
                .onChange(of: isLoading) { _, loading in
                    runBrandTransition(toLoading: loading)
                }
                Spacer()
            }

            // Sound toggle — lower-right corner, visible on hover.
            HStack {
                Spacer()
                Button(action: onToggleSound) {
                    Image(systemName: soundMode.iconName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(soundMode.iconOpacity))
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(.white.opacity(0.06))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Toggle sound")
                .onHover { hovering in
                    if hovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
                .padding(.trailing, 6)
                .opacity(showSoundButton ? 1 : 0)
                .animation(.easeInOut(duration: 0.25), value: showSoundButton)
            }
        }
        .padding(.vertical, 10)
        .background(CharacterCodeMap.widgetBoardBackground)
        .onHover { hovering in
            isHovering = hovering
        }
        .onChange(of: soundMode) { _, _ in
            // Flash the button when the mode changes (e.g. via Cmd+S).
            flashTask?.cancel()
            flashTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                flashTask = nil
            }
        }
    }

    // MARK: - Brand transition

    private static let fadeSeconds: Double = 0.45
    private static let pulseHalfSeconds: Double = 0.9
    private static let pulseLow: Double = 0.4

    /// Drives the fade-out → label swap → fade-in sequence whenever
    /// `isLoading` flips, then starts (or stops) the pulsing on the
    /// co-brand label. When `Branding.coBrandPrimary` is nil the swap is
    /// a no-op and the single `appName` label simply pulses during loading.
    private func runBrandTransition(toLoading loading: Bool) {
        pulseTask?.cancel()
        transitionTask?.cancel()

        let hasCoBrand = (Branding.coBrandPrimary?.isEmpty == false)

        transitionTask = Task {
            if hasCoBrand {
                // Fade out whichever label is currently visible.
                await fade(to: 0, duration: Self.fadeSeconds)
                if Task.isCancelled { return }

                // Swap labels while everything is invisible.
                showAppBrand = !loading

                // Fade the new label in.
                await fade(to: 1.0, duration: Self.fadeSeconds)
                if Task.isCancelled { return }
            } else {
                // No co-brand configured: keep showing appName, just bring
                // opacity back to full before pulsing kicks in.
                showAppBrand = true
                await fade(to: 1.0, duration: Self.fadeSeconds)
                if Task.isCancelled { return }
            }

            // Start the slow pulse only after the loading-state label is
            // fully visible.
            if loading {
                startPulsing()
            }
        }
    }

    private func startPulsing() {
        pulseTask?.cancel()
        pulseTask = Task {
            while !Task.isCancelled {
                await fade(to: Self.pulseLow, duration: Self.pulseHalfSeconds)
                if Task.isCancelled { return }
                await fade(to: 1.0, duration: Self.pulseHalfSeconds)
                if Task.isCancelled { return }
            }
        }
    }

    @MainActor
    private func fade(to target: Double, duration: Double) async {
        withAnimation(.easeInOut(duration: duration)) {
            brandOpacity = target
        }
        try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
    }
}

#Preview {
    FooterView()
        .frame(width: 400)

    FooterView(isLoading: true)
        .frame(width: 400)
}
