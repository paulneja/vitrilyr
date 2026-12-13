import MetalKit
import SwiftUI

@MainActor
final class PointerTracker {
    static let shared = PointerTracker()
    private(set) var location = CGPoint(x: -1000, y: -1000)
    private(set) var inside = false
    private var listeners: [UUID: () -> Void] = [:]

    func update(location: CGPoint? = nil, inside: Bool? = nil) {
        if let location { self.location = location }
        if let inside { self.inside = inside }
        listeners.values.forEach { $0() }
    }

    func listen(_ id: UUID, _ action: @escaping () -> Void) { listeners[id] = action }
    func stop(_ id: UUID) { listeners[id] = nil }
}

struct AmbientView: NSViewRepresentable {
    var colors: [SIMD3<Float>]
    var glow: Float
    var reflections: Float
    var cornerRadius: CGFloat
    var animating: Bool

    func makeNSView(context: Context) -> AmbientMTKView { AmbientMTKView() }

    func updateNSView(_ view: AmbientMTKView, context: Context) {
        view.renderer?.target(colors: colors, glow: glow)
        view.renderer?.reflections = reflections
        view.renderer?.cornerRadius = Float(cornerRadius)
        view.wantsAnimation = animating
        view.needsDisplay = true
    }
}

final class AmbientMTKView: MTKView {
    var renderer: AmbientRenderer?
    var wantsAnimation = false { didSet { if wantsAnimation != oldValue { updatePaused() } } }
    private var observers: [NSObjectProtocol] = []
    private let id = UUID()

    init() {
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        guard let device else { return }
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        preferredFramesPerSecond = 30
        wantsLayer = true
        layer?.isOpaque = false
        renderer = AmbientRenderer(device: device, format: colorPixelFormat)
        delegate = renderer
        renderer?.onSettled = { [weak self] in self?.updatePaused() }
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePaused() }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: refresh))
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main,
            using: refresh))
        PointerTracker.shared.listen(id) { [weak self] in self?.pointerMoved() }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        let id = self.id
        MainActor.assumeIsolated { PointerTracker.shared.stop(id) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            observers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updatePaused() }
            })
        }
        updatePaused()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func pointerMoved() {
        let tracker = PointerTracker.shared
        renderer?.pointer = SIMD2(Float(tracker.location.x), Float(tracker.location.y))
        renderer?.pointerInside = tracker.inside
        updatePaused()
        if isPaused { needsDisplay = true }
    }

    func updatePaused() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
        let busy = renderer?.busy ?? false
        let run = visible && ((wantsAnimation && motion) || busy)
        renderer?.flowing = wantsAnimation && motion
        if isPaused == run {
            isPaused = !run
            enableSetNeedsDisplay = !run
        }
        if !run { needsDisplay = true }
    }
}

final class AmbientRenderer: NSObject, MTKViewDelegate {
    struct Uniforms {
        var colors: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        var resolution: SIMD2<Float>
        var pointer: SIMD2<Float>
        var time: Float
        var glow: Float
        var reflections: Float
        var radius: Float
        var scale: Float
        var hover: Float
    }

    private let queue: MTLCommandQueue
    private var pipeline: MTLRenderPipelineState?
    private var current = Palette.fallback.colors
    private var from = Palette.fallback.colors
    private var to = Palette.fallback.colors
    private var glow: Float = 0
    private var targetGlow: Float = 0
    private var blendStart: TimeInterval = 0
    private var time: Float = 0
    private var hover: Float = 0
    private var lastFrame: TimeInterval = 0
    var flowing = false
    var reflections: Float = 0.65
    var cornerRadius: Float = 30
    var pointer = SIMD2<Float>(-1000, -1000)
    var pointerInside = false
    var onSettled: () -> Void = {}
    private var transitioning = false

    var busy: Bool { transitioning || pointerInside || hover > 0.001 }

