import Foundation
import WebKit

enum PyodideError: LocalizedError {
    case noResult
    case timeout
    case initFailed(String)

    var errorDescription: String? {
        switch self {
        case .noResult:
            return "Pyodide не вернул результат."
        case .timeout:
            return "Pyodide не загрузился за отведённое время (нет сети или CDN недоступен)."
        case .initFailed(let message):
            return "Не удалось инициализировать Pyodide: \(message)"
        }
    }
}

/// Python 3 в WASM (Pyodide) внутри WKWebView. Каждый запуск — отдельная
/// инициализация интерпретатора; доступа к workspace нет, результат — текст.
final class PyodideRunner {
    private let webView: WKWebView
    private var loaded = false

    private static let page = """
    <!doctype html>
    <html lang="ru">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1" />
    </head>
    <body>
      <script src="https://cdn.jsdelivr.net/pyodide/v0.26.2/full/pyodide.js"></script>
      <script>
        window.__agentPython = { ready: false, output: "" };
        function init() {
          try {
            pyodide.setStdout({ batched: function (text) { window.__agentPython.output += text + "\\n"; } });
            window.__agentPython.run = async function (code) {
              window.__agentPython.output = "";
              try {
                const result = await pyodide.runPythonAsync(code);
                return JSON.stringify({
                  ok: true,
                  output: window.__agentPython.output,
                  result: result === undefined ? null : String(result)
                });
              } catch (error) {
                return JSON.stringify({
                  ok: false,
                  output: window.__agentPython.output,
                  error: String(error)
                });
              }
            };
            window.__agentPython.ready = true;
          } catch (error) {
            window.__agentPython.error = String(error);
          }
        }
        if (window.pyodide) { init(); } else { window.addEventListener("load", init); }
      </script>
    </body>
    </html>
    """

    init() {
        let configuration = WKWebViewConfiguration()
        webView = WKWebView(frame: .zero, configuration: configuration)
    }

    func run(_ code: String) async throws -> String {
        try await ensureReady()
        let literal = try Self.jsLiteral(code)
        let raw = try await webView.evaluateJavaScript("window.__agentPython.run(\(literal))")
        guard let text = raw as? String else { throw PyodideError.noResult }
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return text }
        let output = json["output"] as? String ?? ""
        if json["ok"] as? Bool == false {
            let error = json["error"] as? String ?? "неизвестная ошибка"
            return output.isEmpty ? "Ошибка Python: \(error)" : output + "\nОшибка Python: \(error)"
        }
        if !output.isEmpty { return output }
        return json["result"] as? String ?? ""
    }

    private func ensureReady() async throws {
        if !loaded {
            loaded = true
            webView.loadHTMLString(Self.page, baseURL: nil)
        }
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 500_000_000)
            let state = try? await webView.evaluateJavaScript(
                "window.__agentPython && window.__agentPython.ready ? 'ready' : (window.__agentPython && window.__agentPython.error ? 'error:' + window.__agentPython.error : 'loading')"
            ) as? String
            if state == "ready" { return }
            if let state, state.hasPrefix("error:") {
                throw PyodideError.initFailed(String(state.dropFirst(6)))
            }
        }
        throw PyodideError.timeout
    }

    private static func jsLiteral(_ string: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [string])
        guard let array = String(data: data, encoding: .utf8), array.count >= 2 else {
            throw PyodideError.noResult
        }
        return String(array.dropFirst().dropLast())
    }
}
