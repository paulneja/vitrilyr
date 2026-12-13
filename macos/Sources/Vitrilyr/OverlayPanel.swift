import AppKit
import SwiftUI
import VitrilyrCore

final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 580, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        title = "Vitrilyr"
        setAccessibilityLabel("Vitrilyr")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var onHover: (Bool) -> Void = { _ in }
    private var area: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways,
                                                         .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        self.area = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHover(true)
        PointerTracker.shared.update(location: pointer(event), inside: true)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        PointerTracker.shared.update(location: pointer(event))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover(false)
        PointerTracker.shared.update(inside: false)
    }

    private func pointer(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y)
    }
}

@MainActor
final class OverlayController: NSObject, NSWindowDelegate {
    let panel = OverlayPanel()
    private let model: AppModel
    private var hosting: FirstMouseHostingView<OverlayView>!
    private var glass: NSGlassEffectView?
    private var currentBackdrop: OverlayStyle.Backdrop?
    private var positioning = false
    private var shown = false

    init(model: AppModel) {
        self.model = model
        super.init()
        hosting = FirstMouseHostingView(rootView: OverlayView(model: model))
        hosting.sizingOptions = []
        hosting.onHover = { [weak model] hovering in
            guard let model, !model.config.clickThrough else { return }
            withAnimation(.easeOut(duration: 0.18)) { model.hovering = hovering }
        }
        panel.delegate = self
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(animated: false) }
        }
        apply(animated: false)
        observe()
    }

    private func observe() {
        withObservationTracking {
            _ = model.config
            _ = model.overlayVisible
            _ = model.expanded
            _ = model.palette
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.apply(animated: true)
                self?.observe()
            }
        }
    }

    private func installBackdrop(_ style: OverlayStyle) {
        switch style.backdrop {
        case .glass(let kind, let tint):
            let view = glass ?? NSGlassEffectView()
            view.style = kind
            view.tintColor = tint
            view.cornerRadius = style.cornerRadius
            if view.contentView !== hosting { view.contentView = hosting }
            if panel.contentView !== view { panel.contentView = view }
            glass = view
        case .solid, .none:
            if glass != nil {
                glass?.contentView = nil
                glass = nil
            }
            if panel.contentView !== hosting { panel.contentView = hosting }
        }
        currentBackdrop = style.backdrop
    }

    func apply(animated: Bool) {
        let config = model.config
        let style = OverlayStyle(config, palette: model.palette)
        if style.backdrop != currentBackdrop || glass?.cornerRadius != style.cornerRadius {
            installBackdrop(style)
        }
        panel.appearance = style.appearance.map { NSAppearance(named: $0) } ?? nil
        panel.hasShadow = style.windowShadow
        panel.level = .statusBar
        panel.ignoresMouseEvents = config.clickThrough
        panel.sharingType = config.hideFromCapture ? .none : .readOnly
        panel.collectionBehavior = config.allSpaces
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            : [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        if config.clickThrough { model.hovering = false }

        let size = OverlayMetrics.size(config, expanded: model.expanded)
        let frame = targetFrame(size: size)
        if frame != panel.frame {
            positioning = true
            let animate = animated && shown && config.animations
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if animate {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.32
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                    panel.animator().setFrame(frame, display: true)
                } completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        self?.positioning = false
                        self?.panel.invalidateShadow()
                    }
                }
            } else {
                panel.setFrame(frame, display: true)
                positioning = false
                panel.invalidateShadow()
            }
        }
        setVisible(model.overlayVisible, animated: animated)
    }

    private func setVisible(_ visible: Bool, animated: Bool) {
        guard visible != shown else { return }
        shown = visible
        let duration = animated && model.config.animations ? 0.25 : 0
        if visible {
            panel.alphaValue = duration > 0 ? 0 : 1
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = duration; panel.animator().alphaValue = 1 }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.shown else { return }
                    self.panel.orderOut(nil)
                }
            }
        }
    }

    var screen: NSScreen {
        let screens = NSScreen.screens
        let wanted = model.config.monitor
        return screens.first { !wanted.isEmpty && $0.localizedName == wanted } ?? screens.first ?? NSScreen.main!
    }

    private func targetFrame(size: CGSize) -> NSRect {
        let config = model.config
        let area = screen.visibleFrame
        var origin: CGPoint
        if config.freePosition {
            origin = CGPoint(x: area.minX + CGFloat(config.x), y: area.maxY - CGFloat(config.y) - size.height)
        } else if config.bottom {
            origin = CGPoint(x: area.midX - size.width / 2, y: area.minY + CGFloat(config.margin))
        } else {
            origin = CGPoint(x: area.midX - size.width / 2, y: area.maxY - CGFloat(config.margin) - size.height)
        }
        origin.x = min(max(origin.x, area.minX), max(area.maxX - size.width, area.minX))
        origin.y = min(max(origin.y, area.minY), max(area.maxY - size.height, area.minY))
        return NSRect(origin: origin, size: size).integral
    }

    func windowDidMove(_ notification: Notification) {
        guard !positioning, shown else { return }
        let frame = panel.frame
        let target = NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } ?? screen
        let area = target.visibleFrame
        var config = model.config
        config.freePosition = true
        config.x = Int(max(frame.minX - area.minX, 0).rounded())
        config.y = Int(max(area.maxY - frame.maxY, 0).rounded())
        if target != screen { config.monitor = target.localizedName }
        positioning = true
        model.config = config
        positioning = false
    }
}
