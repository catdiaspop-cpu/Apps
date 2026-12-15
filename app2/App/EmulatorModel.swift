import SwiftUI
import Combine
import Foundation
import ARM64Core

/// UI-facing wrapper around `ARM64Core.CPU`.
///
/// Registers are kept in the core (a tiny value type) and mirrored into a
/// snapshot for SwiftUI; memory stays in the sparse page table and is only
/// read page-by-page when the user opens the memory viewer.
@MainActor
final class EmulatorModel: ObservableObject {

    struct RegisterRow: Identifiable {
        let id: Int
        let name: String
        let value: String
        let isChanged: Bool
    }

    struct DisasmRow: Identifiable {
        let id: UInt64
        let address: String
        let word: String
        let text: String
        let isCurrent: Bool
    }

    struct PageRow: Identifiable {
        let id: UInt64
        let address: String
        let permissions: String
        let isDirty: Bool
    }

    @Published var program: DemoProgram
    @Published var consoleText: String = ""
    @Published var registers: [RegisterRow] = []
    @Published var pc: String = "0x000000004000"
    @Published var sp: String = "0x000000000000"
    @Published var nzcv: String = "----"
    @Published var currentInstruction: String = ""
    @Published var disassembly: [DisasmRow] = []
    @Published var instructionCount: UInt64 = 0
    @Published var mappedPages: Int = 0
    @Published var dirtyPages: Int = 0
    @Published var isRunning: Bool = false
    @Published var statusText: String = "Готов к запуску"
    @Published var errorText: String?
    @Published var pages: [PageRow] = []
    @Published var selectedPageAddress: UInt64?
    @Published var selectedPageBytes: [UInt8] = []

    private var cpu: CPU
    private var runTimer: Timer?
    private var previousRegisters: [UInt64] = []
    private let batchSize = 25_000
    static let maximumRawBinarySize = 1_048_576

    var isHalted: Bool { cpu.isHalted }

    init() {
        self.program = DemoProgram.hello
        self.cpu = (try? DemoProgram.hello.instantiate()) ?? CPU()
        attachConsoleHandler()
        refresh(forceRegisters: true)
        refreshPages()
    }

    // MARK: Lifecycle

    func load(_ program: DemoProgram) {
        stop()
        self.program = program
        consoleText = ""
        errorText = nil
        previousRegisters = []
        do {
            cpu = try program.instantiate()
            attachConsoleHandler()
            statusText = "Загружено: \(program.title)"
        } catch {
            cpu = CPU()
            attachConsoleHandler()
            errorText = "Ошибка загрузки: \(error)"
            statusText = "Ошибка"
        }
        refresh(forceRegisters: true)
        refreshPages()
    }

    func reset() {
        stop()
        load(program)
    }

    /// Loads a flat, little-endian AArch64 binary at 0x4000 (not an ELF file).
    func loadRawBinary(_ data: Data, name: String) {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else {
            showImportError("Файл пустой.")
            return
        }
        guard bytes.count <= Self.maximumRawBinarySize else {
            showImportError("Файл больше 1 МиБ — импорт отклонён.")
            return
        }
        guard bytes.count % 4 == 0 else {
            showImportError("Размер .bin должен быть кратен 4 байтам (инструкции AArch64).")
            return
        }
        guard !(bytes.count >= 4 && bytes[0...3].elementsEqual([0x7F, 0x45, 0x4C, 0x46])) else {
            showImportError("Это ELF-файл. Сейчас поддерживается только плоский AArch64 .bin.")
            return
        }

        var words: [UInt32] = []
        words.reserveCapacity(bytes.count / 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let word = UInt32(bytes[i])
                | (UInt32(bytes[i + 1]) << 8)
                | (UInt32(bytes[i + 2]) << 16)
                | (UInt32(bytes[i + 3]) << 24)
            words.append(word)
        }
        let title = name.isEmpty ? "Импортированный .bin" : name
        let imported = DemoProgram(
            id: "import-\(UUID().uuidString)",
            title: title,
            summary: "RAW AArch64 · вход 0x4000 · \(bytes.count) байт",
            entry: 0x4000,
            stackPointer: 0,
            code: words
        )
        load(imported)
    }

