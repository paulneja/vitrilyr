import SwiftUI
import VitrilyrCore

struct LyricsArea: View {
    let model: AppModel
    let scrollable: Bool
    var fontScale: CGFloat = 1
    var fade: CGFloat = 0.3

    var body: some View {
        switch model.lyrics {
        case .synced(let rows)?:
            SyncedLyrics(model: model, rows: rows, scrollable: scrollable, fontScale: fontScale, fade: fade)
        case .plain(let text)? where scrollable:
            ScrollView {
                Text(text)
                    .font(model.config.font(CGFloat(model.config.fontSize) * 0.8, weight: .medium))
                    .lineSpacing(CGFloat(model.config.lineSpacing))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .textSelection(.enabled)
                    .padding(.vertical, 12)
            }
            .scrollIndicators(.automatic)
            .mask(EdgeFade())
        default:
            StatusMessage(model: model)
        }
    }
}

private struct SyncedLyrics: View {
    let model: AppModel
    let rows: [LyricLine]
    let scrollable: Bool
    let fontScale: CGFloat
    let fade: CGFloat
    @State private var position: Int?
    @State private var userScrolledAt: Date = .distantPast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lyricShadow) private var shadow

    private static let intro = -1

    private var config: Config { model.config }
    private var active: Int { model.activeIndex ?? Self.intro }
    private var showIntro: Bool { (rows.first?.timestamp ?? 0) > 2500 }

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                LazyVStack(spacing: CGFloat(config.lineSpacing)) {
                    Color.clear.frame(height: geometry.size.height / 2)
                    if showIntro {
                        row(index: Self.intro, text: "")
                    }
                    ForEach(rows.indices, id: \.self) { index in
                        row(index: index, text: rows[index].text)
                    }
                    Color.clear.frame(height: geometry.size.height / 2)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 6)
            }
            .scrollPosition(id: $position, anchor: .center)
            .scrollDisabled(!scrollable)
            .scrollIndicators(scrollable ? .automatic : .hidden)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating { userScrolledAt = .now }
            }
            .mask(EdgeFade(strength: scrollable ? 0.12 : fade))
            .onAppear { position = active }
            .onChange(of: active) { _, new in follow(new) }
            .onChange(of: scrollable) { _, _ in follow(active, force: true) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.t("Lyrics"))
        .accessibilityValue(model.activeIndex.map { rows[$0].text } ?? "")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func follow(_ index: Int, force: Bool = false) {
        if scrollable && !force && Date.now.timeIntervalSince(userScrolledAt) < 4 { return }
        let target = index == Self.intro && !showIntro ? 0 : index
        if reduceMotion || !config.animations {
            position = target
        } else {
            withAnimation(.spring(response: Double(config.transitionMs) / 1000 + 0.2, dampingFraction: 0.88)) {
                position = target
            }
        }
    }

    @ViewBuilder private func row(index: Int, text: String) -> some View {
        let distance = abs(index - active)
        let isActive = index == active
        let hidden = !scrollable && !config.showContext && !isActive
        let size = CGFloat(config.fontSize) * fontScale
        Group {
            if text.isEmpty {
                InterludeDots(active: isActive && model.snapshot.playback == .playing, size: size * 0.42)
                    .frame(height: size * 0.9)
            } else {
                Text(text)
                    .font(config.font(size, weight: isActive ? .bold : .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(scrollable ? nil : 2)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(.primary)
        .opacity(hidden ? 0 : isActive ? 1 : max(config.secondaryOpacity - Double(max(distance - 1, 0)) * 0.08, 0.12))
        .scaleEffect(isActive ? 1 : 0.94)
        .blur(radius: blur(distance))
        .shadow(color: .black.opacity(shadow * (isActive ? 0.55 : 0.3)), radius: 6, y: 1)
        .contentShape(Rectangle())
        .onTapGesture {
            if scrollable && index >= 0 { model.seek(toLine: index) }
        }
        .animation(reduceMotion || !config.animations ? nil
                   : .easeOut(duration: Double(config.transitionMs) / 1000), value: active)
        .id(index)
    }

    private func blur(_ distance: Int) -> CGFloat {
        guard config.animations, !reduceMotion, distance > 0 else { return 0 }
        return scrollable ? min(CGFloat(distance) * 0.35, 1.5) : min(CGFloat(distance) * 0.9, 2.4)
    }
}

struct SingleLine: View {
    let model: AppModel
    @Environment(\.lyricShadow) private var shadow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let config = model.config
        let text: String? = switch model.lyrics {
        case .synced(let rows)?: model.activeIndex.map { rows[$0].text }
        default: nil
        }
        ZStack {
            if let text, !text.isEmpty {
                Text(text)
                    .font(config.font(CGFloat(config.fontSize), weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .id(model.activeIndex)
                    .transition(reduceMotion || !config.animations ? .opacity : .asymmetric(
                        insertion: .push(from: .bottom).combined(with: .opacity),
                        removal: .push(from: .bottom).combined(with: .opacity)))
            } else if model.lyrics?.isSynced == true {
                InterludeDots(active: model.snapshot.playback == .playing, size: CGFloat(config.fontSize) * 0.4)
            } else {
                StatusMessage(model: model, compact: true)
            }
        }
        .shadow(color: .black.opacity(shadow * 0.55), radius: 6, y: 1)
        .animation(.spring(response: Double(config.transitionMs) / 1000 + 0.15, dampingFraction: 0.9),
                   value: model.activeIndex)
        .accessibilityElement(children: .combine)
    }
}

struct InterludeDots: View {
    let active: Bool
    let size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.7) {
            ForEach(0..<3) { index in
                Circle()
                    .frame(width: size, height: size)
                    .phaseAnimator([0.35, 1.0], trigger: active) { dot, phase in
                        dot.opacity(active ? phase : 0.4).scaleEffect(active ? 0.8 + phase * 0.25 : 0.85)
                    } animation: { _ in
                        .easeInOut(duration: 0.9).delay(Double(index) * 0.18)
                    }
            }
        }
        .accessibilityLabel("Instrumental")
    }
}

struct StatusMessage: View {
    let model: AppModel
    var compact = false
    @Environment(\.lyricShadow) private var shadow

    var body: some View {
        let status = model.status
        HStack(spacing: 10) {
            if status == .searching {
                ProgressView().controlSize(.small)
            }
            Text(model.message(for: status))
                .font(model.config.font(compact ? CGFloat(model.config.fontSize) * 0.8 : 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if status == .plain && !compact {
                Button(model.t("Full lyrics")) { model.toggleLyrics() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            } else if (status == .missing || status.isFailure) && model.hovering && !compact {
                Button(model.t("Search again")) { model.loadLyrics(force: true) }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .shadow(color: .black.opacity(shadow * 0.5), radius: 5, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.25), value: status)
    }
}

extension LyricStatus {
    var isFailure: Bool { if case .failed = self { true } else { false } }
}

struct EdgeFade: View {
    var strength: CGFloat = 0.25

    var body: some View {
        LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: strength),
            .init(color: .black, location: 1 - strength),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}
