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
                LazyVStack(alignment: .leading, spacing: 12) {
                    if model.messages.isEmpty {
                        Text("Начните разговор. Агент сможет читать и изменять файлы в workspace.")
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
                    }

                    ForEach(model.messages) { message in
                        MessageRow(message: message, toolName: toolNames[message.toolCallID ?? ""])
                    }

                    if model.isStreaming {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Агент работает…")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, 4)
                    }
                }
                .padding()
            }
            .navigationTitle("Чат")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = model.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    HStack(alignment: .bottom, spacing: 8) {
                        TextEditor(text: $draft)
                            .frame(minHeight: 44, maxHeight: 120)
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
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                        Button {
                            let text = draft
                            draft = ""
                            model.send(text)
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title2)
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isStreaming)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .alert("Ошибка", isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }
}

struct MessageRow: View {
    let message: ChatMessage
    var toolName: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.role == .user {
                Spacer(minLength: 40)
            }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 6) {
                if message.role == .tool {
                    Text(toolName ?? "инструмент")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if !message.content.isEmpty {
                        Text(message.content)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding(10)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(Color(.label))
                    }
                } else if !message.content.isEmpty {
                    Text(markdownText(message.content))
                        .textSelection(.enabled)
                        .padding(12)
                        .background(
                            message.role == .user
                                ? Color.accentColor
                                : Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 16)
                        )
                        .foregroundStyle(message.role == .user ? Color.white : Color.primary)
                }

                if let toolCalls = message.toolCalls {
                    ForEach(toolCalls) { call in
                        Text("Вызов: \(call.name)")
                            .font(.caption.monospaced())
                            .padding(6)
                            .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            if message.role != .user {
                Spacer(minLength: 40)
            }
        }
    }

    private func markdownText(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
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
                    DisclosureGroup("JS / сборка", isExpanded: $consoleExpanded) {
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

            Section("Доступные модели") {
                if model.models.isEmpty {
                    Text("Модели не загружены.")
                        .foregroundStyle(.secondary)
                } else {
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
