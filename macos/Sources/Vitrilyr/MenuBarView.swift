import SwiftUI
import VitrilyrCore

struct MenuBarView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                ArtworkView(image: model.artwork, size: 56, radius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.snapshot.track.title.isEmpty ? "Vitrilyr" : model.snapshot.track.title)
                        .font(.headline).lineLimit(1)
                    Text(model.snapshot.track.isEmpty ? model.message(for: model.status) : model.snapshot.track.artist)
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    if case .synced(let rows)? = model.lyrics, let index = model.activeIndex, !rows[index].text.isEmpty {
                        Text(rows[index].text)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.tint)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                            .animation(.easeInOut, value: index)
                    }
                }
                Spacer(minLength: 0)
            }
            if model.spotifyRunning && !model.snapshot.track.isEmpty {
                PlaybackBar(model: model, interactive: true).frame(height: 12)
                HStack(spacing: 18) {
                    IconButton(symbol: "backward.fill", label: model.t("Previous")) { model.send(.previous) }
                    IconButton(symbol: model.snapshot.playback == .playing ? "pause.fill" : "play.fill",
                               label: model.t("Play / pause"), prominent: true) { model.send(.playPause) }
                    IconButton(symbol: "forward.fill", label: model.t("Next")) { model.send(.next) }
                }
                if let volume = model.snapshot.volume {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").font(.caption).foregroundStyle(.secondary)
                        Slider(value: Binding(get: { volume }, set: { model.send(.volume($0)) }), in: 0...1)
                            .controlSize(.small)
                            .accessibilityLabel(model.t("Spotify volume"))
                        Image(systemName: "speaker.wave.3.fill").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    QuickToggle(symbol: model.overlayShown ? "eye" : "eye.slash", title: model.t("Overlay"),
                                on: model.overlayShown) { model.toggleOverlay() }
                    QuickToggle(symbol: "text.quote", title: model.t("Full lyrics"),
                                on: model.expanded) { model.toggleLyrics() }
                    QuickToggle(symbol: "cursorarrow.slash", title: model.t("Click through"),
                                on: model.config.clickThrough) { model.toggleGameMode() }
                    QuickToggle(symbol: "lock", title: model.t("Lock position"),
                                on: model.config.lockPosition) { model.config.lockPosition.toggle() }
                }
            }

            Picker(model.t("Layout"), selection: $model.config.layout) {
                Text(model.t("Normal")).tag("normal")
                Text(model.t("Line")).tag("line")
                Text(model.t("Square")).tag("square")
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if model.automationDenied {
                Button {
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                } label: {
                    Label(model.t("Allow Vitrilyr to control Spotify"), systemImage: "lock.shield")
                        .font(.caption)
                }
                .buttonStyle(.link)
            }

            HStack {
                Button(model.t("Settings")) { model.openSettings() }
                Spacer()
                Button(model.t("Quit Vitrilyr")) { NSApp.terminate(nil) }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 320)
        .tint(Color(nsColor: model.accentColor))
    }
}

private struct QuickToggle: View {
    let symbol: String
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 9.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(),
                     in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(title)
    }
}
