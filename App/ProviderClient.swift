import Foundation

enum ProviderError: LocalizedError {
    case invalidURL
    case invalidResponse
    case http(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Некорректный адрес провайдера."
        case .invalidResponse:
            return "Провайдер вернул некорректный ответ."
        case .http(let status, let message):
            return "HTTP \(status): \(message)"
        }
    }
}

final class ProviderClient {
    let config: ProviderConfig

    init(config: ProviderConfig) {
        self.config = config
    }

    func fetchModels() async throws -> [ProviderModel] {
        let url = try endpoint("/models")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else {
            return []
        }

        return items.compactMap { $0["id"] as? String }.map(ProviderModel.init(id:))
    }

    func stream(
        messages: [ChatMessage],
        tools: [[String: Any]],
        notice: ((String) -> Void)? = nil
    ) -> AsyncThrowingStream<StreamChunk, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    try await perform(continuation, messages: messages, tools: tools, toolChoice: true)
                } catch let error as ProviderError {
                    guard case .http(let status, let message) = error,
                          status == 400,
                          message.lowercased().contains("tool") else {
                        continuation.finish(throwing: error)
                        return
                    }
                    // Шаг 1: та же выдача, но без tool_choice.
                    do {
                        try await perform(continuation, messages: messages, tools: tools, toolChoice: false)
                        return
                    } catch let retryError as ProviderError {
                        guard case .http(let retryStatus, let retryMessage) = retryError,
                              retryStatus == 400,
                              retryMessage.lowercased().contains("tool") else {
                            continuation.finish(throwing: retryError)
                            return
                        }
                    }
                    // Шаг 2: модель вообще без function calling.
                    notice?("Выбранная модель не поддерживает инструменты — поиск, JS и доступ к файлам в этом ответе недоступны.")
                    do {
                        try await perform(continuation, messages: messages, tools: nil, toolChoice: false)
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
        }
    }

    private func perform(
        _ continuation: AsyncThrowingStream<StreamChunk, Error>.Continuation,
        messages: [ChatMessage],
        tools: [[String: Any]]?,
        toolChoice: Bool
    ) async throws {
        var body: [String: Any] = [
            "model": config.model,
            "messages": messages.map(messageDictionary),
            "stream": true
        ]
        if let tools {
            body["tools"] = tools
            if toolChoice { body["tool_choice"] = "auto" }
        }

        let bodyData = try JSONSerialization.data(withJSONObject: body)
        let url = try endpoint("/chat/completions")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = bodyData

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        try validate(response, nil)

        var accumulators: [Int: (id: String, name: String, arguments: String)] = [:]

        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let payloadData = payload.data(using: .utf8) else { continue }
            guard let json = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else { continue }

            let choices = json["choices"] as? [[String: Any]] ?? []
            let delta = choices.first?["delta"] as? [String: Any] ?? [:]
            let text = delta["content"] as? String ?? ""
            let rawCalls = delta["tool_calls"] as? [[String: Any]] ?? []

            for raw in rawCalls {
                let index = raw["index"] as? Int ?? 0
                let id = raw["id"] as? String ?? ""
                let function = raw["function"] as? [String: Any] ?? [:]
                let name = function["name"] as? String ?? ""
                let arguments = function["arguments"] as? String ?? ""
                var current = accumulators[index] ?? ("", "", "")
                if !id.isEmpty { current.0 = id }
                current.1 += name
                current.2 += arguments
                accumulators[index] = current
            }

            let usage = (json["usage"] as? [String: Any]).map { item in
                TokenUsage(
                    promptTokens: item["prompt_tokens"] as? Int ?? 0,
                    completionTokens: item["completion_tokens"] as? Int ?? 0,
                    totalTokens: item["total_tokens"] as? Int ?? 0
                )
            }
            let finishReason = choices.first?["finish_reason"] as? String

            if !text.isEmpty || !rawCalls.isEmpty || usage != nil || finishReason != nil {
                let partials = accumulators
                    .sorted { $0.key < $1.key }
                    .map { index, value in
                        PartialToolCall(index: index, id: value.0, name: value.1, arguments: value.2)
                    }
                continuation.yield(
                    StreamChunk(text: text, toolCalls: partials, usage: usage, finishReason: finishReason)
                )
            }
        }

        continuation.finish()
    }

    func messageDictionary(_ message: ChatMessage) -> [String: Any] {
        var dictionary: [String: Any] = ["role": message.role.rawValue]
        if !message.content.isEmpty {
            dictionary["content"] = message.content
        }
        if let toolCalls = message.toolCalls {
            dictionary["tool_calls"] = toolCalls.map { call in
                [
                    "id": call.id,
                    "type": "function",
                    "function": [
                        "name": call.name,
                        "arguments": call.argumentsJSON
                    ]
                ]
            }
        }
        if let toolCallID = message.toolCallID {
            dictionary["tool_call_id"] = toolCallID
        }
        return dictionary
    }

    private func endpoint(_ path: String) throws -> URL {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/" + path) else {
            throw ProviderError.invalidURL
        }
        return url
    }

    private func validate(_ response: URLResponse, _ data: Data?) throws {
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            var message = "HTTP \(http.statusCode)"
            var hasDetail = false
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = json["error"] as? [String: Any],
               let detail = error["message"] as? String {
                message += ": \(detail)"
                hasDetail = true
            }
            if !hasDetail {
                switch http.statusCode {
                case 401, 403:
                    message += " — проверьте API-ключ"
                case 404:
                    message += " — проверьте адрес провайдера и название модели"
                default:
                    message += " — провайдер не смог обработать запрос"
                }
            }
            throw ProviderError.http(status: http.statusCode, message: message)
        }
    }
}
