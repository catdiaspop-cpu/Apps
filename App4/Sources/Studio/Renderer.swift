import SwiftUI

struct LayerFace: View {
    let l: LayerSpec
    var shape: RoundedRectangle { RoundedRectangle(cornerRadius: l.kind == .circle ? 500 : l.radius, style: .continuous) }
    @ViewBuilder var fill: some View {
        switch l.surface {
        case "Стекло": shape.fill(.ultraThinMaterial).overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.25),l.color.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        case "Матовый": shape.fill(.thickMaterial).overlay(shape.fill(l.color.opacity(0.18)))
        case "Градиент": shape.fill(LinearGradient(colors: [l.color,l.color.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing))
        default: shape.fill(l.color)
        }
    }
    @ViewBuilder var face: some View {
        switch l.kind {
        case .ink, .line:
            Path { path in
                let pts = l.kind == .line ? [CGPoint(x: 0,y: 0.5),CGPoint(x: 1,y: 0.5)] : l.points
                path.addLines(pts.map { CGPoint(x: $0.x * l.width, y: $0.y * l.height) })
            }.stroke(l.color, style: StrokeStyle(lineWidth: l.thickness, lineCap: .round, lineJoin: .round))
        case .text: Text(l.title).foregroundStyle(l.color)
        case .clock: TimelineView(.everyMinute) { t in Text(t.date, style: .time).monospacedDigit().foregroundStyle(l.color) }
        default:
            fill.overlay(shape.strokeBorder(.white.opacity(0.48), lineWidth: l.border))
                .overlay { if l.kind == .button { Text(l.title).foregroundStyle(l.surface == "Цвет" && l.brightness > 0.7 ? Color.black : .white).padding(3) } }
        }
    }
    var body: some View {
        face.font(.system(size: l.font, weight: .semibold, design: .rounded)).minimumScaleFactor(0.4)
            .frame(width: l.width, height: l.height).blur(radius: l.blur)
            .shadow(color: l.color.opacity(l.glow > 0 ? 0.7 : 0), radius: l.glow).opacity(l.opacity)
    }
}

struct LiveBoard: View {
    let board: Artboard
    let open: (String) -> Void
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var groups = Set<String>()
    var body: some View {
        ZStack {
            ForEach(board.layers) { l in
                let shown = !l.hidden && (l.group.isEmpty || groups.contains(l.group))
                LayerFace(l: l).contentShape(Rectangle())
                    .onTapGesture {
                        if !l.toggle.isEmpty {
                            if groups.contains(l.toggle) { groups.remove(l.toggle) } else { groups.insert(l.toggle) }
                        }
                        if !l.launch.isEmpty { open(l.launch) }
                    }
                    .allowsHitTesting(shown && (!l.toggle.isEmpty || !l.launch.isEmpty))
                    .accessibilityHidden(!shown)
                    .rotationEffect(.degrees(l.angle + (!shown && !reduce && l.effect == "Поворот" ? -35 : 0)))
                    .scaleEffect(!shown && !reduce && l.effect == "Масштаб" ? 0.35 : 1)
                    .offset(y: !shown && !reduce && l.effect == "Снизу" ? 34 : 0)
                    .opacity(shown ? 1 : 0).position(x: l.x,y: l.y)
                    .animation(reduce ? nil : l.animation, value: shown)
            }
        }.frame(width: 320,height: 240).clipped()
    }
}
