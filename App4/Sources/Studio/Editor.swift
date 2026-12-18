import SwiftUI

@MainActor final class Editor: ObservableObject {
    @Published var board = Artboard.sample
    @Published var selection: UUID?
    @Published var preview = false
    @Published var pen = false
    @Published var snap = true
    @Published var file: URL?
    @Published var files: [URL] = []
    @Published var message = ""
    @Published var undo: [Artboard] = []
    @Published var redo: [Artboard] = []
    private var lastChange = Date.distantPast
    var index: Int? { board.layers.firstIndex { $0.id == selection } }
    func record(merge: Bool = false) {
        if !merge || Date.now.timeIntervalSince(lastChange) > 0.45 {
            undo.append(board)
            if undo.count > 40 { undo.removeFirst() }
        }
        lastChange = merge ? .now : .distantPast
        redo.removeAll()
    }
    func history(_ forward: Bool) {
        if forward, let value = redo.popLast() { undo.append(board); board = value }
        else if !forward, let value = undo.popLast() { redo.append(board); board = value }
        lastChange = .distantPast
    }
    func add(_ item: LayerSpec) {
        guard board.layers.count < 80 else { message = "Лимит: 80 слоёв"; return }
        record(); board.layers.append(item); selection = item.id; preview = false
    }
    func newLayer(_ kind: Part) {
        preview = false; pen = kind == .ink
        if pen { return }
        var item = LayerSpec(kind: kind, title: kind.rawValue)
        if kind == .circle { item.width = 64; item.height = 64 }
        if kind == .line { item.height = 18 }
        add(item)
    }
    func field<T>(_ key: WritableKeyPath<LayerSpec,T>, _ layer: LayerSpec) -> Binding<T> {
        Binding(get: { self.board.layers.first { $0.id == layer.id }?[keyPath:key] ?? layer[keyPath:key] }, set: { v in
            guard let i = self.board.layers.firstIndex(where: { $0.id == layer.id }) else { return }
            self.record(merge: true); self.board.layers[i][keyPath:key] = v
        })
    }
    func load(_ next: Artboard, url: URL?) {
        record(); board = next; file = url; selection = next.layers.last?.id; preview = false; pen = false
    }
    func save(copy: Bool = false) {
        do {
            file = try StudioFiles.write(board, to: copy ? nil : file)
            files = try StudioFiles.list()
            message = "Сохранено: \(file?.lastPathComponent ?? "")"
        } catch { message = error.localizedDescription }
    }
}

struct ArtCanvas: View {
    @ObservedObject var e: Editor
    @EnvironmentObject var k: Kernel
    @State private var points: [CGPoint] = []
    @GestureState private var delta = CGSize.zero
    func align(_ n: Double, _ limit: Double) -> Double { min(limit,max(0,e.snap ? (n/4).rounded()*4 : n)) }
    func drag(_ l: LayerSpec, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($delta) { v,d,_ in d = v.translation }
            .onChanged { _ in e.selection = l.id }
            .onEnded { v in
                guard let i = e.index else { return }
                e.record()
                e.board.layers[i].x = align(l.x + v.translation.width / scale,320)
                e.board.layers[i].y = align(l.y + v.translation.height / scale,240)
            }
    }
    var drawing: some Gesture {
        DragGesture(minimumDistance: 0).onChanged { v in
            if points.count < 2048 { points.append(CGPoint(x: min(320,max(0,v.location.x)),y: min(240,max(0,v.location.y)))) }
        }.onEnded { _ in
            defer { points = [] }
            guard points.count > 1 else { return }
            let bounds = Path { $0.addLines(points) }.boundingRect.insetBy(dx: -4,dy: -4)
            var l = LayerSpec(kind: .ink,title: "Штрих",x: bounds.midX,y: bounds.midY,width: bounds.width,height: bounds.height)
            l.points = points.map { CGPoint(x: ($0.x-bounds.minX)/bounds.width,y: ($0.y-bounds.minY)/bounds.height) }
            e.add(l)
        }
    }
    @ViewBuilder func editing(_ scale: CGFloat) -> some View {
        ForEach(e.board.layers) { l in
            if !l.hidden {
                let selected = e.selection == l.id
                LayerFace(l: l).overlay { if selected { Rectangle().stroke(.cyan, style: StrokeStyle(lineWidth: 1,dash: [4,2])) } }
                    .contentShape(Rectangle()).rotationEffect(.degrees(l.angle))
                    .onTapGesture { e.selection = l.id }.gesture(drag(l,scale:scale))
                    .allowsHitTesting(!l.locked && !e.pen)
                    .position(x: l.x,y: l.y)
                    .offset(x: selected ? delta.width/scale : 0,y: selected ? delta.height/scale : 0)
            }
        }
        if e.pen {
            Path { $0.addLines(points) }.stroke(.cyan,lineWidth: 2).frame(width:320,height:240).contentShape(Rectangle()).gesture(drawing)
        }
    }
    var body: some View {
        GeometryReader { g in
            let scale = max(0.01,min(g.size.width/320,g.size.height/240))
            ZStack {
                CuBackdrop()
                if e.preview {
                    LiveBoard(board: e.board) { id in e.message = "Запуск: \(id)" }
                } else { editing(scale) }
            }.frame(width:320,height:240).clipped().scaleEffect(scale).position(x:g.size.width/2,y:g.size.height/2)
        }
    }
}
