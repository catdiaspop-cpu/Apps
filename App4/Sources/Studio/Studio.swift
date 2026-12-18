import SwiftUI

struct Studio: View {
    @StateObject private var e = Editor()
    @EnvironmentObject var k: Kernel
    @Environment(\.dismiss) var dismiss
    @State private var tab = 0
    var toolbar: some View {
        HStack(spacing: 2) {
            Menu {
                Button("Сохранить") { e.save() }
                Button("Сохранить копию") { e.save(copy:true) }
                Button("Пустой холст") { e.load(Artboard(name:"Canvas"),url:nil) }
                Button("Пример Orbit") { e.load(.sample,url:nil) }
                Menu("Открыть") {
                    ForEach(e.files,id: \.self) { url in
                        Button(url.lastPathComponent) {
                            do { e.load(try StudioFiles.load(url),url:url) } catch { e.message = String(describing:error) }
                        }
                    }
                }
                Button("Обновить файлы") { refresh() }
                Divider()
                Button("На рабочий стол") {
                    guard e.board.valid else { e.message = "Некорректный проект"; return }
                    k.os.design = e.board; dismiss()
                }
                Button("Вернуть виджеты") { k.os.design = nil; dismiss() }
            } label: { Label("Studio",systemImage:"square.3.layers.3d").bold().frame(height:40) }
            Spacer(minLength: 0)
            Button { e.history(false) } label: { Image(systemName:"arrow.uturn.backward").frame(width:34,height:40) }.disabled(e.undo.isEmpty)
            Button { e.history(true) } label: { Image(systemName:"arrow.uturn.forward").frame(width:34,height:40) }.disabled(e.redo.isEmpty)
            Menu { ForEach(Part.allCases,id: \.self) { kind in
                Button { e.newLayer(kind); tab = 1 } label: { Label(kind.rawValue,systemImage:kind.icon) }
            } } label: { Image(systemName:"plus").frame(width:36,height:40) }
            Button { e.pen = false; e.preview.toggle() } label: {
                Image(systemName:e.preview ? "stop.fill" : "play.fill").foregroundStyle(.black).frame(width:36,height:28).background(.mint,in:Capsule())
            }
            Button { dismiss() } label: { Image(systemName:"xmark").frame(width:36,height:40) }
        }.padding(.horizontal,8)
    }
    var layers: some View {
        VStack {
            TextField("Название проекта",text:$e.board.name).textFieldStyle(.roundedBorder)
            ForEach(e.board.layers.reversed()) { l in
                HStack {
                    Button { e.selection = l.id; e.pen = false } label: {
                        Label(l.title,systemImage:l.kind.icon).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }
                    Button { e.field(\.locked,l).wrappedValue = !l.locked } label: { Image(systemName:l.locked ? "lock.fill" : "lock.open").frame(width:32) }
                    Button { e.field(\.hidden,l).wrappedValue = !l.hidden } label: { Image(systemName:l.hidden ? "eye.slash" : "eye").frame(width:32) }
                }.padding(9).background(e.selection == l.id ? Color.mint.opacity(0.16) : .white.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
            }
        }
    }
    var inspector: some View {
        VStack(spacing:6) {
            Picker("Раздел",selection:$tab) {
                Text("Слои").tag(0); Text("Форма").tag(1); Text("Эффекты").tag(2); Text("Логика").tag(3)
            }.pickerStyle(.segmented)
            if let i = e.index {
                HStack {
                    Text(e.board.layers[i].title).lineLimit(1).foregroundStyle(.mint); Spacer()
                    Button { e.record(); e.board.layers.swapAt(i,i+1) } label: { Image(systemName:"arrow.up") }.disabled(i+1 >= e.board.layers.count)
                    Button { e.record(); e.board.layers.swapAt(i,i-1) } label: { Image(systemName:"arrow.down") }.disabled(i == 0)
                    Button { var copy = e.board.layers[i]; copy.id = UUID(); copy.x = min(320,copy.x+8); e.add(copy) } label: { Image(systemName:"plus.square.on.square") }
                    Button { e.record(); e.board.layers.remove(at:i); e.selection = nil; tab = 0 } label: { Image(systemName:"trash").foregroundStyle(.pink) }
                }.buttonStyle(.bordered).controlSize(.small)
            }
            ScrollView {
                if tab == 0 { layers }
                else if let i = e.index { Inspector(e:e,l:e.board.layers[i],tab:tab) }
                else { Text("Выберите слой или нажмите +").padding() }
            }.scrollDismissesKeyboard(.interactively)
        }.padding(10).background(Color(white:0.115),in:RoundedRectangle(cornerRadius:18))
    }
    func refresh() {
        do { e.files = try StudioFiles.list() } catch { e.message = error.localizedDescription }
    }
    var body: some View {
        VStack(spacing:4) {
            toolbar
            GeometryReader { g in
                let wide = g.size.width > 500
                let layout = wide ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout())
                layout {
                    VStack(spacing: 2) {
                        ArtCanvas(e:e)
                        HStack {
                            Text(e.preview ? "LIVE" : "320 × 240").monospacedDigit()
                            Spacer()
                            if e.pen { Button("Завершить перо") { e.pen = false }.foregroundStyle(.mint) }
                            Button(e.snap ? "Шаг 4" : "Свободно") { e.snap.toggle() }
                        }.font(.caption).frame(height:26).padding(.horizontal,8)
                    }.frame(height:wide ? nil : min(300,g.size.height*0.46))
                    inspector.frame(width:wide ? 284 : nil)
                }
            }
        }.padding(6).background(Color(white:0.055)).font(.system(size:13,design:.rounded)).tint(.mint)
        .onAppear {
            refresh()
            if let saved = k.os.design { e.board = saved }
            if let draft = k.draft { e.board = draft; e.file = k.draftURL }
            e.selection = e.board.layers.last?.id
        }
        .onDisappear { k.draft = e.board; k.draftURL = e.file }
        .alert("CuStudio",isPresented:Binding(get:{ !e.message.isEmpty },set:{ _ in e.message = "" })) { Button("OK") {} } message: { Text(e.message) }
    }
}
