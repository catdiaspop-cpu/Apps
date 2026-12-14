import Foundation

/// A ready-to-run demo program for the emulator UI.
public struct DemoProgram: Identifiable, Hashable {
    public let id: String
    public let title: String
    public let summary: String
    public let entry: UInt64
    public let stackPointer: UInt64
    public let code: [UInt32]
    /// Optional data blob written at `dataAddress` before execution.
    public let dataAddress: UInt64?
    public let data: [UInt8]

    public init(id: String, title: String, summary: String, entry: UInt64,
                stackPointer: UInt64, code: [UInt32], dataAddress: UInt64? = nil, data: [UInt8] = []) {
        self.id = id
        self.title = title
        self.summary = summary
        self.entry = entry
        self.stackPointer = stackPointer
        self.code = code
        self.dataAddress = dataAddress
        self.data = data
    }

    /// Loads the program into a fresh CPU and returns it, ready to step / run.
    public func instantiate() throws -> CPU {
        let cpu = CPU()
        let codeBytes = code.flatMap { word -> [UInt8] in
            [UInt8(truncatingIfNeeded: word),
             UInt8(truncatingIfNeeded: word >> 8),
             UInt8(truncatingIfNeeded: word >> 16),
             UInt8(truncatingIfNeeded: word >> 24)]
        }
        let pageSize = 0x1000
        // Code occupies `codeSize` bytes starting at `entry`; enough pages to
        // cover the code. Data and stack are mapped after that.
        let codeSize = max(0x4000, ((codeBytes.count + pageSize - 1) / pageSize) * pageSize)
        try cpu.load(binary: codeBytes, at: entry)
        // Map a little scratch RAM after the code for data and stack.
        let dataBase = entry + UInt64(codeSize)
        try cpu.memory.map(address: dataBase, size: 0x2000,
                           permissions: MemoryBus.permissionRead | MemoryBus.permissionWrite)
        if let dataAddress, dataAddress >= dataBase, dataAddress < dataBase + 0x2000 {
            try cpu.memory.writeBytes(at: dataAddress, data)
        }
        // Stack: 64 KiB, lazily backed so almost none of it is really allocated.
        let stackBase = dataBase + 0x2000
        let stackTop = stackBase + 0x2_0000
        try cpu.memory.map(address: stackBase, size: 0x2_0000,
                           permissions: MemoryBus.permissionRead | MemoryBus.permissionWrite)
        if stackPointer == 0 {
            cpu.regs.sp = stackTop & ~UInt64(0xF)
        } else {
            cpu.regs.sp = stackPointer
        }
        cpu.regs.pc = entry
        return cpu
    }

    // MARK: Built-ins

    public static let all: [DemoProgram] = [hello, sum, fibonacci]

    /// Prints a NUL-terminated string from address 0x4C00 using syscall 3 (puts).
    /// Code size is 0x4000 → data base is 0x4000 + 0x4000 = 0x8000.
    public static let hello = DemoProgram(
        id: "hello",
        title: "Hello, AArch64!",
        summary: "Mov, адрес строки и syscall puts",
        entry: 0x4000,
        stackPointer: 0,
        code: [
            0x10020000, // 4000 adr x0, 0x8000
            0xD2800068, // 4004 movz x8, #3        ; puts
            0xD4000001, // 4008 svc #0
            0xD2800028, // 400C movz x8, #1        ; exit
            0xD2800000, // 4010 movz x0, #0
            0xD4000001, // 4014 svc #0
        ],
        dataAddress: 0x8000,
        data: Array("Hello, AArch64!".utf8) + [0]
    )

    /// Sums 1..100 = 5050 and prints it in decimal.
    public static let sum = DemoProgram(
        id: "sum",
        title: "Сумма 1…100",
        summary: "Цикл, cmp и b.lt, вывод числа через syscall write",
        entry: 0x4000,
        stackPointer: 0,
        code: [
            // 4000: movz x0, #0            ; sum
            // 4004: movz x1, #1            ; i
            // loop:
            // 4008: add x0, x0, x1
            // 400C: add x1, x1, #1
            // 4010: cmp x1, #101
            // 4014: b.lt 0x4008
            // ... convert x0 to decimal digits at 0x9000+15 downwards ...
            0xD2800000, 0xD2800021, 0x8B010000, 0x91000421, 0xF101943F, 0x54FFFFAB,
            0xD2800144, 0xD2920002, 0x91003C42, 0xD2800006, 0x39000046, 0x9AC40803,
            0x9B048065, 0x9100C0A5, 0x381FF445, 0xAA0303E0, 0xB5FFFF60, 0x91000441,
            0xD2920006, 0x91003CC6, 0xCB0100C2, 0x91000442, 0xD2800020, 0xD2800048,
            0xD4000001, 0xD2800028, 0xD2800000, 0xD4000001,
        ]
    )

    /// Computes fib(20) = 6765 iteratively and prints it.
    public static let fibonacci = DemoProgram(
        id: "fib",
        title: "Числа Фибоначчи",
        summary: "20 итераций, mul/add, вывод результата",
        entry: 0x4000,
        stackPointer: 0,
        code: [
            // 4000: movz x0, #0 ; movz x1, #1 ; movz x2, #0 ; movz x3, #20
            // loop: x4 = x0 + x1; x0 = x1; x1 = x4; until x2 == 20
            // ... convert x0 to decimal digits at 0x9000+15 downwards ...
            0xD2800000, 0xD2800021, 0xD2800002, 0xD2800283, 0x8B010004, 0xAA0103E0,
            0xAA0403E1, 0x91000442, 0xEB03005F, 0x54FFFF6B, 0xD2800144, 0xD2920002,
            0x91003C42, 0xD2800006, 0x39000046, 0x9AC40803, 0x9B048065, 0x9100C0A5,
            0x381FF445, 0xAA0303E0, 0xB5FFFF60, 0x91000441, 0xD2920006, 0x91003CC6,
            0xCB0100C2, 0x91000442, 0xD2800020, 0xD2800048, 0xD4000001, 0xD2800028,
            0xD2800000, 0xD4000001,
        ]
    )
}
