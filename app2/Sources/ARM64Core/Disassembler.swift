import Foundation

/// A compact AArch64 disassembler covering the instructions the CPU executes.
/// Output uses canonical ARM syntax (`add x0, x1, #8`, `ldr x0, [x1, #16]`,
/// `b.eq 0x4000`), which reads well in the UI and in the tests.
public final class Disassembler {
    public init() {}

    private static let condNames = ["eq", "ne", "cs", "cc", "mi", "pl", "vs", "vc",
                                    "hi", "ls", "ge", "lt", "gt", "le", "al", "nv"]
    private static let shiftNames = ["lsl", "lsr", "asr", "ror"]
    private static let extendNames = ["uxtb", "uxth", "uxtw", "uxtx", "sxtb", "sxth", "sxtw", "sxtx"]

    // MARK: Helpers

    private func reg(_ index: Int, _ bits: Int, sp: Bool = false) -> String {
        if index == 31 {
            if sp { return bits == 64 ? "sp" : "wsp" }
            return bits == 64 ? "xzr" : "wzr"
        }
        return (bits == 64 ? "x" : "w") + String(index)
    }

    private func imm(_ value: Int64) -> String {
        value < 0 ? String(format: "#-0x%llX", UInt64(-value)) : String(format: "#0x%llX", UInt64(value))
    }

    private func dec(_ value: UInt64) -> String { "#\(value)" }

    private func addr(_ value: UInt64) -> String { String(format: "0x%llx", value) }

    /// Small immediates read better in decimal, larger ones in hex.
    private func immAuto(_ value: Int64) -> String {
        if value < 0 { return String(format: "#-0x%llX", UInt64(-value)) }
        if value <= 63 { return "#\(value)" }
        return String(format: "#0x%llX", UInt64(value))
    }

    // MARK: Entry point

    public func disassemble(word: UInt32, pc: UInt64) -> String {
        if let s = disassembleBranchSystem(word: word, pc: pc) { return s }
        if let s = disassembleDataProcessingImmediate(word: word, pc: pc) { return s }
        if let s = disassembleLoadStore(word: word, pc: pc) { return s }
        if let s = disassembleDataProcessingRegister(word: word, pc: pc) { return s }
        return String(format: ".word 0x%08X", word)
    }

    // MARK: Branches & system

    private func disassembleBranchSystem(word: UInt32, pc: UInt64) -> String? {
        if (word & 0x7C00_0000) == 0x1400_0000 {
            let link = (word >> 31) & 1 == 1
            let off = signExtend(UInt64(word & 0x03FF_FFFF), from: 26) << 2
            return (link ? "bl " : "b ") + addr(pc &+ UInt64(bitPattern: off))
        }
        if (word & 0xFF00_0010) == 0x5400_0000 {
            let off = signExtend(UInt64((word >> 5) & 0x7FFFF), from: 19) << 2
            return "b.\(Self.condNames[Int(word & 0xF)]) " + addr(pc &+ UInt64(bitPattern: off))
        }
        if (word & 0x7E00_0000) == 0x3400_0000 {
            let bits = (word >> 31) & 1 == 1 ? 64 : 32
            let nz = (word >> 24) & 1 == 1
            let off = signExtend(UInt64((word >> 5) & 0x7FFFF), from: 19) << 2
            return "\(nz ? "cbnz" : "cbz") \(reg(Int(word & 0x1F), bits)), " + addr(pc &+ UInt64(bitPattern: off))
        }
        if (word & 0x7E00_0000) == 0x3600_0000 {
            let nz = (word >> 24) & 1 == 1
            let bit = Int(((word >> 31) & 1) << 5 | ((word >> 19) & 0x1F))
            let off = signExtend(UInt64((word >> 5) & 0x3FFF), from: 14) << 2
            return "\(nz ? "tbnz" : "tbz") \(reg(Int(word & 0x1F), 64)), #\(bit), " + addr(pc &+ UInt64(bitPattern: off))
        }
        if (word & 0xFE00_0000) == 0xD600_0000 {
            let opc = (word >> 21) & 0xF
            let rn = Int((word >> 5) & 0x1F)
            switch opc {
            case 0: return "br \(reg(rn, 64))"
            case 1: return "blr \(reg(rn, 64))"
            case 2: return rn == 30 ? "ret" : "ret \(reg(rn, 64))"
            default: return nil
            }
        }
        if (word & 0xFF00_0000) == 0xD400_0000 {
            let opc = (word >> 21) & 7
            let imm16 = (word >> 5) & 0xFFFF
            switch opc {
            case 0: return imm16 == 0 ? "svc #0" : "svc #\(imm16)"
            case 1: return "brk #\(imm16)"
            case 2: return "hlt #\(imm16)"
            default: return "dcps #\(imm16)"
            }
        }
        if (word & 0xFFFF_F01F) == 0xD503_201F {
            let hint = (word >> 5) & 0x7F
            switch hint {
            case 0: return "nop"
            case 1: return "yield"
            case 2: return "wfe"
            case 3: return "wfi"
            case 4: return "sev"
            case 5: return "sevl"
            default: return "hint #\(hint)"
            }
        }
        if (word & 0xFFC0_0000) == 0xD500_0000 {
            let isRead = (word >> 21) & 1 == 1
            let rt = Int(word & 0x1F)
            if (word & 0xFFFF_F000) == 0xD53B_4000 || (word & 0xFFFF_F000) == 0xD51B_4000 {
                return isRead ? "mrs \(reg(rt, 64)), nzcv" : "msr nzcv, \(reg(rt, 64))"
            }
            if (word & 0xFFFF_FFE0) == 0xD53B_D040 { return "mrs \(reg(rt, 64)), tpidr_el0" }
            if (word & 0xFFFF_FFE0) == 0xD51B_D040 { return "msr tpidr_el0, \(reg(rt, 64))" }
            return String(format: "sys 0x%08X", word)
        }
        return nil
    }

