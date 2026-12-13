import SwiftUI
import VitrilyrCore

struct OverlayView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var config: Config { model.config }
    private var style: OverlayStyle { OverlayStyle(config, palette: model.palette) }
    private var size: CGSize { OverlayMetrics.size(config, expanded: model.expanded) }
    private var showControls: Bool {
        config.showControls && !config.clickThrough && (!config.hoverControls || model.hovering)
    }

    var body: some View {
        ZStack {
            if case .solid(let color) = style.backdrop {
                Color(nsColor: color)
            }
            if style.isGlass {
                let glow = style.ambient && model.artwork != nil
                AmbientView(colors: model.palette.colors,
                            glow: glow ? Float(config.ambientIntensity) : 0,
                            reflections: Float(config.reflections) * (config.theme == "light" ? 0.7 : 1),
                            cornerRadius: style.cornerRadius,
                            animating: glow && config.ambientMotion && config.animations
                                && model.snapshot.playback == .playing
                                && !PowerMonitor.shared.saving)
            }
            content
                .environment(\.lyricShadow, style.textShadow)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: style.cornerRadius, style: .continuous))
        .contentShape(.rect(cornerRadius: style.cornerRadius, style: .continuous))
        .gesture(WindowDragGesture(), including: config.lockPosition ? .subviews : .all)
        .tint(Color(nsColor: model.accentColor))
        .animation(reduceMotion || !config.animations ? nil : .spring(response: 0.45, dampingFraction: 0.86),
                   value: model.expanded)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Vitrilyr")
    }

    @ViewBuilder private var content: some View {
        if model.expanded && !config.clickThrough {
            ExpandedLayout(model: model, showControls: config.showControls)
        } else {
            switch config.layout {
            case "square": SquareLayout(model: model, showControls: showControls)
            case "line": LineLayout(model: model, showControls: showControls)
            default: NormalLayout(model: model, showControls: showControls)
            }
        }
    }
}

struct NormalLayout: View {
    let model: AppModel
    let showControls: Bool

    var body: some View {
        let config = model.config
        VStack(spacing: 10) {
            if !config.lyricsOnly {
                TrackHeader(model: model, showControls: showControls)
                    .frame(height: OverlayMetrics.header)
            }
            LyricsArea(model: model, scrollable: false)
                .frame(maxHeight: .infinity)
            if config.showProgress && !config.lyricsOnly {
                PlaybackBar(model: model, interactive: showControls)
            }
        }
        .padding(OverlayMetrics.padding)
    }
}

struct LineLayout: View {
    let model: AppModel
    let showControls: Bool

    var body: some View {
        let config = model.config
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if config.showArtwork && !config.lyricsOnly {
                    ArtworkView(image: model.artwork, size: 30, radius: 7)
                }
                SingleLine(model: model)
                    .frame(maxWidth: .infinity)
                if showControls {
                    TransportControls(model: model, compact: true)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
            if config.showProgress && !config.lyricsOnly {
                PlaybackBar(model: model, interactive: false, thin: true)
                    .frame(height: 4)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
            }
        }
    }
}

struct SquareLayout: View {
    let model: AppModel
    let showControls: Bool

    var body: some View {
        let config = model.config
        let side = CGFloat(config.squareSize)
        VStack(spacing: 8) {
            if !config.lyricsOnly {
                ZStack {
                    if config.showArtwork {
                        ArtworkView(image: model.artwork, size: side * 0.34, radius: 14)
                    }
                    if showControls {
                        TransportControls(model: model, compact: false)
                            .padding(6)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }
                .frame(height: side * 0.34)
                TrackTitle(model: model, alignment: .center)
            }
            LyricsArea(model: model, scrollable: false, fontScale: 0.88, fade: 0.2)
                .frame(maxHeight: .infinity)
            if config.showProgress && !config.lyricsOnly {
                PlaybackBar(model: model, interactive: showControls, thin: true)
            }
        }
        .padding(14)
    }
}

struct ExpandedLayout: View {
    let model: AppModel
    let showControls: Bool

    var body: some View {
        VStack(spacing: 12) {
            TrackHeader(model: model, showControls: showControls, forceControls: true)
                .frame(height: OverlayMetrics.header)
            LyricsArea(model: model, scrollable: true)
                .frame(maxHeight: .infinity)
            HStack {
                if !model.lyricSource.isEmpty {
                    Label(model.lyricSource, systemImage: "quote.bubble")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .help(model.t("Lyrics"))
                }
                Spacer()
            }
            PlaybackBar(model: model, interactive: true)
        }
        .padding(OverlayMetrics.padding)
    }
}

struct TrackHeader: View {
    let model: AppModel
    let showControls: Bool
    var forceControls = false

