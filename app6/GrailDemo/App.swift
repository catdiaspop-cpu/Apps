import SwiftUI
import MetalKit

@main
struct GrailDemoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
    }
}

struct ContentView: View {
    @State private var movement = CGSize.zero
    @State private var lookDelta = CGSize.zero
    @State private var wireframe = false
    @State private var resetCamera = false
    @State private var stats = RenderStats(fps: 0, triangles: 0, drawCalls: 2)

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                MetalSceneView(movement: $movement,
                               lookDelta: $lookDelta,
                               wireframe: $wireframe,
                               resetCamera: $resetCamera,
                               stats: $stats)
                    .ignoresSafeArea()

                // The right half is a look pad; its transparent surface still receives touch input.
                HStack(spacing: 0) {
                    Color.clear.frame(width: proxy.size.width * 0.46)
                    LookPad { delta in
                        lookDelta.width += delta.width
                        lookDelta.height += delta.height
                    }
                }
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 12)
                    bottomControls
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, max(proxy.safeAreaInsets.bottom, 12) + 8)
                .allowsHitTesting(true)
            }
            .background(Color.black)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 0.34, green: 0.95, blue: 0.83)).frame(width: 7, height: 7)
                    Text("GRAIL / TERRAFORM")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .tracking(2.2)
                        .foregroundStyle(Color(red: 0.58, green: 0.94, blue: 0.87))
                }
                Text("PIXEL-STEP WORLD")
                    .font(.system(size: 23, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.white)
                Text("192² HEIGHTFIELD · FLAT SHADED · NO TEXTURES")
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                Text(String(format: "%02.0f", stats.fps))
                    .font(.system(size: 27, weight: .bold, design: .monospaced))
                    .foregroundStyle(stats.fps >= 50 ? Color(red: 0.38, green: 1, blue: 0.78) : .orange)
                Text("FPS · LIVE")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.12), lineWidth: 1))
        }
        .padding(14)
        .background(LinearGradient(colors: [.black.opacity(0.72), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var bottomControls: some View {
        HStack(alignment: .bottom) {
            VirtualStick(value: $movement)
            Spacer()
            VStack(alignment: .trailing, spacing: 9) {
                Text("\(stats.triangles.formatted()) TRIANGLES  ·  \(stats.drawCalls) DRAWS")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .tracking(0.7)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.48), in: Capsule())

                HStack(spacing: 8) {
                    Button {
                        wireframe.toggle()
                    } label: {
                        Label(wireframe ? "SOLID" : "WIREFRAME", systemImage: wireframe ? "square.fill" : "square.dashed")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(.black.opacity(0.62), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        resetCamera.toggle()
                        movement = .zero
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.62), in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.bottom, 8)
    }
}

private struct VirtualStick: View {
    @Binding var value: CGSize
    @State private var active = false
    private let radius: CGFloat = 46

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.38))
                .frame(width: 112, height: 112)
                .overlay(Circle().stroke(.white.opacity(0.24), lineWidth: 1))
            Circle()
                .stroke(.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                .frame(width: 74, height: 74)
            Circle()
                .fill(active ? Color(red: 0.3, green: 0.95, blue: 0.81) : .white.opacity(0.82))
                .frame(width: 40, height: 40)
                .shadow(color: .cyan.opacity(active ? 0.55 : 0.15), radius: 12)
                .offset(value)
            VStack {
                Spacer()
                Text("MOVE")
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.56))
                    .offset(y: 16)
            }
        }
        .frame(width: 112, height: 112)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                active = true
                let dx = gesture.translation.width
                let dy = gesture.translation.height
                let length = max(1, hypot(dx, dy))
                let scale = min(radius, length) / length
                value = CGSize(width: dx * scale, height: dy * scale)
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.24, dampingFraction: 0.7)) {
                    value = .zero
                    active = false
                }
            })
    }
}

private struct LookPad: View {
    var onDelta: (CGSize) -> Void
    @State private var previous = CGSize.zero

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { gesture in
                    let current = gesture.translation
                    onDelta(CGSize(width: current.width - previous.width,
                                   height: current.height - previous.height))
                    previous = current
                }
                .onEnded { _ in previous = .zero })
    }
}

struct RenderStats {
    var fps: Double
    var triangles: Int
    var drawCalls: Int
}

private struct MetalSceneView: UIViewRepresentable {
    @Binding var movement: CGSize
    @Binding var lookDelta: CGSize
    @Binding var wireframe: Bool
    @Binding var resetCamera: Bool
    @Binding var stats: RenderStats

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = 1
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.framebufferOnly = true
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0.035, green: 0.065, blue: 0.12, alpha: 1)
        guard let renderer = GrailRenderer(view: view) else { return view }
        let statsBinding = $stats
        renderer.onStats = { fps, count in
            DispatchQueue.main.async {
                statsBinding.wrappedValue = RenderStats(fps: fps, triangles: count, drawCalls: 2)
            }
        }
        context.coordinator.renderer = renderer
        view.delegate = renderer
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        guard let renderer = context.coordinator.renderer else { return }
        renderer.setMovement(SIMD2(Float(movement.width / 46), Float(movement.height / 46)))
        renderer.addLookDelta(SIMD2(Float(lookDelta.width - context.coordinator.lastLook.width),
                                    Float(lookDelta.height - context.coordinator.lastLook.height)))
        context.coordinator.lastLook = lookDelta
        renderer.wireframe = wireframe
        if resetCamera != context.coordinator.lastReset {
            renderer.resetCamera()
            context.coordinator.lastReset = resetCamera
        }
    }

    final class Coordinator {
        var renderer: GrailRenderer?
        var lastLook = CGSize.zero
        var lastReset = false
    }
}