    func showImportError(_ message: String) {
        errorText = message
        statusText = "Ошибка импорта"
    }

    private func attachConsoleHandler() {
        cpu.consoleHandler = { [weak self] text in
            Task { @MainActor in
                self?.consoleText += text
            }
        }
    }

    // MARK: Execution

    func step() {
        guard !isRunning else { return }
        errorText = nil
        do {
            try cpu.step()
            if cpu.isHalted {
                statusText = "Завершено, код \(cpu.haltCode ?? 0)"
            } else {
                statusText = "Шаг выполнен"
            }
        } catch {
            errorText = "\(error)"
            statusText = "Остановка: ошибка"
        }
        refresh(forceRegisters: true)
    }

    func toggleRun() {
        if isRunning { stop() } else { start() }
    }

    func start() {
        guard !isRunning else { return }
        if cpu.isHalted { reset() }
        errorText = nil
        isRunning = true
        statusText = "Выполняется…"
        runTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        runTimer?.invalidate()
        runTimer = nil
        if isRunning {
            isRunning = false
            statusText = "Пауза на \(pc)"
        }
    }

    private func tick() {
        guard isRunning else { return }
        var hitEnd = false
        do {
            for _ in 0..<batchSize {
                if cpu.isHalted { hitEnd = true; break }
                try cpu.step()
            }
        } catch {
            errorText = "\(error)"
            statusText = "Остановка: ошибка"
            stop()
            refresh(forceRegisters: true)
            return
        }
        if hitEnd {
            stop()
            statusText = "Завершено, код \(cpu.haltCode ?? 0)"
        }
        refresh(forceRegisters: false)
    }

    // MARK: Snapshots

    func refresh(forceRegisters: Bool) {
        let regs = cpu.regs
        pc = hex64(regs.pc)
        sp = hex64(regs.sp)
        nzcv = regs.nzcvString()
        instructionCount = cpu.instructionsExecuted
        mappedPages = cpu.memory.mappedPageCount
        dirtyPages = cpu.memory.dirtyPageCount
        currentInstruction = cpu.disassemble(at: regs.pc)

        if forceRegisters || registers.isEmpty {
            var rows: [RegisterRow] = []
            for i in 0..<31 {
                let value = regs.x[i]
                let changed = i < previousRegisters.count && previousRegisters[i] != value
                rows.append(RegisterRow(id: i, name: "x\(i)", value: hex64(value), isChanged: changed))
            }
            registers = rows
            previousRegisters = regs.x
        }

        // Disassembly window around PC (4 instructions before, 8 after).
        var rows: [DisasmRow] = []
        for offset in stride(from: -16, through: 32, by: 4) {
            let address = regs.pc &+ UInt64(bitPattern: Int64(offset))
            if let word = try? cpu.memory.fetchInstruction(at: address) {
                rows.append(DisasmRow(
                    id: address,
                    address: String(format: "%08llX", address),
                    word: String(format: "%08X", word),
                    text: cpu.disassembler.disassemble(word: word, pc: address),
                    isCurrent: offset == 0
                ))
            }
        }
        disassembly = rows
    }

    // MARK: Memory viewer

    func refreshPages() {
        let mem = cpu.memory
        var rows: [PageRow] = []
        let dirty = Set(mem.dirtyPageAddresses())
        for address in mem.mappedPageAddresses() {
            let perms = mem.permissions(at: address) ?? 0
            var text = ""
            text += perms & MemoryBus.permissionRead != 0 ? "r" : "-"
            text += perms & MemoryBus.permissionWrite != 0 ? "w" : "-"
            text += perms & MemoryBus.permissionExec != 0 ? "x" : "-"
            rows.append(PageRow(
                id: address,
                address: hex64(address),
                permissions: text,
                isDirty: dirty.contains(address)
            ))
        }
        pages = rows
        if let selected = selectedPageAddress {
            selectedPageBytes = mem.pageSnapshot(at: selected)
        }
    }

    func selectPage(_ address: UInt64) {
        selectedPageAddress = address
        selectedPageBytes = cpu.memory.pageSnapshot(at: address)
    }

    nonisolated private func hex64(_ value: UInt64) -> String {
        String(format: "0x%016llX", value)
    }
}
