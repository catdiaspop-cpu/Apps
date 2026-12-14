import Foundation

// MARK: - Data Processing — Register

extension CPU {
    func decodeDataProcessingRegister(_ word: UInt32, pc: UInt64) throws -> Bool {
        // ---- Logical (shifted register): AND / BIC / ORR / ORN / EOR / EON / ANDS / BICS
        // Encoding: sf 0 0 01010 shift(2) N(1) Rm(5) imm6(6) Rn(5) Rd(5)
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
            let mask = maskForBits(bits)
            if bits == 32 && imm6 >= 32 { throw ExecutionError.illegalInstruction(word, pc: pc) }
            let shifted = Self.shiftValue(regs.readX(rm) & mask, type: shift, amount: imm6, bits: bits)
            let operand2 = n == 1 ? (~shifted) & mask : shifted
            let op1 = regs.readX(rn) & mask
            let result: UInt64
            switch opc {
            case 0: result = op1 & operand2
            case 1: result = op1 | operand2
            case 2: result = op1 ^ operand2
            case 3: result = op1 & operand2
            default: throw ExecutionError.illegalInstruction(word, pc: pc)
            }
            if opc == 3 {
                regs.n = (result >> UInt64(bits - 1)) & 1 == 1
                regs.z = result == 0
                regs.c = false
                regs.v = false
            }
            writeResult(result, index: rd, isSP: opc != 3, bits: bits)
            return true
        }

        // ---- Bitfield group is handled in the immediate decoder.
        if (word & 0x1F80_0000) == 0x1300_0000 { return false }

