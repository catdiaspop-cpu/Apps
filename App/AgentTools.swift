import Foundation

enum ToolError: LocalizedError {
    case invalidArguments
    case unknownTool(String)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            return "Некорректные аргументы инструмента."
        case .unknownTool(let name):
            return "Неизвестный инструмент: \(name)."
        case .invalidURL:
            return "Некорректный URL."
        }
    }
}

enum AgentTools {
    static func definitions() -> [[String: Any]] {
        [
            function(
                name: "read_file",
                description: "Читает файл из рабочей области.",
                properties: [
                    "path": ["type": "string", "description": "Относительный путь от корня workspace."]
                ],
                required: ["path"]
            ),
            function(
                name: "write_file",
                description: "Создаёт или перезаписывает файл в рабочей области.",
                properties: [
                    "path": ["type": "string"],
                    "content": ["type": "string"]
                ],
                required: ["path", "content"]
            ),
            function(
                name: "edit_lines",
                description: "Заменяет диапазон строк в файле.",
                properties: [
                    "path": ["type": "string"],
                    "startLine": ["type": "integer"],
                    "endLine": ["type": "integer"],
                    "content": ["type": "string"]
                ],
                required: ["path", "startLine", "content"]
            ),
            function(
                name: "delete_file",
                description: "Удаляет файл или папку.",
                properties: [
                    "path": ["type": "string"]
                ],
                required: ["path"]
            ),
            function(
                name: "mkdir",
                description: "Создаёт папку.",
                properties: [
                    "path": ["type": "string"]
                ],
                required: ["path"]
            ),
            function(
                name: "list_dir",
                description: "Показывает содержимое папки.",
                properties: [
                    "path": ["type": "string", "description": "Пустая строка — корень workspace."]
                ],
                required: []
            ),
            function(
                name: "search_files",
                description: "Ищет текст в файлах workspace.",
                properties: [
                    "path": ["type": "string"],
                    "query": ["type": "string"]
                ],
                required: ["query"]
            ),
            function(
                name: "web_search",
                description: "Ищет информацию в интернете.",
                properties: [
                    "query": ["type": "string"]
                ],
                required: ["query"]
            ),
            function(
                name: "web_fetch",
                description: "Загружает содержимое страницы по URL.",
                properties: [
                    "url": ["type": "string"]
                ],
                required: ["url"]
            )
        ]
    }

    static func execute(_ call: ToolCall, workspace: WorkspaceStore) async throws -> String {
        guard let data = call.argumentsJSON.data(using: .utf8),
              let args = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ToolError.invalidArguments
        }

        switch call.name {
        case "read_file":
            guard let path = args["path"] as? String else { throw ToolError.invalidArguments }
            return try workspace.read(path)
        case "write_file":
            guard let path = args["path"] as? String,
                  let content = args["content"] as? String else { throw ToolError.invalidArguments }
            try workspace.write(path, content: content)
            return "Файл сохранён: \(path)"
        case "edit_lines":
            guard let path = args["path"] as? String,
                  let startLine = args["startLine"] as? Int,
                  let content = args["content"] as? String else { throw ToolError.invalidArguments }
            try workspace.editLines(
                path,
                startLine: startLine,
                endLine: args["endLine"] as? Int,
                replacement: content
            )
            return "Файл изменён: \(path)"
        case "delete_file":
            guard let path = args["path"] as? String else { throw ToolError.invalidArguments }
            try workspace.delete(path)
            return "Удалено: \(path)"
        case "mkdir":
            guard let path = args["path"] as? String else { throw ToolError.invalidArguments }
            try workspace.mkdir(path)
            return "Папка создана: \(path)"
        case "list_dir":
            let path = args["path"] as? String ?? ""
            let entries = try workspace.list(path)
            if entries.isEmpty { return "Папка пуста." }
            return entries.map { entry in
                "\(entry.isDirectory ? "📁" : "📄") \(entry.name)"
            }.joined(separator: "\n")
        case "search_files":
            guard let query = args["query"] as? String else { throw ToolError.invalidArguments }
            let path = args["path"] as? String ?? ""
            let hits = try workspace.search(path, query: query)
            if hits.isEmpty { return "Совпадений не найдено." }
            return hits.joined(separator: "\n")
        case "web_search":
            guard let query = args["query"] as? String else { throw ToolError.invalidArguments }
            return try await WebTools.search(query)
        case "web_fetch":
            guard let urlString = args["url"] as? String else { throw ToolError.invalidArguments }
            return try await WebTools.fetch(urlString)
        default:
            throw ToolError.unknownTool(call.name)
        }
    }

    private static func function(
        name: String,
        description: String,
        properties: [String: [String: Any]],
        required: [String]
    ) -> [String: Any] {
        [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": [
                    "type": "object",
                    "properties": properties,
                    "required": required
                ]
            ]
        ]
    }
}

enum WebTools {
    static func search(_ query: String) async throws -> String {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://html.duckduckgo.com/html/?q=\(encoded)") else {
            throw ToolError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ToolError.invalidURL
        }
        guard let html = String(data: data, encoding: .utf8) else {
            return "Результаты не найдены."
        }

        let pattern = #"<a[^>]+class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return "Результаты не найдены."
        }

        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, range: range)
        var lines: [String] = []
        for match in matches.prefix(5) {
            guard match.numberOfRanges >= 3,
                  let titleRange = Range(match.range(at: 2), in: html),
                  let urlRange = Range(match.range(at: 1), in: html) else { continue }
            let title = String(html[titleRange])
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let link = String(html[urlRange])
            if !title.isEmpty {
                lines.append("• \(title)\n\(link)")
            }
        }
        return lines.isEmpty ? "Результаты не найдены." : lines.joined(separator: "\n")
    }

    static func fetch(_ rawURL: String) async throws -> String {
        guard let url = URL(string: rawURL), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw ToolError.invalidURL
        }
        guard url.host?.lowercased() != "localhost",
              url.host?.lowercased() != "127.0.0.1" else {
            throw ToolError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ToolError.invalidURL
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return "Страница не содержит текста."
        }
        if text.count > 20_000 {
            return String(text.prefix(20_000)) + "\n…"
        }
        return text
    }
}
