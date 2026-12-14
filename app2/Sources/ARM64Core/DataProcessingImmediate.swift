import Foundation

// MARK: - Data Processing — Immediate

extension CPU {
    func decodeDataProcessingImmediate(_ word: UInt32, pc: UInt64) throws -> Bool {
        // --- Add/subtract (immediate): 100xxx with bit 26 clear ---
        if (word & 0x1F80_0000) == 0x1100_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1        // 0 ADD, 1 SUB
            let s = (word >> 29) & 1
            let shift = (word >> 22) & 3     // 0 LSL #0, 1 LSL #12
            let imm12 = UInt64((word >> 10) & 0xFFF)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let mask = maskForBits(bits)
            guard shift == 0 || shift == 1 else { throw ExecutionError.illegalInstruction(word, pc: pc) }
            let imm = shift == 1 ? imm12 << 12 : imm12
            let operand = regs.readX(rn, spAllowed: true) & mask
            let flags: (result: UInt64, n: Bool, z: Bool, c: Bool, v: Bool)
            if op == 0 {
                flags = addWithCarry(operand, imm, carryIn: 0, bits: bits)
            } else {
                flags = addWithCarry(operand, (~imm) & mask, carryIn: 1, bits: bits)
            }
            if s == 1 {
                setNZCV(flags)
                writeResult(flags.result, index: rd, isSP: false, bits: bits)
            } else {
                writeResult(flags.result, index: rd, isSP: true, bits: bits)
            }
            return true
        }

        // --- Move wide (immediate): MOVN / MOVZ / MOVK ---
        if (word & 0x1F80_0000) == 0x1280_0000 {
            let sf = (word >> 31) & 1
            let opc = (word >> 29) & 3
            let hw = Int((word >> 21) & 3)
            let imm16 = UInt64((word >> 5) & 0xFFFF)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let pos = UInt64(hw * 16)
            if bits == 32 && pos >= 32 { throw ExecutionError.illegalInstruction(word, pc: pc) }
            let mask = maskForBits(bits)
            let value: UInt64
            switch opc {
            case 0: // MOVN
                value = ~(imm16 << pos) & mask
            case 2: // MOVZ
                value = (imm16 << pos) & mask
            case 3: // MOVK
                let old = regs.readX(rd) & mask
                value = (old & ~(UInt64(0xFFFF) << pos)) | (imm16 << pos)
            default:
                throw ExecutionError.illegalInstruction(word, pc: pc)
            }
            writeResult(value, index: rd, isSP: false, bits: bits)
            return true
        }

        // --- Bitfield: SBFM / BFM / UBFM ---
        if (word & 0x1F80_0000) == 0x1300_0000 {
            let sf = (word >> 31) & 1
            let opc = (word >> 29) & 3
            let immr = Int((word >> 16) & 0x3F)
            let imms = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            guard immr < bits, imms < bits else { throw ExecutionError.illegalInstruction(word, pc: pc) }
            let mask = maskForBits(bits)
            let src = regs.readX(rn) & mask
            let widthMask = (imms == 63) ? UInt64.max : ((UInt64(1) << UInt64(imms + 1)) &- 1)
            let r = UInt64(immr)
            let rotated: UInt64
            if r == 0 {
                rotated = src
            } else {
                rotated = ((src >> r) | (src << (UInt64(bits) - r))) & mask
            }
            let result: UInt64
            switch opc {
            case 0: // SBFM
                let signBit = (rotated >> UInt64(imms)) & 1
                let upper = mask & ~widthMask
                result = (rotated & widthMask) | (signBit == 1 ? upper : 0)
            case 1: // BFM
                let dst = regs.readX(rd) & mask
                result = (dst & ~widthMask) | (rotated & widthMask)
            case 2: // UBFM
                result = rotated & widthMask
            default:
                throw ExecutionError.illegalInstruction(word, pc: pc)
            }
            writeResult(result & mask, index: rd, isSP: false, bits: bits)
            return true
        }

        // --- Extract: EXTR ---
        if (word & 0x1FA0_0000) == 0x1380_0000 {
            let sf = (word >> 31) & 1
            let rm = Int((word >> 16) & 0x1F)
            let imms = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            guard imms < bits else { throw ExecutionError.illegalInstruction(word, pc: pc) }
            let mask = maskForBits(bits)
            let lo = regs.readX(rn) & mask
            let hi = regs.readX(rm) & mask
            let result: UInt64
            if imms == 0 {
                result = lo
            } else {
                let lsb = UInt64(imms)
                result = ((lo >> lsb) | (hi << (UInt64(bits) - lsb))) & mask
            }
            writeResult(result, index: rd, isSP: false, bits: bits)
            return true
        }

        // --- Logical (immediate): AND / ORR / EOR / ANDS bitmask ---
        if (word & 0x1F80_0000) == 0x1200_0000 {
            let sf = (word >> 31) & 1
            let opc = (word >> 29) & 3
            let n = (word >> 22) & 1
            let immr = Int((word >> 16) & 0x3F)
            let imms = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            guard let imm = Self.decodeLogicalImmediate(n: n, immr: immr, imms: imms, bits: bits) else {
                throw ExecutionError.illegalInstruction(word, pc: pc)
            }
            let operand = regs.readX(rn) & maskForBits(bits)
            let result: UInt64
            var setFlags = false
            switch opc {
            case 0: result = operand & imm
            case 1: result = operand | imm
            case 2: result = operand ^ imm
            case 3: result = operand & imm; setFlags = true
            default: throw ExecutionError.illegalInstruction(word, pc: pc)
            }
            if setFlags {
                regs.n = (result >> UInt64(bits - 1)) & 1 == 1
                regs.z = result == 0
                regs.c = false
                regs.v = false
            }
            writeResult(result, index: rd, isSP: opc != 3, bits: bits)
            return true
        }

        // --- PC-relative addressing: ADR / ADRP ---
        if (word & 0x1F00_0000) == 0x1000_0000 {
            let op = (word >> 31) & 1
            let immlo = UInt64((word >> 29) & 3)
            let immhi = UInt64((word >> 5) & 0x7FFFF)
            let rd = Int(word & 0x1F)
            let imm = signExtend((immhi << 2) | immlo, from: 21)
            if op == 1 {
                let base = pc & ~UInt64(0xFFF)
                regs.writeX(rd, base &+ UInt64(bitPattern: imm << 12))
            } else {
                regs.writeX(rd, pc &+ UInt64(bitPattern: imm))
            }
            return true
        }

        return false
    }
}