        // ---- Add/subtract (shifted register): ADD / SUB / ADDS / SUBS
        // sf op(1) S(1) 01011 shift(2) 0 Rm(5) imm6(6) Rn(5) Rd(5)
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
            let mask = maskForBits(bits)
            if bits == 32 && imm6 >= 32 { throw ExecutionError.illegalInstruction(word, pc: pc) }
            let operand1 = regs.readX(rn) & mask
            let operand2 = Self.shiftValue(regs.readX(rm) & mask, type: shift, amount: imm6, bits: bits)
            let flags = op == 0
                ? addWithCarry(operand1, operand2, carryIn: 0, bits: bits)
                : addWithCarry(operand1, (~operand2) & mask, carryIn: 1, bits: bits)
            if s == 1 { setNZCV(flags) }
            writeResult(flags.result, index: rd, isSP: false, bits: bits)
            return true
        }

        // ---- Add/subtract (extended register): ADD / SUB / ADDS / SUBS
        // sf op S 01011 opt(2) 1 Rm(5) option(3) imm3(3) Rn(5) Rd(5)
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
            let mask = maskForBits(bits)
            if imm3 > 4 { throw ExecutionError.illegalInstruction(word, pc: pc) }
            let operand1 = regs.readX(rn, spAllowed: true) & mask
            let operand2 = extendRegister(regs.readX(rm), option: option, shift: imm3, bits: bits)
            let flags = op == 0
                ? addWithCarry(operand1, operand2, carryIn: 0, bits: bits)
                : addWithCarry(operand1, (~operand2) & mask, carryIn: 1, bits: bits)
            if s == 1 {
                setNZCV(flags)
                writeResult(flags.result, index: rd, isSP: false, bits: bits)
            } else {
                writeResult(flags.result, index: rd, isSP: true, bits: bits)
            }
            return true
        }

        // ---- Add/subtract with carry: ADC / ADCS / SBC / SBCS
        // sf op S 11010000 Rm 000000 Rn Rd
        if (word & 0x1FE0_0C00) == 0x1A00_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let s = (word >> 29) & 1
            let rm = Int((word >> 16) & 0x1F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let mask = maskForBits(bits)
            let operand1 = regs.readX(rn) & mask
            let operand2raw = regs.readX(rm) & mask
            let carry = regs.c ? UInt64(1) : 0
            let flags: (result: UInt64, n: Bool, z: Bool, c: Bool, v: Bool)
            if op == 0 {
                flags = addWithCarry(operand1, operand2raw, carryIn: carry, bits: bits)
            } else {
                flags = addWithCarry(operand1, (~operand2raw) & mask, carryIn: carry, bits: bits)
            }
            if s == 1 { setNZCV(flags) }
            writeResult(flags.result, index: rd, isSP: false, bits: bits)
            return true
        }

        // ---- Conditional compare: CCMN / CCMP (register & immediate)
        // sf op S 11010010 Rm/imm5 cond(4) 0 Rn 0 nzcv(4)
        if (word & 0x1FE0_0400) == 0x1A40_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1        // 0 CCMN, 1 CCMP
            let isImmediate = (word >> 11) & 1 == 1
            let rmImm = Int((word >> 16) & 0x1F)
            let cond = Int((word >> 12) & 0xF)
            let rn = Int((word >> 5) & 0x1F)
            let nzcv = UInt8(word & 0xF)
            let bits = sf == 1 ? 64 : 32
            let mask = maskForBits(bits)
            if regs.conditionPasses(cond) {
                let operand1 = regs.readX(rn) & mask
                let operand2: UInt64 = isImmediate ? UInt64(rmImm) : (regs.readX(rmImm) & mask)
                let flags: (result: UInt64, n: Bool, z: Bool, c: Bool, v: Bool)
                if op == 0 {
                    flags = addWithCarry(operand1, operand2, carryIn: 0, bits: bits)
                } else {
                    flags = addWithCarry(operand1, (~operand2) & mask, carryIn: 1, bits: bits)
                }
                setNZCV(flags)
            } else {
                regs.nzcv = nzcv
            }
            return true
        }

        // ---- Conditional select: CSEL / CSINC / CSINV / CSNEG
        // sf op 0 11010100 Rm cond(4) op2(2) Rn Rd
        if (word & 0x1FE0_0000) == 0x1A80_0000 {
            let sf = (word >> 31) & 1
            let op = (word >> 30) & 1
            let rm = Int((word >> 16) & 0x1F)
            let cond = Int((word >> 12) & 0xF)
            let op2 = (word >> 10) & 3
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let mask = maskForBits(bits)
            let result: UInt64
            if regs.conditionPasses(cond) {
                result = regs.readX(rn) & mask
            } else {
                let base = regs.readX(rm) & mask
                if op == 0 && op2 == 0 {
                    result = base                       // CSEL
                } else if op == 0 && op2 == 1 {
                    result = (base &+ 1) & mask         // CSINC
                } else if op == 1 && op2 == 0 {
                    result = (~base) & mask             // CSINV
                } else {
                    result = (~base &+ 1) & mask        // CSNEG
                }
            }
            writeResult(result, index: rd, isSP: false, bits: bits)
            return true
        }

        // ---- Data-processing (2 source): UDIV, SDIV, LSLV, LSRV, ASRV, RORV
        // sf 0 0 11010110 Rm opcode(6) Rn Rd
        if (word & 0x5FE0_0000) == 0x1AC0_0000 {
            let sf = (word >> 31) & 1
            let rm = Int((word >> 16) & 0x1F)
            let opcode = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let mask = maskForBits(bits)
            let a = regs.readX(rn) & mask
            let b = regs.readX(rm) & mask
            let shiftAmount = Int(b & UInt64(bits - 1))
            let result: UInt64
            switch opcode {
            case 2: // UDIV
                if b == 0 {
                    result = 0
                } else if bits == 32 && a == 0x8000_0000 && b == 0xFFFF_FFFF {
                    result = 0x8000_0000
                } else {
                    result = a / b
                }
            case 3: // SDIV
                if b == 0 {
                    result = 0
                } else if a == (UInt64(1) << UInt64(bits - 1)) && b == mask {
                    result = a // INT_MIN / -1 wraps to INT_MIN
                } else {
                    let sa = bits == 64 ? Int64(bitPattern: a) : Int64(Int32(truncatingIfNeeded: a))
                    let sb = bits == 64 ? Int64(bitPattern: b) : Int64(Int32(truncatingIfNeeded: b))
                    result = UInt64(bitPattern: sa / sb) & mask
                }
            case 8: // LSLV
                result = Self.shiftValue(a, type: 0, amount: shiftAmount, bits: bits)
            case 9: // LSRV
                result = Self.shiftValue(a, type: 1, amount: shiftAmount, bits: bits)
            case 10: // ASRV
                result = Self.shiftValue(a, type: 2, amount: shiftAmount, bits: bits)
            case 11: // RORV
                result = Self.shiftValue(a, type: 3, amount: shiftAmount, bits: bits)
            default:
                return false
            }
            writeResult(result & mask, index: rd, isSP: false, bits: bits)
            return true
        }

        // ---- Data-processing (1 source): RBIT, REV16/32/64, CLZ, CLS
        // sf 1 0 11010110 opcode2(5) opcode(6) Rn Rd   (opcode at bits 15:10)
        if (word & 0x5FE0_0000) == 0x5AC0_0000 {
            let sf = (word >> 31) & 1
            let opcode = Int((word >> 10) & 0x3F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let bits = sf == 1 ? 64 : 32
            let mask = maskForBits(bits)
            let v = regs.readX(rn) & mask
            let result: UInt64
            switch opcode {
            case 1: // RBIT
                var r: UInt64 = 0
                for i in 0..<bits {
                    if (v >> UInt64(i)) & 1 == 1 { r |= UInt64(1) << UInt64(bits - 1 - i) }
                }
                result = r
            case 2: // REV16: reverse bytes inside each halfword
                var r: UInt64 = 0
                var i = 0
                while i < bits {
                    let h = (v >> UInt64(i)) & 0xFFFF
                    r |= UInt64(h >> 8 | (h & 0xFF) << 8) << UInt64(i)
                    i += 16
                }
                result = r
            case 3: // REV (32-bit) / REV32 (64-bit): reverse bytes inside each word
                var r: UInt64 = 0
                var i = 0
                while i < bits {
                    let w = UInt32(truncatingIfNeeded: v >> UInt64(i))
                    r |= UInt64(w.byteSwapped) << UInt64(i)
                    i += 32
                }
                result = r
            case 4: // CLZ
                if v == 0 {
                    result = UInt64(bits)
                } else {
                    // Move the value to the top of a 64-bit word so the host
                    // intrinsic counts leading zeros inside `bits`.
                    let shifted = v << UInt64(64 - bits)
                    result = UInt64(shifted.leadingZeroBitCount)
                }
            case 5: // CLS
                let signBit = (v >> UInt64(bits - 1)) & 1
                let x = signBit == 1 ? (~v) & mask : v
                if x == 0 {
                    result = UInt64(bits - 1)
                } else {
                    let shifted = x << UInt64(64 - bits)
                    result = UInt64(max(shifted.leadingZeroBitCount - 1, 0))
                }
            default:
                return false
            }
            writeResult(result & mask, index: rd, isSP: false, bits: bits)
            return true
        }

        // ---- Data-processing (3 source): MADD / MSUB / SMADDL / SMSUBL / SMULH / UMADDL / UMSUBL / UMULH
        // sf 0 0 11011 op31(3) Rm o0 Ra Rn Rd
        if (word & 0x1F00_0000) == 0x1B00_0000 {
            let sf = (word >> 31) & 1
            let op31 = (word >> 21) & 7
            let rm = Int((word >> 16) & 0x1F)
            let o0 = (word >> 15) & 1
            let ra = Int((word >> 10) & 0x1F)
            let rn = Int((word >> 5) & 0x1F)
            let rd = Int(word & 0x1F)
            let mask = maskForBits(sf == 1 ? 64 : 32)
            let a = regs.readX(rn)
            let b = regs.readX(rm)
            let acc = regs.readX(ra)
            var result: UInt64
            if op31 == 0 {
                let bits = sf == 1 ? 64 : 32
                let m = maskForBits(bits)
                let product = (a & m) &* (b & m)
                result = o0 == 0 ? (acc &+ product) & m : (acc &- product) & m
                writeResult(result, index: rd, isSP: false, bits: bits)
                return true
            }
            switch (op31, o0) {
            case (1, 0): // SMADDL
                let p = Int64(Int32(truncatingIfNeeded: a)) &* Int64(Int32(truncatingIfNeeded: b))
                result = UInt64(bitPattern: p &+ Int64(bitPattern: acc))
            case (1, 1): // SMSUBL
                let p = Int64(Int32(truncatingIfNeeded: a)) &* Int64(Int32(truncatingIfNeeded: b))
                result = UInt64(bitPattern: Int64(bitPattern: acc) &- p)
            case (2, 0): // SMULH
                let p = Int64(bitPattern: a).multipliedFullWidth(by: Int64(bitPattern: b))
                result = UInt64(bitPattern: p.high)
            case (5, 0): // UMADDL
                let p = UInt64(UInt32(truncatingIfNeeded: a)) &* UInt64(UInt32(truncatingIfNeeded: b))
                result = p &+ acc
            case (5, 1): // UMSUBL
                let p = UInt64(UInt32(truncatingIfNeeded: a)) &* UInt64(UInt32(truncatingIfNeeded: b))
                result = acc &- p
            case (6, 0): // UMULH
                let p = a.multipliedFullWidth(by: b)
                result = p.high
            default:
                return false
            }
            _ = mask
            regs.writeX(rd, result)
            return true
        }

        // ---- Data-processing (immediate) MOVZ/MOVN etc. are handled elsewhere; skip.

        return false
    }

    /// Applies LSL/LSR/ASR/ROR to a value of `bits` width.
    @inline(__always)
    static func shiftValue(_ value: UInt64, type: UInt32, amount: Int, bits: Int) -> UInt64 {
        let mask = maskForBits(bits)
        let v = value & mask
        switch type {
        case 0: // LSL
            if amount == 0 { return v }
            return (v << UInt64(amount)) & mask
        case 1: // LSR
            if amount == 0 { return v }
            return v >> UInt64(amount)
        case 2: // ASR
            if amount == 0 { return v }
            let signed: Int64 = bits == 64
                ? Int64(bitPattern: v)
                : Int64(Int32(truncatingIfNeeded: v))
            return UInt64(bitPattern: signed >> Int64(amount)) & mask
        case 3: // ROR
            if amount == 0 { return v }
            return rotateRight(v, by: amount, width: bits)
        default:
            return 0
        }
    }
}