    var body: some View {
        HStack(spacing: 12) {
            if model.config.showArtwork {
                ArtworkView(image: model.artwork, size: 46, radius: 10)
            }
            TrackTitle(model: model, alignment: .leading)
            Spacer(minLength: 8)
            if showControls || forceControls {
                TransportControls(model: model, compact: false, extras: true)
                    .transition(.asymmetric(insertion: .push(from: .trailing), removal: .opacity))
            } else if model.lastError != nil || model.automationDenied {
                StatusBadge(model: model)
            }
        }
    }
}

struct TrackTitle: View {
    let model: AppModel
    let alignment: HorizontalAlignment
    @Environment(\.lyricShadow) private var shadow

    var body: some View {
        let track = model.snapshot.track
        VStack(alignment: alignment, spacing: 2) {
            Text(track.title.isEmpty ? "Vitrilyr" : track.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .shadow(color: .black.opacity(shadow * 0.6), radius: 4, y: 1)
        .contentTransition(.opacity)
        .animation(.easeInOut(duration: 0.3), value: track.id)
        .help(track.title.isEmpty ? "" : "\(track.title) — \(track.artist)")
    }

    private var subtitle: String {
        let track = model.snapshot.track
        if track.isEmpty { return model.message(for: model.status) }
        var parts = [track.artist]
        if !track.album.isEmpty { parts.append(track.album) }
        var text = parts.joined(separator: " · ")
        if model.snapshot.playback == .paused { text += model.t("  ·  Paused") }
        return text
    }
}

struct StatusBadge: View {
    let model: AppModel

    var body: some View {
        Image(systemName: model.automationDenied ? "lock.shield" : "exclamationmark.triangle")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .help(model.automationDenied ? model.t("Allow Vitrilyr to control Spotify") : (model.lastError ?? ""))
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.white.opacity(0.1))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        .animation(.easeInOut(duration: 0.4), value: image)
        .accessibilityHidden(true)
    }
}

struct TransportControls: View {
    let model: AppModel
    let compact: Bool
    var extras = false

    var body: some View {
        let playing = model.snapshot.playback == .playing
        HStack(spacing: compact ? 2 : 4) {
            IconButton(symbol: "backward.fill", label: model.t("Previous")) { model.send(.previous) }
            IconButton(symbol: playing ? "pause.fill" : "play.fill", label: model.t(playing ? "Pause" : "Play"),
                       prominent: true) { model.send(.playPause) }
                .contentTransition(.symbolEffect(.replace))
            IconButton(symbol: "forward.fill", label: model.t("Next")) { model.send(.next) }
            if extras {
                Divider().frame(height: 16).padding(.horizontal, 2).opacity(0.5)
                IconButton(symbol: model.expanded ? "rectangle.compress.vertical" : "text.quote",
                           label: model.t("Full lyrics")) { model.toggleLyrics() }
                IconButton(symbol: "gearshape", label: model.t("Settings")) { model.openSettings() }
            }
        }
        .disabled(!model.spotifyRunning)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var prominent = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 15 : 12.5, weight: .semibold))
                .frame(width: prominent ? 30 : 26, height: prominent ? 30 : 26)
                .background(Circle().fill(.white.opacity(hovering ? 0.16 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct PlaybackBar: View {
    let model: AppModel
    var interactive: Bool
    var thin = false
    @State private var hovering = false
    @State private var scrub: Double?

    var body: some View {
        let duration = max(model.snapshot.track.durationSeconds, 0.001)
        let playing = model.snapshot.playback == .playing
        // No animation: it would redraw the glass every frame.
        TimelineView(.periodic(from: .now, by: !playing && scrub == nil ? 3600 : interactive && hovering ? 0.25 : 1)) { context in
            let position = scrub ?? model.position()
            let fraction = min(max(position / duration, 0), 1)
            let active = interactive && (hovering || scrub != nil)
            HStack(spacing: 8) {
                if active { time(position) }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.tint)
                            .frame(width: max(geometry.size.width * fraction, active ? 6 : 3))
                    }
                    .frame(height: active ? 6 : (thin ? 2.5 : 3))
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(interactive ? DragGesture(minimumDistance: 0)
                        .onChanged { scrub = duration * min(max($0.location.x / geometry.size.width, 0), 1) }
                        .onEnded { _ in
                            if let scrub { model.send(.seek(to: scrub)) }
                            scrub = nil
                        } : nil)
                }
                if active { time(duration) }
            }
            .animation(.easeOut(duration: 0.15), value: active)
        }
        .frame(height: thin && !interactive ? 4 : 12)
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel(model.t("Playback position"))
        .accessibilityValue(Text("\(format(model.position())) / \(format(duration))"))
        .accessibilityAdjustableAction { direction in
            model.send(.skip(by: direction == .increment ? 10 : -10))
        }
    }

    private func time(_ seconds: Double) -> some View {
        Text(format(seconds))
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .transition(.opacity)
    }

    private func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct LyricShadowKey: EnvironmentKey {
    static let defaultValue: Double = 0
}

extension EnvironmentValues {
    var lyricShadow: Double {
        get { self[LyricShadowKey.self] }
        set { self[LyricShadowKey.self] = newValue }
    }
}
