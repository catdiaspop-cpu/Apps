import Foundation

enum WorkspaceError: LocalizedError {
    case invalidPath
    case outsideWorkspace
    case notFound
    case invalidRange

    var errorDescription: String? {
        switch self {
        case .invalidPath:
            return "Некорректный путь."
        case .outsideWorkspace:
            return "Путь вне рабочей области."
        case .notFound:
            return "Файл или папка не найдены."
        case .invalidRange:
            return "Некорректный диапазон строк."
        }
    }
}

struct WorkspaceEntry: Identifiable, Codable {
    let id: String
    let name: String
    let path: String
    let isDirectory: Bool
}

final class WorkspaceStore {
    let root: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = base.appendingPathComponent("AgentStudioWorkspace", isDirectory: true)
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func resolve(_ path: String) throws -> URL {
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let candidate = root.appendingPathComponent(path).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath()
        guard resolved.path == rootPath || resolved.path.hasPrefix(rootPath + "/") else {
            throw WorkspaceError.outsideWorkspace
        }
        return resolved
    }

    func relativePath(_ url: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(rootPath + "/") {
            return String(path.dropFirst(rootPath.count + 1))
        }
        return ""
    }

    func list(_ path: String = "") throws -> [WorkspaceEntry] {
        let directory = try resolve(path)
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        return urls.compactMap { url -> WorkspaceEntry? in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            return WorkspaceEntry(
                id: url.path,
                name: url.lastPathComponent,
                path: relativePath(url),
                isDirectory: values?.isDirectory ?? false
            )
        }
        .sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func read(_ path: String) throws -> String {
        let url = try resolve(path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WorkspaceError.notFound
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func write(_ path: String, content: String) throws {
        let url = try resolve(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    func mkdir(_ path: String) throws {
        let url = try resolve(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func delete(_ path: String) throws {
        let url = try resolve(path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WorkspaceError.notFound
        }
        try FileManager.default.removeItem(at: url)
    }

    func editLines(
        _ path: String,
        startLine: Int,
        endLine: Int?,
        replacement: String
    ) throws {
        let url = try resolve(path)
        var text = try String(contentsOf: url, encoding: .utf8)
        var lines = text.components(separatedBy: "\n")
        let start = max(1, startLine)
        let end = min(lines.count, max(start, endLine ?? start))
        guard start <= lines.count else {
            throw WorkspaceError.invalidRange
        }
        lines.replaceSubrange((start - 1)..<end, with: replacement.components(separatedBy: "\n"))
        text = lines.joined(separator: "\n")
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func search(_ path: String, query: String) throws -> [String] {
        let base = try resolve(path)
        let enumerator = FileManager.default.enumerator(
            at: base,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var hits: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if hits.count >= 50 { break }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile != false else { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for (index, line) in text.components(separatedBy: "\n").enumerated() where line.localizedCaseInsensitiveContains(query) {
                hits.append("\(relativePath(url)):\(index + 1): \(line)")
            }
        }
        return hits
    }
}
