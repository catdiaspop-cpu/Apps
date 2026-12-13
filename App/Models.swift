import Foundation

struct ProviderConfig: Codable {
    var baseURL: String
    var apiKey: String
    var model: String

    init(baseURL: String = "https://api.openai.com/v1", apiKey: String = "", model: String = "gpt-4o-mini") {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
    }
}

struct ProviderModel: Identifiable, Codable, Hashable {
    let id: String

    var displayName: String { id }

    var reasoning: Bool {
        let value = id.lowercased()
        return value.contains("o1") || value.contains("o3") || value.contains("o4") ||
            value.contains("gpt-5") || value.contains("reasoning")
    }

    var parameters: [String] {
        var result = ["stream", "tools", "temperature"]
        if reasoning {
            result.removeAll { $0 == "temperature" }
        }
        return result
    }
}

struct TokenUsage: Codable {
    var promptTokens: Int
    var completionTokens: Int
    var totalTokens: Int
}

struct ChatMessage: Identifiable, Codable {
    enum Role: String, Codable {
        case system, user, assistant, tool
    }

    let id: UUID
    var role: Role
    var content: String
    var toolCalls: [ToolCall]?
    var toolCallID: String?
    var usage: TokenUsage?

    init(
        role: Role,
        content: String = "",
        toolCalls: [ToolCall]? = nil,
        toolCallID: String? = nil,
        usage: TokenUsage? = nil
    ) {
        self.id = UUID()
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.usage = usage
    }
}

struct ToolCall: Identifiable, Codable {
    let id: String
    let name: String
    let argumentsJSON: String
}

struct PartialToolCall {
    let index: Int
    let id: String
    let name: String
    let arguments: String
}

struct StreamChunk {
    var text: String = ""
    var toolCalls: [PartialToolCall] = []
    var usage: TokenUsage?
    var finishReason: String?
}
