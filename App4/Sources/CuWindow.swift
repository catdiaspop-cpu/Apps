import SwiftUI

struct FloatingPanel: View {
    @EnvironmentObject var k: Kernel
    let p: Panel, app: Module, space: CGSize
    @GestureState private var drag = CGSize.zero
    @GestureState private var resize = CGSize.zero
    func snap(_ t: CGFloat, _ span: CGFloat) -> Double {
        if t < 14 { return 0 }
        if t > span - 14 { return 1 }
        return t / span
    }
    var body: some View {
        let baseW: CGFloat = min(space.width, max(232, CGFloat(p.width ?? 308)))
        let baseH: CGFloat = min(space.height, max(148, CGFloat(p.height ?? (app.id == "settings" ? 440 : 236))))
        let left = CGFloat(p.x) * (space.width - baseW)
        let top = CGFloat(p.y) * (space.height - baseH)
        let w = p.full ? space.width : min(space.width - left, max(232, baseW + resize.width))
        let h = p.full ? space.height : min(space.height - top, max(148, baseH + resize.height))
        let dx = space.width - w, dy = space.height - h
        let x = min(dx, max(0, left + drag.width))
        let y = min(dy, max(0, top + drag.height))
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Label(app.title, systemImage: app.icon).bold().lineLimit(1).padding(.leading, 12)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: k.os.compact == true ? 32 : 40).contentShape(Rectangle())
                    .onTapGesture { k.open(p.id) }
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .updating($drag) { v, d, _ in d = v.translation }
                        .onEnded { v in
                            k.open(p.id)
                            k.edit(p.id) { panel in
                                if dx > 0 { panel.x = snap(left + v.translation.width, dx) }
                                if dy > 0 { panel.y = snap(top + v.translation.height, dy) }
                            }
                        })
                Button { k.edit(p.id) { $0.hidden = true } } label: { Image(systemName: "minus").frame(width: 40, height: k.os.compact == true ? 32 : 40) }
                Button { k.edit(p.id) { $0.full.toggle() } } label: { Image(systemName: "diamond").frame(width: 40, height: k.os.compact == true ? 32 : 40) }
                Button { k.os.session.panels.removeAll { $0.id == p.id } } label: { Image(systemName: "xmark").frame(width: 40, height: k.os.compact == true ? 32 : 40) }
            }.background(.white.opacity(0.055))
            app.render(k).padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }.frame(width: w, height: h).matte(k.os.radius)
            .overlay(alignment: .bottomTrailing) {
                if !p.full {
                    Image(systemName: "arrow.down.right").font(.caption).frame(width: 32, height: 32)
                        .contentShape(Rectangle()).gesture(DragGesture(coordinateSpace: .global)
                            .updating($resize) { v, d, _ in d = v.translation }
                            .onEnded { v in
                                k.edit(p.id) { panel in
                                    let width = min(space.width - left, max(232, baseW + v.translation.width))
                                    let height = min(space.height - top, max(148, baseH + v.translation.height))
                                    panel.width = Double(width)
                                    panel.height = Double(height)
                                    panel.x = min(1, Double(left / max(1, space.width - width)))
                                    panel.y = min(1, Double(top / max(1, space.height - height)))
                                }
                            })
                }
            }
            .scaleEffect(p.hidden ? 0.82 : 1)
            .position(x: x + w/2, y: y + h/2)
            .animation(.easeOut(duration: 0.18), value: p.full)
            .animation(.easeOut(duration: 0.18), value: p.hidden)
            .animation(.easeOut(duration: 0.15), value: p.x)
            .animation(.easeOut(duration: 0.15), value: p.y)
    }
}