    // MARK: Data processing — immediate

    private func disassembleDataProcessingImmediate(word: UInt32, pc: UInt64) -> String? {
        // Add/sub immediate
        if (word & 0x1F80_0000) == 0x1100_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let s = (word >> 29) & 1
            let shift = (word >> 22) & 3
            let imm12 = UInt64((word >> 10) & 0xFFF)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let immText = shift == 1 ? String(format: "#0x%llX", imm12 << 12) : "#\(imm12)"
            if s == 1 && rd == 31 {
                return "\(op == 1 ? "cmp" : "cmn") \(reg(rn, bits, sp: true)), \(immText)"
            }
            if s == 0 && rn == 31 && op == 0 && rd == 31 { return "mov sp, \(immText)" }
            let name = (op == 0 ? "add" : "sub") + (s == 1 ? "s" : "")
            return "\(name) \(reg(rd, bits, sp: s == 0)), \(reg(rn, bits, sp: true)), \(immText)"
        }

        // Move wide
        if (word & 0x1F80_0000) == 0x1280_0000 {
            let sf = (word >> 31) & 1
            let opc = (word >> 29) & 3
            let hw = Int((word >> 21) & 3)
            let imm16 = UInt64((word >> 5) & 0xFFFF)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let name = opc == 0 ? "movn" : (opc == 2 ? "movz" : "movk")
            let shiftText = hw == 0 ? "" : ", lsl #\(hw * 16)"
            let immText = imm16 <= 63 ? "#\(imm16)" : "#0x\(String(imm16, radix: 16))"
            return "\(name) \(reg(rd, bits)), \(immText)\(shiftText)"
        }

        // Bitfield
        if (word & 0x1F80_0000) == 0x1300_0000 {
            let sf = (word >> 31) & 1
            let opc = (word >> 29) & 3
            let immr = Int((word >> 16) & 0x3F)
            let imms = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            return disassembleBitfield(word: word, bits: bits, opc: opc, immr: immr, imms: imms,
                                       rn: rn, rd: rd)
        }

        // Extract
        if (word & 0x1FA0_0000) == 0x1380_0000 {
            let bits = (word >> 31) & 1 == 1 ? 64 : 32
            let rm = Int((word >> 16) & 0x1F)
            let imms = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            return "extr \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits)), #\(imms)"
        }

