import SwiftUI

struct CuControl: View {
    let node: Node
    let send: (String, String) -> Void
    @State private var draft = ""
    @State private var position = 0.0
    var body: some View {
        let title = node.label ?? ""
        let action = node.event ?? ""
        switch node.type {
        case "text": Text(title)
        case "button": Button(title) { send(action, "") }.buttonStyle(.bordered)
        case "field": TextField(title, text: $draft).textFieldStyle(.roundedBorder).onSubmit { send(action, draft) }
        case "slider":
            Slider(value: $position, onEditingChanged: { editing in if !editing { send(action, String(position)) } })
                .accessibilityLabel(title).onChange(of: node.value, initial: true) { _, v in position = min(1,max(0,v ?? 0)) }
        case "menu": Menu(title) { choices(action) }
        case "list": VStack(alignment: .leading) { choices(action) }
        case "dialog": EmptyView()
        default: Text("Неизвестный компонент: \(node.type)")
        }
    }
    func choices(_ action: String) -> some View {
        let items = node.options ?? []
        return ForEach(items.indices, id: \.self) { i in
            Button(items[i]) { send(action, items[i]) }
        }
    }
}
