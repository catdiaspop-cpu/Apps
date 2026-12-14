import Foundation
import SwiftUI
import WebKit

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            ChatView()
                .tabItem {
                    Label("Чат", systemImage: "bubble.left.and.bubble.right")
                }
            WorkspaceView()
                .tabItem {
                    Label("Файлы", systemImage: "folder")
                }
            PreviewView()
                .tabItem {
                    Label("Превью", systemImage: "play.rectangle")
                }
            SettingsView()
                .tabItem {
                    Label("Провайдер", systemImage: "gearshape")
                }
        }
    }
}

struct ChatView: View {
    @EnvironmentObject var model: AppModel
    @State private var draft = ""

    private var toolNames: [String: String] {
        var names: [String: String] = [:]
        for message in model.messages {
            for call in message.toolCalls ?? [] {
                names[call.id] = call.name
            }
        }
        return names
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if model.messages.isEmpty {
                        EmptyState()
                    }

                    ForEach(model.messages) { message in
                        MessageRow(
                            message: message,
                            toolName: toolNames[message.toolCallID ?? ""],
                            isStreaming: model.isStreaming && message.id == model.messages.last?.id
                        )
                    }

                    if model.isStreaming {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Агент работает…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, 32)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Чат")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Text(model.providerConfig.model.isEmpty ? "—" : model.providerConfig.model)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .agentStudioSuggestion)) { note in
                if let prompt = note.object as? String {
                    model.send(prompt)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = model.errorMessage {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                            Spacer(minLength: 0)
                            Button {
                                model.errorMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    }

                    HStack(alignment: .bottom, spacing: 8) {
                        TextEditor(text: $draft)
                            .frame(minHeight: 44, maxHeight: 110)
                            .overlay(alignment: .topLeading) {
                                if draft.isEmpty {
                                    Text("Сообщение агенту…")
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 8)
                                        .allowsHitTesting(false)
                                }
                            }
                            .padding(8)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))

                        Button {
                            let text = draft
                            draft = ""
                            model.send(text)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Color.accentColor, in: Circle())
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isStreaming)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
    }

    private func EmptyState() -> some View {
        VStack(spacing: 14) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Color.accentColor.opacity(0.55))
            Text("Что нужно сделать?")
                .font(.headline)
            Text("Агент читает и правит файлы в workspace, ищет в сети и выполняет JavaScript в JSC.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            VStack(spacing: 8) {
                SuggestionButton(title: "Покажи содержимое workspace", prompt: "Покажи структуру папок и список файлов в workspace.")
                SuggestionButton(title: "Собери React-приложение", prompt: "Собери приложение из workspace в dist и подготовь превью.")
                SuggestionButton(title: "Запусти JS в JSC", prompt: "Выполни в JSC код, который через fs.list покажет корень workspace.")
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
    }
}

struct SuggestionButton: View {
    let title: String
    let prompt: String

