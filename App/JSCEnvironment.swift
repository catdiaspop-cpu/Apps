import Foundation
import JavaScriptCore

/// Ограниченная среда JavaScriptCore: JS-код выполняется внутри приложения и
/// взаимодействует с workspace через мост `fs` (читать, писать, листить).
struct JSCRunResult {
    var output: String
    var error: String?
    var duration: TimeInterval
}

/// Буфер вывода `console.*` одной сессии JS.
final class JSCLogBuffer {
    var entries: [String] = []
}

final class JSCEnvironment {
    private let context: JSContext
    private let workspace: WorkspaceStore
    private let logs = JSCLogBuffer()
    private var bridgeInstalled = false
    private var preludeError: String?
    private(set) var bridgeStatus = "не проверен"

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
        let context = JSContext()!
        self.context = context
        installBridge()
    }

    /// Последние строки `console` текущей сессии.
    var logText: String {
        logs.entries.joined(separator: "\n")
    }

    func clearLog() {
        logs.entries.removeAll()
    }

    /// Выполняет скрипт и возвращает текстовый результат (вывод консоли + значение).
    func run(_ script: String) -> JSCRunResult {
        let started = Date()
        logs.entries.removeAll()
        guard bridgeInstalled else {
            return JSCRunResult(output: "", error: "Мост JSC не установлен (\(bridgeStatus)). Проверьте, что JavaScriptCore доступен на этом устройстве.", duration: 0)
        }
        context.exception = nil

        if let preludeError, !preludeError.isEmpty {
            return JSCRunResult(output: "", error: "Инициализация JS не удалась: \(preludeError)", duration: 0)
        }
        let value = context.evaluateScript(script)
        let error = context.exception?.toString()
        let duration = Date().timeIntervalSince(started)

        var parts: [String] = []
        if let error, !error.isEmpty {
            parts.append("Ошибка: \(error)")
        } else if let value, !value.isUndefined, !value.isNull {
            if let text = Self.describe(value), !text.isEmpty, text != "undefined" {
                parts.append(text)
            }
        }
        let console = logs.entries.joined(separator: "\n")
        if !console.isEmpty {
            parts.append(console)
        }
        return JSCRunResult(output: parts.joined(separator: "\n"), error: error, duration: duration)
    }

    // MARK: - Мост JS <-> Swift

    private func installBridge() {
        // Один Swift-колбэк: JS передаёт действие и JSON-строку аргументов.
        let bridge = { (action: String, payloadJSON: String) -> String in
            let data = payloadJSON.data(using: .utf8) ?? Data()
            let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            return JSCEnvironment.handle(action: action, payload: payload, workspace: self.workspace, logs: self.logs)
        }
        // Swift-замыкание заворачиваем в JSValue и публикуем как глобальную функцию.
        // (JSContext не умеет KVC — setValue:forKey: здесь выбрасывает исключение.)
        if let value = JSValue(object: bridge, in: context) {
            context.setObject(value, forKeyedSubscript: "__bridge" as NSString)
        }
        context.evaluateScript(prelude)
        bridgeInstalled = context.objectForKeyedSubscript("__bridge") != nil
        preludeError = context.exception?.toString()
        if bridgeInstalled, preludeError == nil {
            bridgeStatus = "мост доступен"
        } else if bridgeInstalled {
            bridgeStatus = "мост есть, но JS-контекст не инициализирован"
        } else {
            bridgeStatus = "мост не установлен"
        }
    }

    private static func handle(action: String, payload: [String: Any], workspace: WorkspaceStore, logs: JSCLogBuffer) -> String {
        func ok(_ result: Any) -> String { json(["ok": true, "result": result]) }
        func fail(_ message: String) -> String { json(["ok": false, "error": message]) }

        do {
            switch action {
            case "log":
                let level = payload["level"] as? String ?? "log"
                let message = payload["message"] as? String ?? ""
                logs.entries.append("\(level): \(message)")
                return ok(NSNull())
            case "fs.read":
                guard let path = payload["path"] as? String else { return fail("Не указан путь.") }
                return ok(["content": try workspace.read(path)])
            case "fs.write":
                guard let path = payload["path"] as? String,
                      let content = payload["content"] as? String else { return fail("Нужны path и content.") }
                try workspace.write(path, content: content)
                return ok(["path": path])
            case "fs.list":
                let path = payload["path"] as? String ?? ""
                let entries = try workspace.list(path)
                return ok(entries.map { ["name": $0.name, "path": $0.path, "directory": $0.isDirectory] })
            case "fs.mkdir":
                guard let path = payload["path"] as? String else { return fail("Не указан путь.") }
                try workspace.mkdir(path)
                return ok(["path": path])
            case "fs.remove":
                guard let path = payload["path"] as? String else { return fail("Не указан путь.") }
                try workspace.delete(path)
                return ok(["path": path])
            case "fs.exists":
                guard let path = payload["path"] as? String else { return fail("Не указан путь.") }
                let url = workspace.resolveOrNil(path)
                return ok(["exists": url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false])
            default:
                return fail("Неизвестное действие моста: \(action)")
            }
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false,\"error\":\"Сериализация\"}"
        }
        return text
    }

    private static func describe(_ value: JSValue) -> String? {
        let text = value.toString() ?? ""
        if text == "[object Object]" {
            if let dictionary = value.toDictionary() {
                let stringKeys = Dictionary(uniqueKeysWithValues: dictionary.map { key, item in
                    (key as? String ?? String(describing: key), item)
                })
                if let data = try? JSONSerialization.data(withJSONObject: stringKeys, options: [.fragmentsAllowed]),
                   let json = String(data: data, encoding: .utf8) {
                    return json
                }
            }
            return text
        }
        return text
    }

    // MARK: - Предустановленный JS-контекст

    private var prelude: String {
        """
        (function () {
          function call(action, payload) {
            const raw = __bridge(action, payload === undefined ? "{}" : JSON.stringify(payload));
            const parsed = JSON.parse(raw);
            if (!parsed.ok) { throw new Error(parsed.error || "bridge error"); }
            return parsed.result;
          }
          function format(args) {
            return Array.prototype.map.call(args, function (value) {
              return typeof value === "string" ? value : JSON.stringify(value);
            }).join(" ");
          }
          globalThis.console = {
            log: function () { call("log", { level: "log", message: format(arguments) }); },
            info: function () { call("log", { level: "info", message: format(arguments) }); },
            warn: function () { call("log", { level: "warn", message: format(arguments) }); },
            error: function () { call("log", { level: "error", message: format(arguments) }); }
          };
          globalThis.fs = {
            read: function (path) { return call("fs.read", { path: String(path) }).content; },
            write: function (path, content) { call("fs.write", { path: String(path), content: String(content) }); },
            list: function (path) { return call("fs.list", { path: path === undefined ? "" : String(path) }); },
            mkdir: function (path) { call("fs.mkdir", { path: String(path) }); },
            remove: function (path) { call("fs.remove", { path: String(path) }); },
            exists: function (path) { return call("fs.exists", { path: String(path) }).exists; }
          };
        })();
        """
    }
}

private extension WorkspaceStore {
    func resolveOrNil(_ path: String) -> URL? {
        try? resolve(path)
    }
}
