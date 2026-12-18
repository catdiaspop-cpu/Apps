import SwiftUI

enum Part: String, Codable, CaseIterable {
    case card = "Панель", circle = "Круг", text = "Текст", button = "Кнопка", line = "Линия", ink = "Перо", clock = "Часы"
    var icon: String {
        switch self {
        case .card: return "rectangle"
        case .circle: return "circle"
        case .text: return "textformat"
        case .button: return "hand.tap"
        case .line: return "line.diagonal"
        case .ink: return "scribble"
        case .clock: return "clock"
        }
    }
}
struct LayerSpec: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: Part
    var title = ""
    var x = 160.0, y = 120.0, width = 128.0, height = 42.0
    var angle = 0.0, radius = 16.0, thickness = 2.0, font = 15.0
    var hue = 0.49, saturation = 0.65, brightness = 0.94, opacity = 1.0
    var blur = 0.0, glow = 0.0, border = 0.0
    var surface = "Цвет", motion = "Пружина", effect = "Снизу"
    var duration = 0.38, bounce = 0.23, delay = 0.0
    var hidden = false, locked = false
    var group = "", toggle = "", launch = ""
    var points: [CGPoint] = []
    var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }
    var animation: Animation {
        let a: Animation
        switch motion {
        case "Линейно": a = .linear(duration: duration)
        case "Плавно": a = .easeInOut(duration: duration)
        default: a = .spring(duration: duration, bounce: bounce)
        }
        return a.delay(delay)
    }
    var valid: Bool {
        [x,y,width,height,angle,radius,thickness,font,blur,glow,border].allSatisfy { abs($0) <= 500 } &&
        width >= 1 && height >= 1 && font >= 1 && min(radius,thickness,blur,glow,border) >= 0 &&
        [hue,saturation,brightness,opacity].allSatisfy { (0...1).contains($0) } &&
        (0.05...3).contains(duration) && (0...0.8).contains(bounce) && (0...2).contains(delay) &&
        points.count <= 2048 && points.allSatisfy { abs($0.x) <= 2 && abs($0.y) <= 2 }
    }
}
struct Artboard: Codable, Equatable {
    var version = 1
    var name = "Orbit"
    var layers: [LayerSpec] = []
    var valid: Bool {
        version == 1 && layers.count <= 80 && Set(layers.map(\.id)).count == layers.count && layers.allSatisfy(\.valid)
    }
    static var sample: Self {
        Artboard(layers: [
            LayerSpec(kind: .circle, title: "Сияние", x: 104, y: 96, width: 132, height: 132, hue: 0.54, blur: 16),
            LayerSpec(kind: .card, title: "Стекло", y: 88, width: 282, height: 138, radius: 28, border: 1, surface: "Стекло"),
            LayerSpec(kind: .clock, title: "Время", y: 66, width: 240, height: 60, font: 42, saturation: 0, brightness: 1),
            LayerSpec(kind: .button, title: "Быстрый доступ  ↓", y: 122, width: 184, height: 36, saturation: 0.16, toggle: "menu"),
            LayerSpec(kind: .button, title: "Заметки", x: 90, y: 193, hue: 0.12, group: "menu", launch: "notes"),
            LayerSpec(kind: .button, title: "Секундомер", x: 230, y: 193, delay: 0.08, group: "menu", launch: "timer")
        ])
    }
}

enum StudioFiles {
    static let folder = URL.documentsDirectory.appending(path: "Studio")
    static func list() throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    static func write(_ board: Artboard, to url: URL? = nil) throws -> URL {
        guard board.valid else { throw CocoaError(.fileWriteInvalidFileName) }
        let name = board.name.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(32)
        let file = url ?? folder.appending(path: "\(name)-\(UUID().uuidString.prefix(6)).json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(board).write(to: file, options: .atomic)
        return file
    }
    static func load(_ url: URL) throws -> Artboard {
        let board = try JSONDecoder().decode(Artboard.self, from: Data(contentsOf: url))
        guard board.valid else { throw CocoaError(.fileReadCorruptFile) }
        return board
    }
}
