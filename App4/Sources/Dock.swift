import SwiftUI

struct SoftPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !reduce ? 0.91 : 1)
            .animation(reduce ? nil : .spring(duration: 0.23, bounce: 0.24), value: configuration.isPressed)
    }
}

struct Dock: View {
    @EnvironmentObject var k: Kernel
    let vertical: Bool
    let length: CGFloat
    private let palette: [String:Color] = ["notes":.yellow, "tasks":.mint, "timer":.orange, "settings":.white, "js":.cyan, "packages":.purple]
    var body: some View {
        let stack = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let extent = min(max(0,length - 20), CGFloat(k.apps.count * 44 + 10))
        ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
            stack {
                ForEach(k.apps) { app in
                    let active = k.os.session.panels.last(where: { !$0.hidden })?.id == app.id
                    let running = k.os.session.panels.contains { $0.id == app.id }
                    let tint = palette[app.id] ?? Color.accentColor
                    Button {
                        if active { k.edit(app.id) { $0.hidden = true } }
                        else { k.open(app.id) }
                    } label: {
                        Image(systemName: app.icon).font(.system(size: 17, weight: .medium))
                            .foregroundStyle(tint).frame(width: 34, height: 34)
                            .background(tint.opacity(active ? 0.24 : 0.08), in: RoundedRectangle(cornerRadius: 11))
                            .frame(width: 44, height: 44)
                            .overlay(alignment: vertical ? .leading : .bottom) {
                                if running {
                                    Capsule().fill(tint).frame(width: vertical ? 2 : active ? 14 : 5, height: vertical ? active ? 14 : 5 : 2)
                                }
                            }.contentShape(Rectangle())
                    }.accessibilityLabel(app.title)
                    .contextMenu {
                        Button(app.title) { k.open(app.id) }
                        if running { Button("Закрыть", role: .destructive) { k.os.session.panels.removeAll { $0.id == app.id } } }
                    }
                }
            }.padding(5)
        }.frame(width: vertical ? 54 : extent, height: vertical ? extent : 54).matte(21)
    }
}
