import SwiftUI
import UniformTypeIdentifiers
import ARM64Core

struct ContentView: View {
    @StateObject private var model = EmulatorModel()
    @State private var showMemorySheet = false
    @State private var showBinaryImporter = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    headerCard
                    controlBar
                    BenchmarkCard(model: model)
                    DisassemblyCard(model: model)
                    RegistersCard(model: model)
                    ConsoleCard(text: model.consoleText)
                    MemorySummaryCard(model: model) {
                        showMemorySheet = true
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(Color.black)
            .navigationTitle("ARM64 Sandbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        model.reset()
                    } label: {
                        Label("Сброс", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .sheet(isPresented: $showMemorySheet) {
                MemorySheetsView(model: model)
            }
            .fileImporter(
                isPresented: $showBinaryImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let hasScopedAccess = url.startAccessingSecurityScopedResource()
                    defer {
                        if hasScopedAccess { url.stopAccessingSecurityScopedResource() }
                    }
                    do {
                        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                           let size = values.fileSize,
                           size > EmulatorModel.maximumRawBinarySize {
                            model.showImportError("Файл больше 1 МиБ — импорт отклонён.")
                            return
                        }
                        let data = try Data(contentsOf: url, options: .mappedIfSafe)
                        model.loadRawBinary(data, name: url.deletingPathExtension().lastPathComponent)
                    } catch {
                        model.showImportError("Не удалось прочитать файл: \(error.localizedDescription)")
                    }
                case .failure(let error):
                    model.showImportError("Не удалось открыть файл: \(error.localizedDescription)")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Header

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.program.title)
                        .font(.headline)
                    Text(model.program.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button {
                        showBinaryImporter = true
                    } label: {
                        Label("Импортировать .bin…", systemImage: "square.and.arrow.down")
                    }
                    Divider()
                    ForEach(DemoProgram.all) { program in
                        Button {
                            model.load(program)
                        } label: {
                            Text(program.title)
                        }
                    }
                } label: {
                    Label("Программа", systemImage: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            HStack(spacing: 16) {
                stat(label: "PC", value: model.pc)
                stat(label: "SP", value: model.sp)
                stat(label: "NZCV", value: model.nzcv)
            }
            if let error = model.errorText {
                Text(error)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func stat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Controls

    private var controlBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    model.step()
                } label: {
                    Label("Шаг", systemImage: "forward.frame")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.isRunning || model.isHalted)

                Button {
                    model.toggleRun()
                } label: {
                    Label(model.isRunning ? "Пауза" : "Запуск",
                          systemImage: model.isRunning ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .font(.subheadline.weight(.semibold))

            HStack {
                Text(model.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Инструкций: \(model.instructionCount)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Benchmark

struct BenchmarkCard: View {
    @ObservedObject var model: EmulatorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Скорость эмулятора")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    model.runBenchmark()
                } label: {
                    Label(model.isBenchmarking ? "Тест…" : "Замерить", systemImage: "speedometer")
                }
                .font(.caption.weight(.semibold))
                .disabled(model.isBenchmarking || model.isRunning)
            }
            Text("Тестирует ALU/ветвления и RAM отдельно, без отрисовки интерфейса.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(model.benchmarkResult)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Disassembly

struct DisassemblyCard: View {
    @ObservedObject var model: EmulatorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Дизассемблер")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(model.currentInstruction)
                    .font(.caption.monospaced())
                    .foregroundStyle(.cyan)
                    .lineLimit(1)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(model.disassembly) { row in
                        HStack(spacing: 8) {
                            Text(row.isCurrent ? "▶" : " ")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.cyan)
                            Text(row.address)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Text(row.text)
                                .font(.caption.monospaced())
                                .foregroundStyle(row.isCurrent ? .white : .white.opacity(0.75))
                            Spacer(minLength: 0)
                            Text(row.word)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary.opacity(0.7))
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .background(row.isCurrent ? Color.cyan.opacity(0.12) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .frame(height: 190)
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Registers

struct RegistersCard: View {
    @ObservedObject var model: EmulatorModel

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Регистры")
                .font(.subheadline.weight(.semibold))
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(model.registers) { row in
                    HStack(spacing: 6) {
                        Text(row.name)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.orange)
                            .frame(width: 28, alignment: .leading)
                        Text(row.value)
                            .font(.caption2.monospaced())
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(row.isChanged ? Color.orange.opacity(0.18) : Color.white.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Console

struct ConsoleCard: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Консоль")
                .font(.subheadline.weight(.semibold))
            ScrollView {
                Text(text.isEmpty ? "— вывод программы появится здесь —" : text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(text.isEmpty ? .secondary : Color.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(minHeight: 44, maxHeight: 140)
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Memory summary

struct MemorySummaryCard: View {
    @ObservedObject var model: EmulatorModel
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Память")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 16) {
                VStack(alignment: .leading) {
                    Text("Замаплено страниц")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(model.mappedPages) × 4 КБ")
                        .font(.caption.monospaced())
                }
                VStack(alignment: .leading) {
                    Text("Реально занято")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(model.dirtyPages) × 4 КБ = \(model.dirtyPages * 4) КБ")
                        .font(.caption.monospaced())
                        .foregroundStyle(.green)
                }
                Spacer()
            }
            Button(action: open) {
                Label("Смотреть страницы", systemImage: "square.grid.3x3")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}
