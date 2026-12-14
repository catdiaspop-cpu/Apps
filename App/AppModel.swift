import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var providerConfig: ProviderConfig
    @Published var models: [ProviderModel] = []
    @Published var messages: [ChatMessage] = []
    @Published var workspaceEntries: [WorkspaceEntry] = []
    @Published var isStreaming = false
    @Published var errorMessage: String?
    @Published var tokenUsage: TokenUsage?
    @Published var previewURL: URL?
    @Published var jsOutput: [String] = []

    let workspace: WorkspaceStore
    private let js: JSCEnvironment
    private lazy var pyodide: PyodideRunner = PyodideRunner()
    private var client: ProviderClient
    private var streamTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        let baseURL = defaults.string(forKey: "providerBaseURL") ?? ProviderConfig().baseURL
        let model = defaults.string(forKey: "providerModel") ?? ProviderConfig().model
        let key = KeychainStore.load(account: "apiKey") ?? ""
        let config = ProviderConfig(baseURL: baseURL, apiKey: key, model: model)
        self.providerConfig = config
        self.client = ProviderClient(config: config)
        self.workspace = WorkspaceStore()
        self.js = JSCEnvironment(workspace: self.workspace)
    }

    func loadModels() async {
        do {
            models = try await client.fetchModels()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveProvider(baseURL: String, apiKey: String, model: String) {
        var config = providerConfig
        config.baseURL = baseURL
        config.apiKey = apiKey
        config.model = model
        providerConfig = config
        client = ProviderClient(config: config)

        UserDefaults.standard.set(baseURL, forKey: "providerBaseURL")
        UserDefaults.standard.set(model, forKey: "providerModel")
        try? KeychainStore.save(apiKey, account: "apiKey")
    }

    func refreshWorkspace() {
        do {
            workspaceEntries = try workspace.list()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func send(_ text: String) {
        guard !isStreaming else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        messages.append(ChatMessage(role: .user, content: trimmed))
        isStreaming = true
        errorMessage = nil
        streamTask = Task { await runAgent() }
    }

    var jsBridgeStatus: String { js.bridgeStatus }

    func testJSC() -> String {
        let result = js.run("JSON.stringify({ bridge: typeof __bridge, sum: 1 + 1 })")
        if let error = result.error { return "Ошибка: \(error)" }
        return result.output.isEmpty ? "JSC вернул пустой результат." : result.output
    }

    func testPython() async -> String {
        do {
            return try await pyodide.run("print('hello from python')\nprint(6 * 7)")
        } catch {
            return "Ошибка: \(error.localizedDescription)"
        }
    }

    func testSearch() async -> String {
        let call = ToolCall(id: "diagnostic", name: "web_search", argumentsJSON: #"{"query":"Apple Developer documentation"}"#)
        do {
            return try await AgentTools.execute(call, workspace: workspace, jsEnvironment: js)
        } catch {
            return "Ошибка: \(error.localizedDescription)"
        }
    }

    func runJavaScript(_ script: String) {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let result = js.run(trimmed)
        if let error = result.error {
            jsOutput.append("Ошибка JS: \(error)")
        } else if result.output.isEmpty {
            jsOutput.append("JS выполнился без вывода.")
        } else {
            jsOutput.append(result.output)
        }
    }

    func buildApp() {
        do {
            let summary = try AgentTools.buildApp(workspace: workspace)
            refreshWorkspace()
            errorMessage = nil
            jsOutput.append(summary)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
    }

    private func runAgent() async {
        var steps = 0

        while steps < 6 {
            steps += 1
            let assistantIndex = messages.count
            messages.append(ChatMessage(role: .assistant))

            var accumulated = ""
            var accumulators: [Int: (id: String, name: String, arguments: String)] = [:]

            do {
                for try await chunk in client.stream(
                    messages: messages,
                    tools: AgentTools.definitions(),
                    notice: { [weak self] text in self?.errorMessage = text }
                ) {
                    if !chunk.text.isEmpty {
                        accumulated += chunk.text
                        messages[assistantIndex].content = accumulated
                    }

                    for partial in chunk.toolCalls {
                        var current = accumulators[partial.index] ?? ("", "", "")
                        if !partial.id.isEmpty {
                            current.0 = partial.id
                        }
                        current.1 += partial.name
                        current.2 += partial.arguments
                        accumulators[partial.index] = current
                    }

                    if let chunkUsage = chunk.usage {
                        tokenUsage = chunkUsage
                        messages[assistantIndex].usage = chunkUsage
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
                messages.remove(at: assistantIndex)
                isStreaming = false
                return
            }

            let calls = accumulators
                .sorted { $0.key < $1.key }
                .map { _, value in
                    ToolCall(
                        id: value.0.isEmpty ? UUID().uuidString : value.0,
                        name: value.1,
                        argumentsJSON: value.2
                    )
                }

            messages[assistantIndex].toolCalls = calls.isEmpty ? nil : calls

            if calls.isEmpty {
                isStreaming = false
                return
            }

            for call in calls {
                let result: String
                do {
                    result = try await AgentTools.execute(
                    call,
                    workspace: workspace,
                    jsEnvironment: js,
                    pyodide: pyodide
                )
                } catch {
                    result = "Ошибка инструмента: \(error.localizedDescription)"
                }
                if call.name == "run_js" {
                    jsOutput.append(result)
                }
                messages.append(ChatMessage(role: .tool, content: result, toolCallID: call.id))
            }
        }

        isStreaming = false
    }
}
