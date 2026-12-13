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

    let workspace: WorkspaceStore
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
                var requestMessages: [[String: Any]] = []
                for message in messages {
                    requestMessages.append(client.messageDictionary(message))
                }
                for try await chunk in client.stream(
                    messages: requestMessages,
                    tools: AgentTools.definitions()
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
                    result = try await AgentTools.execute(call, workspace: workspace)
                } catch {
                    result = "Ошибка инструмента: \(error.localizedDescription)"
                }
                messages.append(ChatMessage(role: .tool, content: result, toolCallID: call.id))
            }
        }

        isStreaming = false
    }
}
