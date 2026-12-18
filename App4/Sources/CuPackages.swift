import SwiftUI
import JavaScriptCore
import UniformTypeIdentifiers

struct Package: Codable, Identifiable {
    let id, title, icon, script: String
    let version: Int
    let widget: Bool
    @MainActor var module: Module {
        Module(id, title, icon) { _ in ScriptSurface(package: self).id(script) }
    }
}

extension Kernel {
    var apps: [Module] { Catalog.apps + packages.filter { !$0.widget }.map(\.module) }
    var widgets: [Module] { Catalog.widgets + packages.filter(\.widget).map(\.module) }
    func inspect(_ url: URL) throws -> Package {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "cuapp" else { throw CocoaError(.fileReadUnsupportedScheme) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 262145) ?? Data()
        let item = try JSONDecoder().decode(Package.self, from: data)
        guard data.count <= 262144, item.version == 1, !item.title.isEmpty, item.title.count <= 32,
              item.id.range(of: "^[a-z][a-z0-9.-]{1,48}$", options: .regularExpression) != nil,
              !(apps + widgets).contains(where: { $0.id == item.id }) else { throw CocoaError(.fileReadCorruptFile) }
        return item
    }
    func install(_ item: Package) {
        packages.append(item)
        if item.widget { os.widgets.append(item.id) }
    }
    func uninstall(_ id: String) {
        os.session.panels.removeAll { $0.id == id }
        os.widgets.removeAll { $0 == id }
        os.session.values?[id] = nil
        packages.removeAll { $0.id == id }
    }
}

struct PackageManager: View {
    @EnvironmentObject var k: Kernel
    @State private var picking = false
    @State private var pending: Package?
    @State private var message = ""
    var body: some View {
        ScrollView {
            Button("Открыть .cuapp") { picking = true }.buttonStyle(.bordered)
            Text(message).font(.caption)
            ForEach(k.packages) { item in
                HStack {
                    Label(item.title, systemImage: item.icon)
                    Spacer()
                    Button("Удалить") { k.uninstall(item.id) }.foregroundStyle(.red)
                }.padding(8)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
            do { pending = try k.inspect(result.get()); message = "" }
            catch { message = "Проверьте формат, версию и уникальность id. \(error.localizedDescription)" }
        }
        .alert(item: $pending) { item in
            Alert(title: Text("Установить \(item.title)?"), message: Text("Только для доверенного JS. Нет изоляции памяти и времени выполнения. Виджеты запускаются сразу."), primaryButton: .default(Text("Установить")) { k.install(item) }, secondaryButton: .cancel())
        }
    }
}
