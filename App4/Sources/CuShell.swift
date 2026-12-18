import SwiftUI

struct CuBackdrop: View {
    @EnvironmentObject var k: Kernel
    var body: some View {
        if k.os.grid == true {
            Canvas { ctx, size in
                for i in stride(from: 0, to: Int(size.width), by: 20) {
                    for j in stride(from: 0, to: Int(size.height), by: 20) {
                        let dot = Path(ellipseIn: CGRect(x: i, y: j, width: 2, height: 2))
                        ctx.fill(dot, with: .color(.white.opacity(0.14)))
                    }
                }
            }.background(Color(hue: k.os.hue, saturation: 0.34, brightness: 0.16)).ignoresSafeArea()
        } else { Wallpaper(hue: k.os.hue) }
    }
}
struct CuShellOptions: View {
    @EnvironmentObject var k: Kernel
    var body: some View {
        Picker("Панель", selection: $k.os.sideDock) {
            Text("Авто").tag(nil as Bool?)
            Text("Справа").tag(Optional(true))
            Text("Снизу").tag(Optional(false))
        }.pickerStyle(.segmented)
        Toggle("Точечный фон", isOn: Binding(get: { k.os.grid == true }, set: { k.os.grid = $0 }))
        Toggle("Компактные окна", isOn: Binding(get: { k.os.compact == true }, set: { k.os.compact = $0 }))
    }
}
