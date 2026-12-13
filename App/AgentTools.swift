import Foundation

enum ToolError: LocalizedError {
    case invalidArguments
    case unknownTool(String)
    case invalidURL
    case noBuildEntry

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            return "Некорректные аргументы инструмента."
        case .unknownTool(let name):
            return "Неизвестный инструмент: \(name)."
        case .invalidURL:
            return "Некорректный URL."
        case .noBuildEntry:
            return "В workspace нет index.html или src/main.js для сборки."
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
                name: "run_js",
                description: "Выполняет JavaScript в среде JavaScriptCore. Доступен объект fs: fs.read(path), fs.write(path, content), fs.list(path), fs.mkdir(path), fs.remove(path), fs.exists(path).",
                properties: [
                    "script": ["type": "string", "description": "Код JavaScript для выполнения."]
                ],
                required: ["script"]
            ),
            function(
                name: "build_app",
                description: "Собирает статический бандл из workspace в папку dist (index.html с встроенными скриптами и стилями). Используйте перед превью.",
                properties: [:],
                required: []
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

    static func execute(_ call: ToolCall, workspace: WorkspaceStore, jsEnvironment: JSCEnvironment? = nil) async throws -> String {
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
        case "run_js":
            guard let script = args["script"] as? String else { throw ToolError.invalidArguments }
            let environment = jsEnvironment ?? JSCEnvironment(workspace: workspace)
            let result = environment.run(script)
            if let error = result.error {
                return "Ошибка JS (\(String(format: "%.2f", result.duration)) с): \(error)"
            }
            return result.output.isEmpty ? "JS выполнился без вывода." : result.output
        case "build_app":
            return try buildApp(workspace: workspace)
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

    /// Собирает статический бандл: копирует entry-файл в dist/ и встраивает
    /// локальные скрипты и стили, а картинки переносит в dist/assets/.
    static func buildApp(workspace: WorkspaceStore) throws -> String {
        if let react = try reactBundle(workspace: workspace) {
            try workspace.mkdir("dist")
            try workspace.write("dist/index.html", content: react)
            return "Собран React-бандл: dist/index.html (React и Babel загружаются с CDN).\nОткройте вкладку «Превью»."
        }
        let entry = try resolveEntry(workspace: workspace)
        let html = try workspace.read(entry.html)
        let bundle = try inlineReferences(html: html, workspace: workspace)
        try workspace.mkdir("dist")
        try workspace.write("dist/index.html", content: bundle.html)

        var copied: [String] = []
        for asset in bundle.assets {
            if let content = try? workspace.read(asset.source) {
                try workspace.write(asset.destination, content: content)
                copied.append(asset.destination)
            }
        }

        var lines = ["Бандл собран: dist/index.html"]
        lines.append("- встроено скриптов: \(bundle.scripts), стилей: \(bundle.styles)")
        if !copied.isEmpty { lines.append("- перенесено ресурсов: \(copied.count)") }
        if entry.generatedShell {
            lines.append("- создан шаблон страницы для src/main.js")
        }
        lines.append("Откройте вкладку «Превью» и нажмите «Показать».")
        return lines.joined(separator: "\n")
    }

    /// Если в workspace лежит React-проект (package.json с react) и есть
    /// single-file точка входа, собирает страницу с React и Babel из CDN.
    private static func reactBundle(workspace: WorkspaceStore) throws -> String? {
        guard let packageJSON = try? workspace.read("package.json"),
              packageJSON.lowercased().contains("\"react\"") else { return nil }
        guard let entry = ["src/index.jsx", "src/index.js", "src/App.jsx", "src/App.js"]
            .first(where: { (try? workspace.read($0)) != nil }),
              let code = try? workspace.read(entry) else { return nil }
        let withoutImports = code
            .split(separator: "\n")
            .filter { !String($0).trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
            .joined(separator: "\n")

        var styles = ""
        for css in ["src/index.css", "src/styles.css", "src/App.css"] {
            if let content = try? workspace.read(css) {
                styles += "\n<style>\n" + content + "\n</style>\n"
            }
        }

        return """
        <!doctype html>
        <html lang="ru">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
        \(styles)      <script src="https://unpkg.com/react@18/umd/react.production.min.js" crossorigin></script>
          <script src="https://unpkg.com/react-dom@18/umd/react-dom.production.min.js" crossorigin></script>
          <script src="https://unpkg.com/@babel/standalone@7/babel.min.js"></script>
        </head>
        <body>
          <div id="root"></div>
          <script type="text/babel" data-presets="react">
        \(withoutImports)
          </script>
        </body>
        </html>
        """
    }

    private struct Entry {
        var html: String
        var generatedShell: Bool = false
    }

    private static func resolveEntry(workspace: WorkspaceStore) throws -> Entry {
        for candidate in ["dist/index.html", "index.html", "src/index.html", "public/index.html"] {
            if (try? workspace.read(candidate)) != nil {
                return Entry(html: candidate)
            }
        }
        if (try? workspace.read("src/main.js")) != nil {
            let shell = """
            <!doctype html>
            <html lang="ru">
            <head>
              <meta charset="utf-8" />
              <meta name="viewport" content="width=device-width, initial-scale=1" />
              <link rel="stylesheet" href="style.css" />
            </head>
            <body>
              <div id="root"></div>
              <script src="main.js"></script>
            </body>
            </html>
            """
            return Entry(html: shell, generatedShell: true)
        }
        throw ToolError.noBuildEntry
    }

    private struct AssetCopy {
        var source: String
        var destination: String
    }

    private struct BundleResult {
        var html: String
        var scripts = 0
        var styles = 0
        var assets: [AssetCopy] = []
    }

    private static func inlineReferences(html: String, workspace: WorkspaceStore) throws -> BundleResult {
        var result = BundleResult(html: html)
        let pattern = #"<(script|link)\b[^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return result
        }
        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, range: fullRange).reversed()
        var updated = html

        for match in matches {
            guard let range = Range(match.range, in: updated),
                  let tagRange = Range(match.range(at: 1), in: updated) else { continue }
            let tagName = updated[tagRange].lowercased()
            let tag = String(updated[range])
            guard let attribute = localAttribute(tag) else { continue }
            let path = attribute.value
            guard !path.hasPrefix("http://"), !path.hasPrefix("https://"),
                  !path.hasPrefix("//"), !path.hasPrefix("data:") else { continue }
            guard let content = try? workspace.read(path) else { continue }

            if tagName == "script" && path.hasSuffix(".js") {
                let replacement = "<script>\n" + content + "\n</script>"
                updated.replaceSubrange(range, with: replacement)
                result.scripts += 1
            } else if tagName == "link" && path.hasSuffix(".css") {
                let replacement = "<style>\n" + content + "\n</style>"
                updated.replaceSubrange(range, with: replacement)
                result.styles += 1
            } else if path.hasSuffix(".png") || path.hasSuffix(".jpg") || path.hasSuffix(".jpeg")
                || path.hasSuffix(".svg") || path.hasSuffix(".webp") || path.hasSuffix(".gif") {
                let name = (path as NSString).lastPathComponent
                let destination = "dist/assets/" + name
                let rewritten = tag.replacingOccurrences(of: "\"" + path + "\"", with: "\"" + destination + "\"")
                updated.replaceSubrange(range, with: rewritten)
                result.assets.append(AssetCopy(source: path, destination: destination))
            }
        }
        result.html = updated
        return result
    }

    private static func localAttribute(_ tag: String) -> (name: String, value: String)? {
        let pattern = #"(src|href)="([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..<tag.endIndex, in: tag)),
              let valueRange = Range(match.range(at: 2), in: tag) else { return nil }
        let name = tag[Range(match.range(at: 1), in: tag)!].lowercased()
        return (name, String(tag[valueRange]))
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