    init?(device: MTLDevice, format: MTLPixelFormat) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.queue = queue
        super.init()
        do {
            // Runtime compile: no Metal toolchain needed.
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "ambient_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "ambient_fragment")
            descriptor.colorAttachments[0].pixelFormat = format
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Vitrilyr: glass shader unavailable: \(error)")
        }
    }

    func target(colors: [SIMD3<Float>], glow: Float) {
        guard colors.count == 4, colors != to || glow != targetGlow else { return }
        from = current
        to = colors
        targetGlow = glow
        blendStart = ProcessInfo.processInfo.systemUptime
        transitioning = true
        onSettled()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastFrame == 0 ? 0 : min(Float(now - lastFrame), 0.1)
        lastFrame = now
        if flowing { time += dt }

        let t = Float(min(max((now - blendStart) / 1.2, 0), 1))
        let eased = t * t * (3 - 2 * t)
        current = zip(from, to).map { simd_mix($0, $1, SIMD3(repeating: eased)) }
        glow += (targetGlow - glow) * (t >= 1 ? 1 : min(1, dt * 4 + 0.02))
        let wasBusy = busy
        hover += ((pointerInside ? 1 : 0) - hover) * min(1, dt * 7 + 0.01)
        if abs(hover - (pointerInside ? 1 : 0)) < 0.002 { hover = pointerInside ? 1 : 0 }
        if t >= 1 { transitioning = false }
        if wasBusy && !busy { DispatchQueue.main.async { [weak self] in self?.onSettled() } }

        guard let pipeline, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let scale = Float(view.window?.backingScaleFactor ?? 2)
        let c = current.map { SIMD4($0, 1) }
        var uniforms = Uniforms(colors: (c[0], c[1], c[2], c[3]),
                                resolution: SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
                                pointer: pointer * scale, time: time, glow: glow, reflections: reflections,
                                radius: cornerRadius * scale, scale: scale, hover: hover)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 colors[4];
        float2 resolution;
        float2 pointer;
        float time;
        float glow;
        float reflections;
        float radius;
        float scale;
        float hover;
    };

    struct VOut { float4 position [[position]]; float2 uv; };

    vertex VOut ambient_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        VOut out;
        out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(p.x, 1.0 - p.y);
        return out;
    }

    float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }

    float rounded_box(float2 p, float2 half_size, float r) {
        float2 q = abs(p) - half_size + r;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    }

    fragment float4 ambient_fragment(VOut in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        float2 px = in.position.xy;
        float2 size = u.resolution;
        float s = u.scale;
        float2 centre = size * 0.5;
        float r = min(u.radius, min(size.x, size.y) * 0.5);
        float sd = rounded_box(px - centre, centre, r);
        if (sd > 0.5) { return float4(0.0); }
        float inside = clamp(0.5 - sd, 0.0, 1.0);
        float d = -sd;

        float aspect = size.x / max(size.y, 1.0);
        float2 uv = in.uv;
        float2 p = float2(uv.x * aspect, uv.y);
        float t = u.time * 0.11;
        float2 w = p + 0.18 * float2(sin(p.y * 2.3 + t * 1.7), cos(p.x * 1.9 - t * 1.3));
        float2 centers[4] = {
            float2(aspect * (0.18 + 0.12 * sin(t * 0.9)), 0.30 + 0.20 * cos(t * 0.7)),
            float2(aspect * (0.82 + 0.10 * cos(t * 0.8)), 0.25 + 0.18 * sin(t * 1.1)),
            float2(aspect * (0.35 + 0.15 * cos(t * 0.6)), 0.85 + 0.12 * sin(t * 0.9)),
            float2(aspect * (0.70 + 0.14 * sin(t * 0.5)), 0.75 + 0.15 * cos(t * 1.2)) };
        float blob = 0.55 * max(aspect, 1.0) * 0.6 + 0.25;
        float4 acc = float4(0.0);
        for (int i = 0; i < 4; i++) {
            float k = exp(-pow(length(w - centers[i]) / blob, 2.0) * 1.6);
            acc += float4(u.colors[i].rgb * k, k);
        }
        float3 glow_rgb = acc.rgb / max(acc.a, 1e-3);
        float edge_fade = smoothstep(0.0, 26.0 * s, d);
        float glow_a = u.glow * clamp(acc.a, 0.0, 1.0) * mix(0.4, 1.0, edge_fade) * 0.62;

        float2 q = abs(px - centre) - (centre - r);
        float2 n = (q.x > 0.0 && q.y > 0.0) ? normalize(q) : (q.x > q.y ? float2(1.0, 0.0) : float2(0.0, 1.0));
        n *= sign(px - centre + 1e-4);
        float bevel_w = 16.0 * s;
        float b = clamp(1.0 - d / bevel_w, 0.0, 1.0);
        float bevel = b * b * b;

        float2 to_pointer = px - u.pointer;
        float pointer_r = 140.0 * s;
        float near = exp(-dot(to_pointer, to_pointer) / (2.0 * pointer_r * pointer_r)) * u.hover;

        float2 key_dir = normalize(float2(-0.45, -1.0));
        float2 back_dir = normalize(float2(0.55, 1.0));
        float key = pow(max(dot(n, key_dir), 0.0), 1.4) * bevel * 0.85;
        float back = pow(max(dot(n, back_dir), 0.0), 2.0) * bevel * 0.4;
        float rim_light = (key + back) * (1.0 + near * 1.8);

        float line1 = exp(-pow((d - 1.2 * s) / (0.75 * s), 2.0)) * 0.42;
        float line2 = exp(-pow((d - 4.5 * s) / (0.9 * s), 2.0)) * 0.12;
        float lines = (line1 * (0.55 + 0.45 * max(dot(n, key_dir), 0.0)) + line2) * (1.0 + near);

        float sheen = (1.0 - smoothstep(0.0, size.y * 0.42, px.y)) * 0.075 * smoothstep(0.0, 10.0 * s, d);
        float fresnel = b * b * 0.05;
        float caustic = near * 0.11 * (0.6 + 0.4 * smoothstep(0.0, 40.0 * s, d));

        float light = (rim_light + lines + sheen + fresnel + caustic) * u.reflections;

        float3 white = float3(1.0);
        float3 tint = mix(float3(1.0, 0.97, 0.92), float3(0.9, 0.95, 1.0), clamp(back * 2.0, 0.0, 1.0));

        float3 rgb = glow_rgb * glow_a + tint * white * light;
        float a = clamp(glow_a + light, 0.0, 1.0);
        a += (hash(px + fract(u.time)) - 0.5) / 255.0;
        a = clamp(a, 0.0, 1.0) * inside;
        return float4(min(rgb, float3(a)) * inside, a);
    }
    """
}
