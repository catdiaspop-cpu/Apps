import Foundation

enum ToolError: LocalizedError {
    case invalidArguments
    case unknownTool(String)
    case invalidURL
    case noBuildEntry
    case unsupportedCommand(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            return "Некорректные аргументы инструмента."
        case .unknownTool(let name):
            return "Неизвестный инструмент: \(name). Доступны: read_file, write_file, edit_lines, delete_file, mkdir, list_dir, search_files, web_search, web_fetch, run_js, build_app, run_command."
        case .invalidURL:
            return "Некорректный URL."
        case .noBuildEntry:
            return "В workspace нет index.html или src/main.js для сборки."
        case .unsupportedCommand(let command):
            return "Команда «\(command)» не поддерживается. Доступны: ls, cat, head, tail, grep, wc."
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
                name: "run_python",
                description: "Выполняет Python 3 в Pyodide (WASM) внутри приложения. Код самодостаточный; доступа к файлам workspace нет.",
                properties: [
                    "code": ["type": "string", "description": "Код Python для запуска."]
                ],
                required: ["code"]
            ),
            function(
                name: "build_app",
                description: "Собирает статический бандл из workspace в папку dist (index.html с встроенными скриптами и стилями). Используйте перед превью.",
                properties: [:],
                required: []
            ),
            function(
                name: "run_command",
                description: "Запускает ограниченную команду над workspace: ls, cat, head, tail, grep, wc. Исполняются только операции с файлами — внешних процессов нет.",
                properties: [
                    "command": ["type": "string", "description": "Например: cat README.md, ls, grep TODO src"],
                    "path": ["type": "string", "description": "Папка для ls/grep (по умолчанию корень workspace)."]
                ],
                required: ["command"]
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

    static func execute(
        _ call: ToolCall,
        workspace: WorkspaceStore,
        jsEnvironment: JSCEnvironment? = nil,
        pyodide: PyodideRunner? = nil
    ) async throws -> String {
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
        case "run_command":
            guard let command = args["command"] as? String else { throw ToolError.invalidArguments }
            return try runCommand(command, workspace: workspace)
        case "run_js":
            guard let script = args["script"] as? String else { throw ToolError.invalidArguments }
            let environment = jsEnvironment ?? JSCEnvironment(workspace: workspace)
            let result = environment.run(script)
            if let error = result.error {
                return "Ошибка JS (\(String(format: "%.2f", result.duration)) с): \(error)"
            }
            return result.output.isEmpty ? "JS выполнился без вывода." : result.output
        case "run_python":
            guard let code = args["code"] as? String else { throw ToolError.invalidArguments }
            let runner = pyodide ?? PyodideRunner()
            do {
                return try await runner.run(code)
            } catch {
                return "Ошибка Python: \(error.localizedDescription)"
            }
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

    /// Ограниченный «shell» поверх workspace: только операции с файлами.
    private static func runCommand(_ raw: String, workspace: WorkspaceStore) throws -> String {
        let parts = raw.split(separator: " ").map(String.init)
        guard let head = parts.first?.lowercased() else { throw ToolError.invalidArguments }
        let rest = Array(parts.dropFirst())

        switch head {
        case "ls":
            let path = rest.first ?? ""
            let entries = try workspace.list(path)
            if entries.isEmpty { return "Папка пуста." }
            return entries.map { $0.isDirectory ? "📁 \($0.name)/" : "📄 \($0.name)" }.joined(separator: "\n")
        case "cat":
            guard let path = rest.first else { throw ToolError.invalidArguments }
            let content = try workspace.read(path)
            return String(content.prefix(12_000))
        case "head", "tail":
            var limit = 40
            var path: String?
            var index = 0
            while index < rest.count {
                if rest[index] == "-n", index + 1 < rest.count, let value = Int(rest[index + 1]) {
                    limit = value
                    index += 2
                    continue
                }
                if path == nil { path = rest[index] }
                index += 1
            }
            guard let path else { throw ToolError.invalidArguments }
            let lines = try workspace.read(path).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let slice = head == "head" ? Array(lines.prefix(limit)) : Array(lines.suffix(limit))
            return slice.joined(separator: "\n")
        case "grep":
            guard let query = rest.first else { throw ToolError.invalidArguments }
            let path = rest.dropFirst().first ?? ""
            let hits = try workspace.search(path, query: query)
            if hits.isEmpty { return "Совпадений не найдено." }
            return hits.prefix(50).joined(separator: "\n")
        case "wc":
            guard let path = rest.last else { throw ToolError.invalidArguments }
            let content = try workspace.read(path)
            return "\(content.split(separator: "\n").count) строк, \(content.count) символов"
        default:
            throw ToolError.unsupportedCommand(head)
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
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    static func search(_ query: String) async throws -> String {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let endpoints = [
            "https://html.duckduckgo.com/html/?q=",
            "https://lite.duckduckgo.com/lite/?q="
        ]
        for endpoint in endpoints {
            guard let url = URL(string: endpoint + encoded) else { continue }
            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      let html = String(data: data, encoding: .utf8) else { continue }
                let results = parse(html)
                if !results.isEmpty { return format(results) }
            } catch {
                continue
            }
        }
        return "Результаты не найдены."
    }

    // MARK: - Разбор выдачи

    private struct Result {
        var title: String
        var url: String
        var snippet: String
    }

    private static func parse(_ html: String) -> [Result] {
        var results: [Result] = []
        let anchorPatterns = [
            #"<a[^>]*class="[^"]*(?:result__a|result-link)[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#,
            #"<a[^>]*href="([^"]+)"[^>]*class="[^"]*(?:result__a|result-link)[^"]*"[^>]*>(.*?)</a>"#
        ]
        for pattern in anchorPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, range: range) {
                guard match.numberOfRanges >= 3,
                      let linkRange = Range(match.range(at: 1), in: html),
                      let titleRange = Range(match.range(at: 2), in: html) else { continue }
                let title = plainText(String(html[titleRange]))
                let link = decodeRedirect(String(html[linkRange]))
                guard !title.isEmpty, link.hasPrefix("http") else { continue }
                results.append(Result(title: title, url: link, snippet: ""))
            }
            if !results.isEmpty { break }
        }

        var snippets: [String] = []
        if let regex = try? NSRegularExpression(
            pattern: #"<(?:a|div|td)[^>]*class="[^"]*(?:result__snippet|result-snippet)[^"]*"[^>]*>(.*?)</(?:a|div|td)>"#,
            options: [.dotMatchesLineSeparators]
        ) {
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, range: range) {
                if match.numberOfRanges >= 2, let snippetRange = Range(match.range(at: 1), in: html) {
                    snippets.append(plainText(String(html[snippetRange])))
                }
            }
        }
        if !snippets.isEmpty {
            for index in results.indices where index < snippets.count {
                results[index].snippet = snippets[index]
            }
        }
        return results
    }

    private static func format(_ results: [Result]) -> String {
        results.prefix(5).enumerated().map { index, result in
            var line = "\(index + 1). \(result.title)\n\(result.url)"
            if !result.snippet.isEmpty {
                line += "\n   \(result.snippet)"
            }
            return line
        }.joined(separator: "\n\n")
    }

    private static func decodeRedirect(_ link: String) -> String {
        guard let components = URLComponents(string: link),
              let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value else {
            return link
        }
        return target
    }

    private static func plainText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for pair in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            text = text.replacingOccurrences(of: pair.0, with: pair.1)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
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