    var body: some View {
        Button {
            NotificationCenter.default.post(name: .agentStudioSuggestion, object: prompt)
        } label: {
            HStack {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.subheadline)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

extension Notification.Name {
    static let agentStudioSuggestion = Notification.Name("agentStudioSuggestion")
}

struct MessageRow: View {
    let message: ChatMessage
    var toolName: String? = nil
    var isStreaming = false

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 72)
                Text(message.content)
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
            }
        case .tool:
            ToolResultCard(name: toolName ?? "инструмент", text: message.content)
        case .assistant:
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 11)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    )
                VStack(alignment: .leading, spacing: 8) {
                    if !message.content.isEmpty {
                        Text(markdownText(message.content))
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineSpacing(3)
                        if isStreaming {
                            Text("▍")
                                .font(.subheadline)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    if let calls = message.toolCalls, !calls.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(calls) { call in
                                Label(call.name, systemImage: "gearshape.2")
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color(.tertiarySystemBackground), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer(minLength: 40)
            }
        case .system:
            EmptyView()
        }
    }

    private func markdownText(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

struct ToolResultCard: View {
    let name: String
    let text: String

    private var lineCount: Int {
        text.isEmpty ? 0 : text.split(separator: "\n").count
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "terminal")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(name)
                        .font(.caption2.weight(.semibold).monospaced())
                        .foregroundStyle(Color.accentColor)
                    if lineCount > 0 {
                        Text("\(lineCount) строк")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                if !text.isEmpty {
                    ScrollView {
                        Text(text)
                            .font(.caption.monospaced())
                            .lineSpacing(1)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 130)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct WorkspaceView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            Group {
                if model.workspaceEntries.isEmpty {
                    ContentUnavailableView(
                        "Workspace пуст",
                        systemImage: "folder",
                        description: Text("Агент создаст файлы при первой задаче.")
                    )
                } else {
                    List(model.workspaceEntries) { entry in
                        Label(entry.name, systemImage: entry.isDirectory ? "folder" : "doc.text")
                            .badge(entry.isDirectory ? nil : Text(entry.path))
                    }
                }
            }
            .navigationTitle("Файлы")
            .toolbar {
                Button {
                    model.refreshWorkspace()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
    }
}

struct PreviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var reloadToken = UUID()
    @State private var consoleExpanded = false
    @State private var script = ""

    private var indexURL: URL {
        let dist = model.workspace.root.appendingPathComponent("dist/index.html")
        if FileManager.default.fileExists(atPath: dist.path) { return dist }
        return model.workspace.root.appendingPathComponent("index.html")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let url = model.previewURL {
                    WebPreview(url: url, reloadToken: reloadToken)
                } else {
                    ContentUnavailableView(
                        "Нет превью",
                        systemImage: "play.rectangle",
                        description: Text("Соберите бандл или создайте index.html в workspace.")
                    )
                }

                if !model.jsOutput.isEmpty || !script.isEmpty {
                    DisclosureGroup("JS / сборка · \(model.jsBridgeStatus)", isExpanded: $consoleExpanded) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(model.jsOutput.suffix(6).enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(10)
                        }
                        .frame(maxHeight: 160)
                    }
                    .font(.caption)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }

                HStack(spacing: 8) {
                    TextField("JS: fs.list(\"\")", text: $script)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                    Button("Запустить") {
                        model.runJavaScript(script)
                        script = ""
                        consoleExpanded = true
                    }
                    .font(.caption)
                    .disabled(script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle("Превью")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.buildApp()
                        if FileManager.default.fileExists(atPath: indexURL.path) {
                            model.previewURL = indexURL
                            reloadToken = UUID()
                        }
                    } label: {
                        Label("Собрать", systemImage: "hammer")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if FileManager.default.fileExists(atPath: indexURL.path) {
                            model.previewURL = indexURL
                            reloadToken = UUID()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }
}

struct WebPreview: UIViewRepresentable {
    let url: URL
    var reloadToken: UUID = UUID()

    func makeUIView(context: Context) -> WKWebView {
        WKWebView()
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loadedToken != reloadToken else { return }
        context.coordinator.loadedToken = reloadToken
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var loadedToken: UUID?
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var baseURL: String
    @State private var apiKey: String
    @State private var modelName: String
    @State private var isLoading = false
    @State private var diagnostics: [String] = []

    init() {
        let config = UserDefaults.standard.string(forKey: "providerBaseURL")
            ?? "https://api.openai.com/v1"
        let model = UserDefaults.standard.string(forKey: "providerModel")
            ?? "gpt-4o-mini"
        _baseURL = State(initialValue: config)
        _apiKey = State(initialValue: "")
        _modelName = State(initialValue: model)
    }

    var body: some View {
        Form {
            Section("Провайдер") {
                TextField("Base URL", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API key", text: $apiKey)
                TextField("Модель", text: $modelName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("Если провайдер вернёт 404 — модель недоступна; сначала нажмите «Загрузить модели».")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Сохранить") {
                    model.saveProvider(baseURL: baseURL, apiKey: apiKey, model: modelName)
                }
                Button("Загрузить модели") {
                    isLoading = true
                    Task {
                        await model.loadModels()
                        isLoading = false
                    }
                }
                .disabled(isLoading)
            }

            Section("Диагностика") {
                ForEach(AgentTools.definitions().compactMap { tool in
                    (tool["function"] as? [String: Any])?["name"] as? String
                }, id: \.self) { name in
                    Label(name, systemImage: "wrench.and.screwdriver")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Button("Проверить Python") {
                    Task {
                        let result = await model.testPython()
                        diagnostics.append("Python: " + String(result.prefix(300)))
                    }
                }
                Button("Проверить JSC") {
                    diagnostics.append(contentsOf: ["JSC: " + model.testJSC()])
                }
                Button("Проверить поиск") {
                    Task {
                        let result = await model.testSearch()
                        diagnostics.append("Поиск: " + String(result.prefix(400)))
                    }
                }
                if !diagnostics.isEmpty {
                    ForEach(diagnostics, id: \.self) { line in
                        Text(line)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                    }
                }
            }

            Section("Доступные модели") {
                if model.models.isEmpty {
                    Text("Модели не загружены.")
                        .foregroundStyle(.secondary)
                } else if !model.models.contains(where: { $0.id == modelName }) {
                    Label("«\(modelName)» нет в каталоге этого провайдера", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if !model.models.isEmpty {
                    ForEach(model.models) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.id)
                            if item.reasoning {
                                Text("Рассуждения: поддерживаются")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.parameters.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Провайдер")
    }
}
