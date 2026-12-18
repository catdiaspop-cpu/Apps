import SwiftUI
import JavaScriptCore

struct Node: Codable {
    let type: String
    let label, event: String?
    let value: Double?
    let options: [String]?
}

// Each render is a pure reduction; only JSON crosses the bridge.
actor CuBridge {
    func run(_ script: String, state: String, event: String, value: String) throws -> (String, [Node]) {
        guard let js = JSContext() else { throw CocoaError(.coderInvalidValue) }
        js.evaluateScript("""
        const Cu = {};
        for (const type of ['text','button','slider','field','menu','list','dialog'])
          Cu[type] = (label,event,value,options) => ({type,label,event,value,options});
        function reduce(raw,event,value){
          const state = JSON.parse(raw);
          const nodes = draw(state,event,value);
          return [JSON.stringify(state),JSON.stringify(nodes)];
        }
        """)
        js.evaluateScript(script)
        guard js.exception == nil, let result = js.objectForKeyedSubscript("reduce")?.call(withArguments: [state,event,value])?.toArray() as? [String], result.count == 2,
              result.allSatisfy({ $0.utf8.count < 65536 }) else { throw CocoaError(.coderInvalidValue) }
        let nodes = try JSONDecoder().decode([Node].self, from: Data(result[1].utf8))
        return (result[0], Array(nodes.prefix(64)))
    }
}

struct ScriptSurface: View {
    let package: Package
    @EnvironmentObject var k: Kernel
    @State private var bridge = CuBridge()
    @State private var nodes: [Node] = []
    @State private var busy = false
    @State private var problem = ""
    @State private var dialog: String?
    func send(_ event: String, _ value: String = "") {
        guard !busy else { return }
        busy = true
        let id = package.id, generation = k.generation
        Task { @MainActor in
            defer { busy = false }
            do {
                let result = try await bridge.run(package.script, state: k.os.session.values?[id] ?? "{}", event: event, value: value)
                guard k.generation == generation, k.packages.contains(where: { $0.id == id }) else { return }
                if k.os.session.values == nil { k.os.session.values = [:] }
                k.os.session.values?[id] = result.0
                nodes = result.1
                dialog = nodes.first { $0.type == "dialog" }?.label
            } catch { problem = "CuJS: проверьте draw и формат компонентов. \(error.localizedDescription)" }
        }
    }
    var body: some View {
        ScrollView {
            if !problem.isEmpty { Text(problem) }
            ForEach(nodes.indices, id: \.self) { i in
                CuControl(node: nodes[i], send: send)
            }
        }.disabled(busy).onAppear { send("mount") }
        .alert(dialog ?? "", isPresented: Binding(get: { dialog != nil }, set: { _ in dialog = nil })) { Button("OK") {} }
    }
}