        // Logical immediate
        if (word & 0x1F80_0000) == 0x1200_0000 {
            let sf = (word >> 31) & 1
            let opc = (word >> 29) & 3
            let n = (word >> 22) & 1
            let immr = Int((word >> 16) & 0x3F)
            let imms = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let name = ["and", "orr", "eor", "ands"][Int(opc)]
            guard let value = CPU.decodeLogicalImmediate(n: n, immr: immr, imms: imms, bits: bits) else {
                return "\(name) \(reg(rd, bits)), \(reg(rn, bits)), #<bad-bitmask>"
            }
            let immText = bits == 64 ? hex64(value) : hex32(UInt32(truncatingIfNeeded: value))
            if (opc == 1 || opc == 2) && rn == 31 {
                return "mov \(reg(rd, bits)), \(immText)"
            }
            let rdText = reg(rd, bits, sp: opc != 3)
            return "\(name) \(rdText), \(reg(rn, bits)), \(immText)"
        }

        // ADR / ADRP
        if (word & 0x1F00_0000) == 0x1000_0000 {
            let op = (word >> 31) & 1
            let immlo = UInt64((word >> 29) & 3)
            let immhi = UInt64((word >> 5) & 0x7FFFF)
            let rd = Int(word & 0x1F)
            let imm = signExtend((immhi << 2) | immlo, from: 21)
            if op == 1 {
                let target = (pc & ~UInt64(0xFFF)) &+ UInt64(bitPattern: imm << 12)
                return "adrp \(reg(rd, 64)), \(addr(target))"
            }
            return "adr \(reg(rd, 64)), \(addr(pc &+ UInt64(bitPattern: imm)))"
        }
        return nil
    }

    private func disassembleBitfield(word: UInt32, bits: Int, opc: UInt32, immr: Int, imms: Int,
                                     rn: Int, rd: Int) -> String {
        let rdR = reg(rd, bits)
        let rnR = reg(rn, bits)
        switch opc {
        case 0: // SBFM
            if imms == bits - 1 {
                if immr == 0 { return "mov \(rdR), \(rnR)" }
                return "asr \(rdR), \(rnR), #\(immr)"
            }
            if immr == 0 {
                switch imms {
                case 7: return "sxtb \(rdR), \(reg(rn, 32))"
                case 15: return "sxth \(rdR), \(reg(rn, 32))"
                case 31 where bits == 64: return "sxtw \(rdR), \(reg(rn, 32))"
                default: break
                }
            }
            return "sbfm \(rdR), \(rnR), #\(immr), #\(imms)"
        case 1: // BFM
            if immr == 0 && imms == bits - 1 { return "bfm \(rdR), \(rnR), #0, #\(imms)" }
            if imms >= immr { return "bfi \(rdR), \(rnR), #\(bits - imms), #\(imms - immr + 1)" }
            return "bfxil \(rdR), \(rnR), #\(immr), #\(imms + 1)"
        case 2: // UBFM
            if imms == bits - 1 {
                if immr == 0 { return "mov \(rdR), \(rnR)" }
                return "lsr \(rdR), \(rnR), #\(immr)"
            }
            if immr == 0 {
                switch imms {
                case 7: return "uxtb \(rdR), \(reg(rn, 32))"
                case 15: return "uxth \(rdR), \(reg(rn, 32))"
                default: break
                }
            }
            if immr == imms + 1 && imms < bits - 1 {
                // LSL #shift encoded as UBFM (immr = imms + 1, shift = bits - immr).
                return "lsl \(rdR), \(rnR), #\(bits - immr)"
            }
            if imms >= immr { return "ubfx \(rdR), \(rnR), #\(immr), #\(imms - immr + 1)" }
            return "ubfm \(rdR), \(rnR), #\(immr), #\(imms)"
        default:
            return "bfm \(rdR), \(rnR), #\(immr), #\(imms)"
        }
    }

    // MARK: Data processing — register

    private func disassembleDataProcessingRegister(word: UInt32, pc: UInt64) -> String? {
        // Logical shifted register
        if (word & 0x1F80_0000) == 0x0A00_0000 {
            let sf = (word >> 31) & 1
            let opc = (word >> 29) & 3
            let shift = (word >> 22) & 3
            let n = (word >> 21) & 1
            let rm = Int((word >> 16) & 0x1F)
            let imm6 = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let name: String
            if n == 1 {
                name = ["bic", "orn", "eon", "bics"][Int(opc)]
            } else {
                name = ["and", "orr", "eor", "ands"][Int(opc)]
            }
            if opc == 1 && n == 0 && rn == 31 && imm6 == 0 {
                return "mov \(reg(rd, bits)), \(reg(rm, bits))"
            }
            if opc == 3 && rd == 31 && imm6 == 0 && n == 0 {
                return "tst \(reg(rn, bits)), \(reg(rm, bits))"
            }
            let shiftText = imm6 == 0 ? "" : ", \(Self.shiftNames[Int(shift)]) #\(imm6)"
            return "\(name) \(reg(rd, bits, sp: opc != 3)), \(reg(rn, bits)), \(reg(rm, bits))\(shiftText)"
        }

        // Add/sub shifted register
        if (word & 0x1F20_0000) == 0x0B00_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let s = (word >> 29) & 1
            let shift = (word >> 22) & 3
            let rm = Int((word >> 16) & 0x1F)
            let imm6 = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let shiftText = imm6 == 0 ? "" : ", \(Self.shiftNames[Int(shift)]) #\(imm6)"
            if s == 1 && rd == 31 {
                return "\(op == 1 ? "cmp" : "cmn") \(reg(rn, bits)), \(reg(rm, bits))\(shiftText)"
            }
            if op == 1 && s == 0 && rn == 31 {
                return "neg \(reg(rd, bits)), \(reg(rm, bits))\(shiftText)"
            }
            let name = (op == 0 ? "add" : "sub") + (s == 1 ? "s" : "")
            return "\(name) \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits))\(shiftText)"
        }

        // Add/sub extended register
        if (word & 0x1FE0_0000) == 0x0B20_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let s = (word >> 29) & 1
            let rm = Int((word >> 16) & 0x1F)
            let option = (word >> 13) & 7
            let imm3 = Int((word >> 10) & 7)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let ext = Self.extendNames[Int(option)]
            let operand = imm3 == 0 ? "\(reg(rm, bits)), \(ext)" : "\(reg(rm, bits)), \(ext) #\(imm3)"
            if s == 1 && rd == 31 {
                return "\(op == 1 ? "cmp" : "cmn") \(reg(rn, bits, sp: true)), \(operand)"
            }
            let name = (op == 0 ? "add" : "sub") + (s == 1 ? "s" : "")
            return "\(name) \(reg(rd, bits, sp: s == 0)), \(reg(rn, bits, sp: true)), \(operand)"
        }

        // Add/sub with carry
        if (word & 0x1FE0_0C00) == 0x1A00_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let s = (word >> 29) & 1
            let rm = Int((word >> 16) & 0x1F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let name = (op == 0 ? "adc" : "sbc") + (s == 1 ? "s" : "")
            return "\(name) \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits))"
        }

        // Conditional compare
        if (word & 0x1FE0_0400) == 0x1A40_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let isImm = (word >> 11) & 1 == 1
            let rmImm = Int((word >> 16) & 0x1F)
            let cond = Int((word >> 12) & 0xF)
            let rn = Int((word >> 5) & 0x1F)
            let nzcv = word & 0xF
            let bits = sf == 1 ? 64 : 32
            let second = isImm ? "#\(rmImm)" : reg(rmImm, bits)
            return "\(op == 0 ? "ccmn" : "ccmp") \(reg(rn, bits)), \(second), #\(nzcv), \(Self.condNames[cond])"
        }

        // Conditional select
        if (word & 0x1FE0_0000) == 0x1A80_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let rm = Int((word >> 16) & 0x1F)
            let cond = Int((word >> 12) & 0xF)
            let op2 = (word >> 10) & 3
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let c = Self.condNames[cond]
            if op == 0 && op2 == 1 && rm == 31 && rn == 31 { return "cset \(reg(rd, bits)), \(Self.condNames[cond ^ 1])" }
            if op == 1 && op2 == 0 && rm == 31 && rn == 31 { return "csetm \(reg(rd, bits)), \(Self.condNames[cond ^ 1])" }
            let name: String
            if op == 0 && op2 == 0 { name = "csel" }
            else if op == 0 && op2 == 1 { name = "csinc" }
            else if op == 1 && op2 == 0 { name = "csinv" }
            else { name = "csneg" }
            return "\(name) \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits)), \(c)"
        }

        // Data-processing (2 source)
        if (word & 0x5FE0_0000) == 0x1AC0_0000 {
            let sf = (word >> 31) & 1
            let rm = Int((word >> 16) & 0x1F)
            let opcode = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let names: [Int: String] = [2: "udiv", 3: "sdiv", 8: "lsl", 9: "lsr", 10: "asr", 11: "ror"]
            guard let name = names[opcode] else { return nil }
            return "\(name) \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits))"
        }

        // Data-processing (1 source)
        if (word & 0x5FE0_0000) == 0x5AC0_0000 {
            let sf = (word >> 31) & 1
            let opcode = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let names: [Int: String] = [1: "rbit", 2: "rev16", 3: sf == 1 ? "rev32" : "rev", 4: "clz", 5: "cls"]
            guard let name = names[opcode] else { return nil }
            return "\(name) \(reg(rd, bits)), \(reg(rn, bits))"
        }

        // Data-processing (3 source)
        if (word & 0x1F00_0000) == 0x1B00_0000 {
            let sf = (word >> 31) & 1
            let op31 = (word >> 21) & 7
            let rm = Int((word >> 16) & 0x1F)
            let o0 = (word >> 15) & 1
            let ra = Int((word >> 10) & 0x1F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            switch (op31, o0) {
            case (0, 0):
                if ra == 31 { return "mul \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits))" }
                return "madd \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits)), \(reg(ra, bits))"
            case (0, 1):
                if ra == 31 { return "mneg \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits))" }
                return "msub \(reg(rd, bits)), \(reg(rn, bits)), \(reg(rm, bits)), \(reg(ra, bits))"
            case (1, 0): return "smaddl \(reg(rd, 64)), \(reg(rn, 32)), \(reg(rm, 32)), \(reg(ra, 64))"
            case (1, 1): return "smsubl \(reg(rd, 64)), \(reg(rn, 32)), \(reg(rm, 32)), \(reg(ra, 64))"
            case (2, 0): return "smulh \(reg(rd, 64)), \(reg(rn, 64)), \(reg(rm, 64))"
            case (5, 0): return "umaddl \(reg(rd, 64)), \(reg(rn, 32)), \(reg(rm, 32)), \(reg(ra, 64))"
            case (5, 1): return "umsubl \(reg(rd, 64)), \(reg(rn, 32)), \(reg(rm, 32)), \(reg(ra, 64))"
            case (6, 0): return "umulh \(reg(rd, 64)), \(reg(rn, 64)), \(reg(rm, 64))"
            default: return nil
            }
        }
        return nil
    }

    // MARK: Loads & stores

    private func disassembleLoadStore(word: UInt32, pc: UInt64) -> String? {
        // Pairs
        if (word & 0x3A00_0000) == 0x2800_0000 && (word >> 26) & 1 == 0 {
            let opc = (word >> 30) & 3
            let load = (word >> 22) & 1 == 1
            let rt2 = Int((word >> 10) & 0x1F)
            let rn = Int((word >> 5) & 0x1F)
            let rt = Int(word & 0x1F)
            let imm7 = signExtend(UInt64((word >> 15) & 0x7F), from: 7)
            let mode = (word >> 23) & 3
            let is64 = opc == 2
            let scale: Int64 = is64 ? 8 : 4
            let offset = imm7 * scale
            let bits = is64 ? 64 : 32
            let name: String
            if opc == 1 {
                guard load else { return nil }
                name = "ldpsw"
            } else if opc == 0 || opc == 2 {
                name = load ? (mode == 0 ? "ldnp" : "ldp") : (mode == 0 ? "stnp" : "stp")
            } else {
                return nil
            }
            let base = reg(rn, 64, sp: true)
            let addr: String
            switch mode {
            case 1: addr = "[\(base)], \(imm(offset))"
            case 3: addr = "[\(base), \(imm(offset))]!"
            default: addr = offset == 0 ? "[\(base)]" : "[\(base), \(imm(offset))]"
            }
            let rtBits = opc == 1 ? 64 : bits
            return "\(name) \(reg(rt, rtBits)), \(reg(rt2, rtBits)), \(addr)"
        }

        // Literal
        if (word & 0x3B00_0000) == 0x1800_0000 {
            let opc = (word >> 30) & 3
            let imm19 = signExtend(UInt64((word >> 5) & 0x7FFFF), from: 19) << 2
            let rt = Int(word & 0x1F)
            let target = addr(pc &+ UInt64(bitPattern: imm19))
            switch opc {
            case 0: return "ldr \(reg(rt, 32)), \(target)"
            case 1: return "ldr \(reg(rt, 64)), \(target)"
            case 2: return "ldrsw \(reg(rt, 64)), \(target)"
            default: return "prfm \(target)"
            }
        }

        guard (word & 0x3B00_0000) == 0x3800_0000 || (word & 0x3B00_0000) == 0x3900_0000 else {
            return nil
        }
        let size = (word >> 30) & 3
        let opc = (word >> 22) & 3
        let rt = Int(word & 0x1F)
        let rn = Int((word >> 5) & 0x1F)
        let memBits = 8 * (1 << Int(size))

        let name: String
        var destBits = memBits
        switch (size, opc) {
        case (_, 0): name = size == 0 ? "strb" : (size == 1 ? "strh" : (size == 2 ? "str" : "str"))
        case (_, 1): name = size == 0 ? "ldrb" : (size == 1 ? "ldrh" : "ldr")
        case (0, 2): name = "ldrsb"; destBits = 64
        case (1, 2): name = "ldrsh"; destBits = 64
        case (2, 2): name = "ldrsw"; destBits = 64
        case (0, 3): name = "ldrsb"; destBits = 32
        case (1, 3): name = "ldrsh"; destBits = 32
        case (3, 2): return "prfm"
        default: return nil
        }
        let rtReg = reg(rt, opc == 0 ? memBits : destBits)
        let rnReg = reg(rn, 64, sp: true)

        // Unsigned immediate
        if (word & 0x3B00_0000) == 0x3900_0000 {
            let offset = Int64(UInt64((word >> 10) & 0xFFF) << UInt64(size))
            return offset == 0 ? "\(name) \(rtReg), [\(rnReg)]" : "\(name) \(rtReg), [\(rnReg), \(imm(offset))]"
        }

        let imm9 = signExtend(UInt64((word >> 12) & 0x1FF), from: 9)
        let modeBits = (word >> 10) & 3
        let unscaled: String
        if size == 0 { unscaled = opc == 0 ? "sturb" : (opc == 1 ? "ldurb" : "ldursb") }
        else if size == 1 { unscaled = opc == 0 ? "sturh" : (opc == 1 ? "ldurh" : "ldursh") }
        else if size == 2 { unscaled = opc == 0 ? "stur" : (opc == 1 ? "ldur" : "ldursw") }
        else { unscaled = opc == 0 ? "stur" : "ldur" }

        switch modeBits {
        case 0:
            return imm9 == 0 ? "\(unscaled) \(rtReg), [\(rnReg)]" : "\(unscaled) \(rtReg), [\(rnReg), \(imm(imm9))]"
        case 1:
            return "\(name) \(rtReg), [\(rnReg)], \(imm(imm9))"
        case 3:
            return "\(name) \(rtReg), [\(rnReg), \(imm(imm9))]!"
        default:
            if (word >> 21) & 1 == 1 {
                let rm = Int((word >> 16) & 0x1F)
                let option = Int((word >> 13) & 7)
                let s = (word >> 12) & 1
                let regBits = option >= 2 ? 32 : 64
                let shift = s == 1 ? " #\(size)" : ""
                return "\(name) \(rtReg), [\(rnReg), \(reg(rm, regBits)), \(Self.extendNames[option])\(shift)]"
            }
            return nil
        }
    }
}
