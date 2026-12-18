import SwiftUI
import JavaScriptCore

struct Module: Identifiable {
    let id: String, title: String, icon: String
    let render: @MainActor (Kernel) -> AnyView
    init<V: View>(_ id: String, _ title: String, _ icon: String, @ViewBuilder body: @escaping @MainActor (Kernel) -> V) {
        self.id = id; self.title = title; self.icon = icon
        render = { AnyView(body($0)) }
    }
}
@MainActor enum Catalog {
    static let apps: [Module] = [
        Module("notes", "Заметки", "note.text") { k in
            TextEditor(text: Binding(get: { k.os.session.note }, set: { k.os.session.note = $0 })).scrollContentBackground(.hidden)
        },
        Module("timer", "Секундомер", "stopwatch") { k in
            VStack(spacing: 16) {
                if let start = k.os.session.start {
                    Text(Date(timeIntervalSince1970: start), style: .timer).font(.largeTitle.monospacedDigit())
                    Button("Сбросить") { k.os.session.start = nil }
                } else { Button("Старт") { k.os.session.start = Date.now.timeIntervalSince1970 } }
            }.buttonStyle(.bordered)
        },
        Module("js", "CuJS", "chevron.left.forwardslash.chevron.right") { _ in ScriptDemo() },
        Module("tasks", "Процессы", "waveform.path.ecg") { k in
            ScrollView {
                ForEach(k.os.session.panels) { p in
                    HStack {
                        Button(p.id) { k.open(p.id) }; Spacer()
                        Text(p.hidden ? "Свёрнуто" : "Открыто").foregroundStyle(.secondary)
                        Button("Закрыть") { k.os.session.panels.removeAll { $0.id == p.id } }
                    }.padding(6)
                }
            }
        },
        Module("packages", "Пакеты", "shippingbox") { _ in PackageManager() },
        Module("settings", "Настройки", "slider.horizontal.3") { _ in Preferences() }
    ]
    static let widgets: [Module] = [
        Module("clock", "Сегодня", "calendar") { _ in
            TimelineView(.everyMinute) { time in
                VStack(alignment: .leading) {
                    Text(time.date, style: .time).font(.title.bold().monospacedDigit())
                    Text(time.date, format: .dateTime.weekday(.wide).day().month())
                }
            }
        },
        Module("memo", "Заметка", "pencil") { k in
            Button(k.os.session.note.isEmpty ? "Записать мысль…" : k.os.session.note) { k.open("notes") }.lineLimit(3)
        },
        Module("activity", "Процессы", "waveform") { k in
            Button("Открыто: \(k.os.session.panels.count)") { k.open("tasks") }
        }
    ]
}

// Only bundled code runs. JS returns native component descriptors, not HTML.
struct ScriptDemo: View {
    @State private var context = JSContext()
    @State private var rows: [[String: String]] = []
    func update() {
        rows = context?.evaluateScript("draw()")?.toArray() as? [[String: String]] ?? []
    }
    var body: some View {
        VStack(spacing: 14) {
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                if let action = row["action"] {
                    Button(row["text"] ?? "") { _ = context?.evaluateScript(action); update() }.buttonStyle(.bordered)
                } else { Text(row["text"] ?? "").font(.title2) }
            }
        }.onAppear {
            context?.evaluateScript("""
            var count = 0;
            var Cu = { text: text => ({text}), button: (text,action) => ({text,action}) };
            function draw(){ return [Cu.text('Счёт: '+count), Cu.button('+ 1','count++')]; }
            """)
            update()
        }
    }
}

struct Preferences: View {
    @EnvironmentObject var k: Kernel
    @State private var transfer = true
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Название ОС", text: $k.os.name).textFieldStyle(.roundedBorder)
                Toggle("Перенести текущий сеанс", isOn: $transfer)
                HStack {
                    Button("Создать снимок") { k.save() }
                    Button("Обновить") { k.refresh() }
                }.buttonStyle(.bordered)
                Text(k.status).textSelection(.enabled)
                ForEach(k.files, id: \.self) { url in
                    Button { k.boot(url, transfer: transfer) } label: {
                        Label(url.lastPathComponent, systemImage: "play.circle").frame(minHeight: 32)
                    }
                }
                Divider()
                Text("Оттенок")
                Slider(value: $k.os.hue)
                Text("Скругление")
                Slider(value: $k.os.radius, in: 0...28)
                CuShellOptions()
                ForEach(k.widgets) { w in
                    Toggle(w.title, isOn: Binding(get: { k.os.widgets.contains(w.id) }, set: { enabled in
                        k.os.widgets.removeAll { $0 == w.id }
                        if enabled { k.os.widgets.append(w.id) }
                    }))
                }
            }
        }.onAppear { k.refresh() }
    }
}
