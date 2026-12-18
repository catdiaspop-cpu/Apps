import SwiftUI

@main struct CuOS: App {
    @StateObject private var kernel = Kernel()
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup {
            Desktop().environmentObject(kernel).preferredColorScheme(.dark)
                .task(id: kernel.os.session.note) {
                    do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                    UserDefaults.standard.set(try? JSONEncoder().encode(kernel.os), forKey: "desktop")
                }
                .onChange(of: phase) { _, state in
                    if state != .active { UserDefaults.standard.set(try? JSONEncoder().encode(kernel.os), forKey: "desktop") }
                }
        }
    }
}

extension View {
    func matte(_ r: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        return background(LinearGradient(colors: [Color(white: 0.19), Color(white: 0.095)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(shape).overlay(shape.strokeBorder(.white.opacity(0.14)))
            .shadow(color: .black.opacity(0.32), radius: 14, y: 8)
    }
}
struct Wallpaper: View {
    let hue: Double
    var body: some View {
        Canvas { ctx, s in
            for i in 0...8 {
                let t = Double(i) / 8
                let y = s.height * t
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addCurve(to: CGPoint(x: s.width, y: y * 0.65), control1: CGPoint(x: s.width * 0.48, y: y + s.height * 0.42), control2: CGPoint(x: s.width * 0.6, y: y - s.height * 0.33))
                path.addLine(to: CGPoint(x: s.width, y: s.height))
                path.addLine(to: CGPoint(x: 0, y: s.height))
                path.closeSubpath()
                let color = Color(hue: hue, saturation: 0.52, brightness: 0.92 - abs(t - 0.5))
                ctx.fill(path, with: .linearGradient(Gradient(colors: [color, .black.opacity(0.84)]), startPoint: CGPoint(x: s.width, y: y * 0.6), endPoint: CGPoint(x: 0, y: y)))
                ctx.stroke(path, with: .color(.white.opacity(0.13)), lineWidth: 0.6)
            }
        }.background(Color(white: 0.085)).ignoresSafeArea()
    }
}
struct Desktop: View {
    @Environment(\.accessibilityReduceMotion) var reduce
    @EnvironmentObject var k: Kernel
    var body: some View {
        GeometryReader { g in
            let wide = k.os.sideDock ?? (g.size.width > g.size.height)
            let layout = wide ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout())
            layout {
                VStack {
                    Island().zIndex(10)
                    GeometryReader { area in
                        if let board = k.os.design {
                            let scale = max(0.01,min(area.size.width/320,area.size.height/240))
                            LiveBoard(board: board,open:k.open).id(board.layers.map(\.id)).scaleEffect(scale).position(x: area.size.width/2,y:area.size.height/2)
                        } else {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 144))], spacing: 10) {
                                ForEach(k.os.widgets, id: \.self) { id in
                                    if let w = k.widgets.first(where: { $0.id == id }) {
                                        VStack(alignment: .leading) {
                                            Label(w.title, systemImage: w.icon).font(.caption.bold()).foregroundStyle(Color.accentColor)
                                            w.render(k).frame(maxHeight: .infinity)
                                        }.padding(13).frame(maxWidth: .infinity, alignment: .leading).frame(height: 112).matte(k.os.radius)
                                    }
                                }
                            }.padding(4)
                        }
                        }
                        ForEach(k.os.session.panels) { p in
                            if let app = k.apps.first(where: { $0.id == p.id }) {
                                FloatingPanel(p: p, app: app, space: area.size)
                                    .opacity(p.hidden ? 0 : 1)
                                    .offset(x: wide && p.hidden && !reduce ? 74 : 0, y: !wide && p.hidden && !reduce ? 74 : 0)
                                    .animation(reduce ? nil : .snappy(duration: 0.29), value: p.hidden)
                                    .transition(.opacity.combined(with: .scale(scale: reduce ? 1 : 0.9))).allowsHitTesting(!p.hidden).accessibilityHidden(p.hidden)
                            }
                        }
                    }
                }
                Dock(vertical: wide, length: wide ? g.size.height : g.size.width)
            }.padding(8)
            .animation(reduce ? nil : .spring(duration: 0.32, bounce: 0.13), value: k.os.session.panels.map(\.id))
            .animation(reduce ? nil : .smooth, value: wide)
            .id(k.generation)
        }.background { CuBackdrop() }
            .accentColor(Color(hue: k.os.hue, saturation: 0.32, brightness: 1))
            .font(.system(size: 14, design: .rounded)).buttonStyle(SoftPress())
            .statusBarHidden(true)
            .fullScreenCover(isPresented: $k.studio) { Studio().environmentObject(k).buttonStyle(.automatic) }
    }
}
