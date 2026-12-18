import SwiftUI

struct Inspector: View {
    @ObservedObject var e: Editor
    @EnvironmentObject var k: Kernel
    let l: LayerSpec
    let tab: Int
    func slider(_ name: String, _ key: WritableKeyPath<LayerSpec,Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(name).frame(width: 84,alignment: .leading)
            Slider(value: e.field(key,l),in: range)
            Text(l[keyPath:key],format: .number.precision(.fractionLength(0...2))).monospacedDigit().frame(width: 48)
        }
    }
    func menu(_ name: String, _ key: WritableKeyPath<LayerSpec,String>, _ choices: [String]) -> some View {
        HStack {
            Text(name); Spacer()
            Picker(name,selection:e.field(key,l)) { ForEach(choices,id: \.self) { Text($0).tag($0) } }.labelsHidden()
        }
    }
    var body: some View {
        VStack(spacing: 7) {
            if tab == 1 {
                TextField("Текст или имя",text:e.field(\.title,l))
                slider("X",\.x,0...320); slider("Y",\.y,0...240)
                slider("Ширина",\.width,1...330); slider("Высота",\.height,1...250)
                slider("Угол",\.angle,-180...180); slider("Шрифт",\.font,6...88)
                slider("Толщина",\.thickness,0.5...36); slider("Радиус",\.radius,0...100)
            } else if tab == 2 {
                menu("Материал",\.surface,["Цвет","Стекло","Матовый","Градиент"])
                Capsule().fill(l.color).frame(height: 6)
                slider("Тон",\.hue,0...1); slider("Насыщ.",\.saturation,0...1); slider("Яркость",\.brightness,0...1)
                slider("Видимость",\.opacity,0...1); slider("Контур",\.border,0...10)
                slider("Размытие",\.blur,0...32); slider("Свечение",\.glow,0...40)
            } else {
                Text("Группа скрыта до нажатия на переключатель с тем же именем.").foregroundStyle(.secondary)
                TextField("Группа слоя",text:e.field(\.group,l))
                TextField("По нажатию переключить группу",text:e.field(\.toggle,l))
                HStack {
                    Text("Открыть"); Spacer()
                    Picker("Открыть",selection:e.field(\.launch,l)) {
                        Text("Ничего").tag("")
                        ForEach(k.apps) { app in Text(app.title).tag(app.id) }
                    }.labelsHidden()
                }
                menu("Появление",\.effect,["Снизу","Масштаб","Поворот","Плавно"])
                menu("Кривая",\.motion,["Пружина","Линейно","Плавно"])
                slider("Время, с",\.duration,0.05...3); slider("Задержка",\.delay,0...2)
                slider("Отскок",\.bounce,0...0.8)
            }
        }.textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}
