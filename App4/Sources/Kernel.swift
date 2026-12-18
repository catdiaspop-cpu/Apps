import SwiftUI

struct Panel: Codable, Identifiable {
    let id: String
    var x = 0.5, y = 0.4
    var width: Double?, height: Double?
    var hidden = false, full = false
}
struct Session: Codable {
    var panels: [Panel] = []
    var values: [String:String]?
    var archive: [String]?
    var note = ""
    var start: Double?
}
struct SystemImage: Codable {
    var version = 1
    var name = "CuOS · Dusk"
    var design: Artboard?
    var hue = 0.68
    var sideDock: Bool?, grid: Bool?, compact: Bool?
    var radius = 18.0
    var widgets = ["clock", "memo"]
    var session = Session()
}
@MainActor final class Kernel: ObservableObject {
    @Published var studio = false
    var draft: Artboard?
    var draftURL: URL?
    @Published var generation = UUID()
    @Published var packages: [Package] = [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(packages), forKey: "packages") }
    }
    @Published var os = SystemImage()
    @Published var files: [URL] = []
    @Published var status = ""
    let folder = URL.documentsDirectory.appending(path: "Snapshots")
    init() {
        if let data = UserDefaults.standard.data(forKey: "packages") {
            packages = (try? JSONDecoder().decode([Package].self, from: data)) ?? []
        }
        if let data = UserDefaults.standard.data(forKey: "desktop"),
           let saved = try? JSONDecoder().decode(SystemImage.self, from: data) { os = saved }
        do {
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try write(SystemImage())
                try write(SystemImage(name: "CuOS · Pine", hue: 0.43, radius: 9, widgets: ["clock", "activity"]))
            }
            refresh()
        } catch { status = error.localizedDescription }
    }
    func refresh() {
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        } catch { status = error.localizedDescription }
    }
    func write(_ image: SystemImage) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = folder.appending(path: "\(Int(Date.now.timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).json")
        try encoder.encode(image).write(to: url, options: .atomic)
    }
    func save() {
        do { try write(os); status = "Снимок сохранён"; refresh() }
        catch { status = error.localizedDescription }
    }
    func boot(_ url: URL, transfer: Bool) {
        do {
            var next = try JSONDecoder().decode(SystemImage.self, from: Data(contentsOf: url))
            let ids = next.session.panels.map(\.id)
            guard next.design?.valid != false, next.version == 1, (0...1).contains(next.hue), (0...28).contains(next.radius),
                  Set(ids).count == ids.count, Set(ids).isSubset(of: apps.map(\.id)),
                  Set(next.widgets).count == next.widgets.count,
                  Set(next.widgets).isSubset(of: widgets.map(\.id)),
                  next.session.panels.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) })
            else { status = "Несовместимый снимок или компонент"; return }
            if transfer { next.session = os.session }
            else { try write(os); refresh(); generation = UUID() }
            draft = nil; draftURL = nil
            os = next
            status = "Запущена \(next.name)"
        } catch { status = String(describing: error) }
    }
    func edit(_ id: String, _ change: (inout Panel) -> Void) {
        if let i = os.session.panels.firstIndex(where: { $0.id == id }) { change(&os.session.panels[i]) }
    }
    func open(_ id: String) {
        if id == "studio" { studio = true; return }
        guard apps.contains(where: { $0.id == id }) else { return }
        var p = os.session.panels.first { $0.id == id } ?? Panel(id: id)
        os.session.panels.removeAll { $0.id == id }
        p.hidden = false
        os.session.panels.append(p)
    }
}
