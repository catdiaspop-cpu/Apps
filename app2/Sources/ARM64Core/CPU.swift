import Foundation

// MARK: - Public types

public enum ExecutionError: Error, CustomStringConvertible {
    case memory(MemoryFault)
    case illegalInstruction(UInt32, pc: UInt64)
    case unsupported(String, word: UInt32, pc: UInt64)
    case unalignedPC(UInt64)
    case exited(code: Int)

    public var description: String {
        switch self {
        case let .memory(f): return "memory fault: \(f)"
        case let .illegalInstruction(w, pc): return String(format: "illegal instruction 0x%08X at %@", w, hex64(pc))
        case let .unsupported(name, w, pc): return String(format: "unsupported: %@ (0x%08X) at %@", name, w, hex64(pc))
        case let .unalignedPC(pc): return "unaligned PC \(hex64(pc))"
        case let .exited(code): return "program exited with code \(code)"
        }
    }
}

public enum RunState: Equatable {
    /// Instruction budget was exhausted without stopping.
    case budgetExhausted
    /// Stopped at a breakpoint before executing its instruction.
    case breakpoint(pc: UInt64)
    /// The guest asked to exit (via syscall or HLT).
    case exited(code: Int)
}

/// The emulated AArch64 core: registers + sparse memory + a tiny syscall layer.
///
/// Registers live in a plain Swift value (`RegisterFile`); memory is a
/// page-granular sparse map owned separately, so the two scale independently.
public final class CPU {
    public var regs = RegisterFile()
    public let memory: MemoryBus
    public let disassembler = Disassembler()
    public let system = SystemState()

    public var instructionsExecuted: UInt64 = 0
    public var breakpoints: Set<UInt64> = []
    private var halted = false
    private var exitCode: Int?

    public init(memory: MemoryBus = MemoryBus()) {
        self.memory = memory
    }

    public func reset() {
        regs = RegisterFile()
        instructionsExecuted = 0
        halted = false
        exitCode = nil
    }

    /// Loads a raw flat binary at `address` and marks the pages RWX.
    public func load(binary: [UInt8], at address: UInt64, executable: Bool = true) throws {
        let pageSize = MemoryPage.size
        let startPage = address & ~UInt64(pageSize - 1)
        let endAddress = address &+ UInt64(max(binary.count, 1)) &- 1
        let endPage = endAddress & ~UInt64(pageSize - 1)
        let size = Int(endPage &- startPage) + pageSize
        let perms = MemoryBus.permissionRead | MemoryBus.permissionWrite | (executable ? MemoryBus.permissionExec : 0)
        memory.map(address: startPage, size: size, permissions: perms)
        try memory.writeBytes(at: address, binary)
    }

    public func halt(code: Int = 0) {
        halted = true
        exitCode = code
    }

    public var isHalted: Bool { halted }
    public var haltCode: Int? { exitCode }

    // MARK: Step

    /// Executes exactly one instruction.
    public func step() throws {
        // Do not fetch the next (zero-filled) word after a guest exit/HLT.
        guard !halted else { return }
        let pc = regs.pc
        guard pc & 3 == 0 else { throw ExecutionError.unalignedPC(pc) }
        do {
            let word = try memory.fetchInstruction(at: pc)
            regs.pc = pc &+ 4
            try execute(word: word, pc: pc)
        } catch let fault as MemoryFault {
            throw ExecutionError.memory(fault)
        }
        instructionsExecuted &+= 1
    }

    /// Runs until a breakpoint, exit, or the instruction budget is exhausted.
    public func run(maxSteps: Int = 10_000_000, stopOnBreakpoint: Bool = true) throws -> RunState {
        if halted { return .exited(code: exitCode ?? 0) }
        var steps = 0
        while steps < maxSteps {
            if stopOnBreakpoint && breakpoints.contains(regs.pc) {
                return .breakpoint(pc: regs.pc)
            }
            try step()
            steps += 1
            if halted { return .exited(code: exitCode ?? 0) }
        }
        return .budgetExhausted
    }

    /// Writes `bytes` as a NUL-terminated string into guest memory (helper for
    /// building examples / tests from the host side).
    @discardableResult
    public func writeCString(_ text: String, at address: UInt64) throws -> UInt64 {
        let bytes = Array(text.utf8)
        try memory.writeBytes(at: address, bytes)
        try memory.writeU8(address &+ UInt64(bytes.count), 0)
        return address &+ UInt64(bytes.count + 1)
    }

    public func disassemble(at address: UInt64) -> String {
        guard let word = try? memory.fetchInstruction(at: address) else { return ".word <unmapped>" }
        return disassembler.disassemble(word: word, pc: address)
    }

    // MARK: Syscall ABI
    //
    // Very small Linux-like convention used by the built-in examples:
    //   x8 = number, x0..x2 = arguments, result in x0.
    //   1 exit(code)
    //   2 write(fd, ptr, len)      fd 1/2 -> console, fd 0 -> discard
    //   3 puts(ptr)                NUL-terminated string to console
    //   4 getchar()                next byte of stdin or -1

    public enum Syscall: UInt64 {
        case exit = 1
        case write = 2
        case puts = 3
        case getchar = 4
    }

    func handleSyscall() throws {
        let number = regs.readX(8)
        switch Syscall(rawValue: number) {
        case .exit:
            halt(code: Int(Int32(truncatingIfNeeded: regs.readX(0))))
        case .write:
            let fd = regs.readX(0)
            let ptr = regs.readX(1)
            let rawLen = regs.readX(2)
            guard rawLen < 1 << 22 else {
                regs.writeX(0, UInt64.max)
                return
            }
            let len = Int(rawLen)
            if fd == 1 || fd == 2, len > 0 {
                let bytes = try memory.readBytes(at: ptr, count: len)
                consoleWrite(String(decoding: bytes, as: UTF8.self))
                regs.writeX(0, UInt64(len))
            } else {
                regs.writeX(0, 0)
            }
        case .puts:
            var ptr = regs.readX(0)
            var bytes: [UInt8] = []
            while bytes.count < 1 << 20 {
                let b = try memory.readU8(ptr)
                if b == 0 { break }
                bytes.append(b)
                ptr &+= 1
            }
            consoleWrite(String(decoding: bytes, as: UTF8.self))
            regs.writeX(0, UInt64(bytes.count))
        case .getchar:
            if inputBuffer.isEmpty {
                regs.writeX(0, UInt64.max)
            } else {
                regs.writeX(0, UInt64(inputBuffer.removeFirst()))
            }
        case nil:
            throw ExecutionError.unsupported("syscall #\(number)", word: 0, pc: regs.pc &- 4)
        }
    }

    public var inputBuffer: [UInt8] = []

    // MARK: Console output

    public private(set) var consoleText: String = ""
    public var consoleHandler: ((String) -> Void)?

    func consoleWrite(_ text: String) {
        consoleText += text
        if consoleText.count > 32_768 {
            consoleText = String(consoleText.suffix(16_384))
        }
        consoleHandler?(text)
    }
}

// MARK: - System state (a handful of system registers)

public final class SystemState {
    public var spsr: UInt8 = 0
    public var currentEL: UInt8 = 1
    public var tpidrEL0: UInt64 = 0
}
