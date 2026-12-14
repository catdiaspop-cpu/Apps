import XCTest
@testable import ARM64Core

final class CPUTests: XCTestCase {

    private func makeCPU(program: [UInt32], base: UInt64 = 0x4000) throws -> CPU {
        let cpu = CPU()
        var bytes: [UInt8] = []
        for w in program {
            bytes.append(UInt8(truncatingIfNeeded: w))
            bytes.append(UInt8(truncatingIfNeeded: w >> 8))
            bytes.append(UInt8(truncatingIfNeeded: w >> 16))
            bytes.append(UInt8(truncatingIfNeeded: w >> 24))
        }
        cpu.memory.map(address: base, size: 0x4000,
                       permissions: MemoryBus.permissionRead | MemoryBus.permissionWrite | MemoryBus.permissionExec)
        try cpu.memory.writeBytes(at: base, bytes)
        cpu.regs.pc = base
        cpu.regs.sp = base + 0x3000
        return cpu
    }

    private func runToEnd(_ cpu: CPU) throws -> Int {
        while !cpu.isHalted {
            try cpu.step()
        }
        return cpu.haltCode ?? 0
    }

    // MARK: Basic arithmetic

    func testMoveAndAdd() throws {
        // movz x0, #10 ; movz x1, #32 ; add x0, x0, x1 ; hlt #0
        let cpu = try makeCPU(program: [0xD2800140, 0xD2800401, 0x8B010000, 0xD4400000])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 42)
    }

    func testImmediateAddSubAndCmp() throws {
        // movz x0,#7 ; add x0,x0,#5 ; sub x1,x0,#2 ; cmp x0,#12 ; cset x2,eq ; hlt
        // 0xD28000E0 movz x0,#7
        // 0x91001400 add x0,x0,#5
        // 0xD1000801 sub x1,x0,#2
        // 0xF1003000? cmp x0,#12 → subs xzr,x0,#12 = 0xF1003000? compute: 0xF1000000 | (12<<10)=0x3000 → 0xF1003000, yes
        // 0x9A9F17E2 cset x2,eq (csinc x2,xzr,xzr,ne) = 0x9A9F17E2
        // 0xD4400000 hlt #0
        let cpu = try makeCPU(program: [0xD28000E0, 0x91001400, 0xD1000801, 0xF100301F, 0x9A9F17E2, 0xD4400000])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 12)
        XCTAssertEqual(cpu.regs.x[1], 10)
        XCTAssertEqual(cpu.regs.x[2], 1) // EQ true
    }

    func test32BitArithmeticZeroExtends() throws {
        // movz w0,#0xffff ; movz w1,#1 ; add w0,w0,w1 ; hlt
        // movz w0,#0xffff: sf=0 → 0x52800000|(0xffff<<5)=0x5281FFE0
        // movz w1,#1: 0x52800021
        // add w0,w0,w1: 0x0B010000
        let cpu = try makeCPU(program: [0x529FFFE0, 0x52800021, 0x0B010000, 0xD4400000])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 0x1_0000)
    }

    func testOverflowCarryFlags() throws {
        // movz x0,#0xffff, lsl #48 ; add x0,x0,x0 ; hlt  → carry set, Z=0
        // movz x0,#0xffff,lsl#48: 0xD2F00000 | (0xffff<<5) = 0xD2F1FFE0
        let cpu = try makeCPU(program: [0xD2FFFFE0, 0xAB000000, 0xD4400000])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 0xFFFE_0000_0000_0000)
        XCTAssertTrue(cpu.regs.c)
        XCTAssertTrue(cpu.regs.n)
        XCTAssertFalse(cpu.regs.z)
        XCTAssertFalse(cpu.regs.v)
    }

    func testMultiplyDivideAndShift() throws {
        // movz x0,#12 ; movz x1,#5 ; mul x2,x0,x1 ; udiv x3,x2,x0 ; lsl x4,x1,x1 → 5<<5=160 ; hlt
        let cpu = try makeCPU(program: [
            0xD2800180, // movz x0,#12
            0xD28000A1, // movz x1,#5
            0x9B017C02, // mul x2,x0,x1 (madd x2,x0,x1,xzr)
            0x9AC00843, // udiv x3,x2,x0
            0x9AC12024, // lsl x4,x1,x1
            0xD4400000,
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[2], 60)
        XCTAssertEqual(cpu.regs.x[3], 5)
        XCTAssertEqual(cpu.regs.x[4], 160)
    }

    func testSignedDivideAndNeg() throws {
        // movn x0,#0 (=-1) ; movz x1,#7 ; sdiv x2,x1,x0 (-7) ; neg x3,x2 (7) ; hlt
        let cpu = try makeCPU(program: [
            0x92800000, // movn x0,#0 → -1
            0xD28000E1, // movz x1,#7
            0x9AC00C22, // sdiv x2,x1,x0
            0xCB0203E3, // neg x3,x2 (sub x3,xzr,x2)
            0xD4400000,
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[2], UInt64(bitPattern: -7))
        XCTAssertEqual(cpu.regs.x[3], 7)
    }

    func testLogicalImmediate() throws {
        // movz x0,#0xff ; and x1,x0,#0xf ; orr x2,x1,#0x30 ; eor x3,x2,#0xff ; hlt
        let cpu = try makeCPU(program: [
            0xD2801FE0, // movz x0,#0xff
            0x92400C01, // and x1,x0,#0xf
            0xB27C0422, // orr x2,x1,#0x30
            0xD2401C43, // eor x3,x2,#0xff  (bitmask 0xff)
            0xD4400000,
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[1], 0x0F)
        XCTAssertEqual(cpu.regs.x[2], 0x3F)
        XCTAssertEqual(cpu.regs.x[3], 0xFF ^ 0x3F)
    }

    func testUBFMShiftAliases() throws {
        // movz x0,#1 ; lsl x0,x0,#4 ; lsr x1,x0,#2 ; asr x2,x0,#1 ; hlt
        let cpu = try makeCPU(program: [
            0xD2800020, // movz x0,#1
            0xD37CEC00, // lsl x0,x0,#4 → ubfm x0,x0,#60,#63
            0xD342FC01, // lsr x1,x0,#2 → ubfm x1,x0,#2,#63
            0x9341FC02, // asr x2,x0,#1
            0xD4400000,
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 16, "lsl x0,x0,#4")
        XCTAssertEqual(cpu.regs.x[1], 4, "lsr x1,x0,#2")
        XCTAssertEqual(cpu.regs.x[2], 8, "asr x2,x0,#1")
    }

    func testNegativeAsr() throws {
        // movn x0,#0 (=-1) ; asr x1,x0,#4 ; hlt
        let cpu = try makeCPU(program: [0x92800000, 0x9344FC01, 0xD4400000])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[1], UInt64.max)
    }

    func testExtendAndLoadStore() throws {
        // movz x0,#0x1234 ; str x0,[sp,#-16]! ; ldr x1,[sp],#16 ; ldrb w2,[x1]? ...
        let cpu = try makeCPU(program: [
            0xD2824680, // movz x0,#0x1234
            0xF81F0FE0, // str x0,[sp,#-16]!
            0xF84107E1, // ldr x1,[sp],#16
            0xD4400000,
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 0x1234)
        XCTAssertEqual(cpu.regs.x[1], 0x1234)
        XCTAssertEqual(cpu.regs.sp, 0x7000)
    }

    func testLoadStoreWidthsAndSignExtend() throws {
        // movz x0,#0x80 ; strb w0,[sp,#-8]! ; ldrsb x1,[sp] ; ldrsb w2,[sp] ; ldrb w3,[sp] ; ldrh w4,[sp]
        let cpu = try makeCPU(program: [
            0xD2801000, // movz x0,#0x80
            0x381F8FE0, // strb w0,[sp,#-8]!  (unscaled -8)
            0x398003E1, // ldrsb x1,[sp]  (unsigned imm 0)
            0x39C003E2, // ldrsb w2,[sp]
            0x394003E3, // ldrb w3,[sp]
            0x794003E4, // ldrh w4,[sp]
            0xD4400000,
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[1], UInt64(bitPattern: -128))
        XCTAssertEqual(cpu.regs.x[2], 0xFFFF_FF80)
        XCTAssertEqual(cpu.regs.x[3], 0x80)
        XCTAssertEqual(cpu.regs.x[4], 0x80)
    }

    func testSTPandLDP() throws {
        // movz x0,#1 ; movz x1,#2 ; stp x0,x1,[sp,#-16]! ; ldp x2,x3,[sp],#16 ; hlt
        let cpu = try makeCPU(program: [
            0xD2800020, // movz x0,#1
            0xD2800041, // movz x1,#2
            0xA9BF07E0, // stp x0,x1,[sp,#-16]!
            0xA8C10FE2, // ldp x2,x3,[sp],#16
            0xD4400000,
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[2], 1)
        XCTAssertEqual(cpu.regs.x[3], 2)
        XCTAssertEqual(cpu.regs.sp, 0x7000)
    }

    func testBranchAndLinkAndConditional() throws {
        // movz x0,#0 ; b +8 (skip next) ; add x0,x0,#99 ; add x0,x0,#1 ; bl +8 (skip next) ; add x0,x0,#2 ; hlt
        // Easier: build via addresses.
        let base: UInt64 = 0x4000
        // 0x4000: movz x0,#0
        // 0x4004: b 0x400C (offset +8 → imm26=2 → 0x14000002)
        // 0x4008: add x0,x0,#99 (skipped)
        // 0x400C: bl 0x4014 (offset +8 → 0x94000002) → lr=0x4010
        // 0x4010: add x0,x0,#2
        // 0x4014: add x0,x0,#1  ← bl returns here
        // 0x4018: ret → back to 0x4010? infinite… so instead make it linear:
        // 0x4000: movz x0,#0
        // 0x4004: b 0x400C
        // 0x4008: add x0,x0,#99
        // 0x400C: bl 0x4014
        // 0x4010: ret? no.
        // Simpler test: b skips, then cbz loop counts to 5.
        let cpu = try makeCPU(program: [
            0xD2800000, // 4000 movz x0,#0
            0x14000002, // 4004 b 400C
            0x91018C00, // 4008 add x0,x0,#99 (skipped)
            0x91000400, // 400C add x0,x0,#1
            0xF100141F, // 4010 cmp x0,#5
            0x54FFFFC1, // 4014 b.ne 400C  (offset -8 = -2 words: imm19 = -2 → 0x54FFFFC1)
            0xD4400000, // 4018 hlt
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 5)
    }

    func testBLandRET() throws {
        // 4000: movz x0,#0 ; 4004: bl 4010 ; 4008: add x0,x0,#1 ; 400C: b 4014 ; 4010: add x0,x0,#41 ; 4014: ret? no
        // 4000 movz x0,#0
        // 4004 bl 0x4010 (offset +12 → imm26=3 → 0x94000003)
        // 4008 add x0,x0,#1
        // 400C hlt
        // 4010 add x0,x0,#41
        // 4014 ret (returns to 0x4008)
        let cpu = try makeCPU(program: [
            0xD2800000, // 4000
            0x94000003, // 4004 bl 4010
            0x91000400, // 4008 add x0,x0,#1
            0xD4400000, // 400C hlt
            0x9100A400, // 4010 add x0,x0,#41
            0xD65F03C0, // 4014 ret
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 42)
    }

    func testCBZandCBNZandTBZ() throws {
        // movz x0,#3 ; tbz x0,#0,skip (bit0=1 so not taken) ; add x0,x0,#10 ; cbz x0,skip ; add x0,x0,#4 ; hlt
        // 4000 movz x0,#3
        // 4004 tbz x0,#0,+8 → not taken (0x36F80000 | (0<<19) | (rt=0) | (imm14=2)) = 0x36000020? Let's build via helper.
        let cpu = try makeCPU(program: [
            0xD2800060, // 4000 movz x0,#3
            0x36000040, // 4004 tbz x0,#0,0x400C  (imm14=2 → +8)
            0x91002800, // 4008 add x0,x0,#10
            0xB4000040, // 400C cbz x0,0x4014 (imm19=2 → +8)
            0x91001000, // 4010 add x0,x0,#4
            0xD4400000, // 4014 hlt
        ])
        _ = try runToEnd(cpu)
        XCTAssertEqual(cpu.regs.x[0], 17) // tbz not taken, cbz not taken (x0=13)
    }

    // MARK: Syscalls, console and memory

    func testPutsSyscall() throws {
        let cpu = try makeCPU(program: [])
        let base: UInt64 = 0x4000
        // Program: ldr x0, =msg ; movz x8,#3 ; svc #0 ; movz x8,#1 ; movz x0,#7 ; svc #0 ; msg: "hi\0"
        // Place msg at 0x4100.
        // adr x0, 0x4100 from 0x4000: offset 0x100 → immlo=0, immhi=0x40 → 0x10000000 | (0x40<<5) = 0x10000800
        let program: [UInt32] = [
            0x10000800, // 4000 adr x0, 0x4100
            0xD2800068, // 4004 movz x8,#3
            0xD4000001, // 4008 svc #0
            0xD2800028, // 400C movz x8,#1
            0xD28000E0, // 4010 movz x0,#7
            0xD4000001, // 4014 svc #0
        ]
        var bytes: [UInt8] = []
        for w in program {
            bytes.append(UInt8(truncatingIfNeeded: w)); bytes.append(UInt8(truncatingIfNeeded: w >> 8))
            bytes.append(UInt8(truncatingIfNeeded: w >> 16)); bytes.append(UInt8(truncatingIfNeeded: w >> 24))
        }
        cpu.memory.map(address: base, size: 0x4000,
                       permissions: MemoryBus.permissionRead | MemoryBus.permissionWrite | MemoryBus.permissionExec)
        try cpu.memory.writeBytes(at: base, bytes)
        cpu.regs.pc = base
        try cpu.writeCString("hi there", at: 0x4100)
        let code = try runToEnd(cpu)
        XCTAssertEqual(code, 7)
        XCTAssertEqual(cpu.consoleText, "hi there")
    }

    func testSparseMemoryDoesNotAllocateUntilWritten() throws {
        let bus = MemoryBus()
        bus.map(address: 0x1000_0000, size: 16 * 1024 * 1024,
                 permissions: MemoryBus.permissionRead | MemoryBus.permissionWrite)
        XCTAssertEqual(bus.mappedPageCount, 4096)
        XCTAssertEqual(bus.dirtyPageCount, 0)
        XCTAssertEqual(try bus.readU64(0x1000_0000), 0)
        XCTAssertEqual(bus.dirtyPageCount, 0, "reads must not allocate")
        try bus.writeU64(0x1000_0000, 0xDEAD_BEEF)
        XCTAssertEqual(bus.dirtyPageCount, 1, "only the touched page is backed")
        XCTAssertEqual(try bus.readU64(0x1000_0000), 0xDEAD_BEEF)
        XCTAssertEqual(try bus.readU64(0x1000_1000), 0)
    }

    func testPermissionsAndFaults() throws {
        let bus = MemoryBus()
        bus.map(address: 0x2000, size: 0x1000, permissions: MemoryBus.permissionRead)
        XCTAssertThrowsError(try bus.writeU8(0x2000, 1))
        bus.map(address: 0x3000, size: 0x1000, permissions: MemoryBus.permissionRead | MemoryBus.permissionWrite)
        XCTAssertThrowsError(try bus.readU32(0x3001))
        XCTAssertThrowsError(try bus.readU32(0x9000))
    }

    func testBreakpoints() throws {
        let cpu = try makeCPU(program: [
            0xD2800020, // movz x0,#1
            0xD2800040, // movz x0,#2
            0xD2800060, // movz x0,#3
            0xD4400000,
        ])
        cpu.breakpoints = [0x4008]
        let state = try cpu.run(maxSteps: 100)
        XCTAssertEqual(state, .breakpoint(pc: 0x4008))
        XCTAssertEqual(cpu.regs.x[0], 2)
        cpu.breakpoints = []
        let final = try cpu.run(maxSteps: 100)
        XCTAssertEqual(final, .exited(code: 0))
        XCTAssertEqual(cpu.regs.x[0], 3)
    }

    // MARK: Disassembler

    func testDisassemblerCanonicalForms() {
        let d = Disassembler()
        let cases: [(UInt32, UInt64, String)] = [
            (0xD2800540, 0x4000, "movz x0, #42"),
            (0x91002000, 0x4000, "add x0, x0, #8"),
            (0xD1002000, 0x4000, "sub x0, x0, #8"),
            (0x8B010800, 0x4000, "add x0, x0, x1, lsl #2"),
            (0xF9400020, 0x4000, "ldr x0, [x1]"),
            (0xF9400820, 0x4000, "ldr x0, [x1, #0x10]"),
            (0xF9000820, 0x4000, "str x0, [x1, #0x10]"),
            (0x14000002, 0x4000, "b 0x4008"),
            (0x94000002, 0x4000, "bl 0x4008"),
            (0x54FFFFC1, 0x4000, "b.ne 0x3ff8"),
            (0xD65F03C0, 0x4000, "ret"),
            (0xD4000001, 0x4000, "svc #0"),
            (0xD503201F, 0x4000, "nop"),
            (0xA9BF7BFD, 0x4000, "stp x29, x30, [sp, #-0x10]!"),
            (0xA8C17BFD, 0x4000, "ldp x29, x30, [sp], #0x10"),
            (0x9B017C02, 0x4000, "mul x2, x0, x1"),
            (0x9AC00803, 0x4000, "udiv x3, x2, x0"),
            (0xD37CEC00, 0x4000, "lsl x0, x0, #4"),
            (0xD342FC01, 0x4000, "lsr x1, x0, #2"),
            (0x9341FC02, 0x4000, "asr x2, x0, #1"),
            (0x9A9F17E2, 0x4000, "cset x2, eq"),
            (0xCB0203E3, 0x4000, "neg x3, x2"),
            (0xF81F0FE0, 0x4000, "str x0, [sp, #-0x10]!"),
            (0xF84107E1, 0x4000, "ldr x1, [sp], #0x10"),
        ]
        for (word, pc, expected) in cases {
            XCTAssertEqual(d.disassemble(word: word, pc: pc), expected,
                           String(format: "word 0x%08X", word))
        }
    }
}
