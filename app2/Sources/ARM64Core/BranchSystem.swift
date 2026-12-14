import Foundation

// MARK: - Branches, Exception Generating and System instructions

extension CPU {
    func decodeBranchSystem(_ word: UInt32, pc: UInt64) throws -> Bool {
        // --- Unconditional branch (immediate): B / BL ---
        if (word & 0x7C00_0000) == 0x1400_0000 {
            let isLink = (word >> 31) & 1 == 1
            let imm26 = UInt64(word & 0x03FF_FFFF)
            let offset = signExtend(imm26, from: 26) << 2
            let target = pc &+ UInt64(bitPattern: offset)
            if isLink { regs.writeX(30, pc &+ 4) }
            regs.pc = target
            return true
        }

        // --- Compare and branch (immediate): CBZ / CBNZ ---
        if (word & 0x7E00_0000) == 0x3400_0000 {
            let sf = (word >> 31) & 1
            let isNZ = (word >> 24) & 1 == 1
            let imm19 = UInt64((word >> 5) & 0x7FFFF)
            let rt = Int(word & 0x1F)
            let value = sf == 1 ? regs.readX(rt) : UInt64(regs.readW(rt))
            let take = isNZ ? value != 0 : value == 0
            if take {
                let offset = signExtend(imm19, from: 19) << 2
                regs.pc = pc &+ UInt64(bitPattern: offset)
            }
            return true
        }

        // --- Test and branch (immediate): TBZ / TBNZ ---
        if (word & 0x7E00_0000) == 0x3600_0000 {
            let isNZ = (word >> 24) & 1 == 1
            let bitPos = Int(((word >> 31) & 1) << 5 | ((word >> 19) & 0x1F))
            let imm14 = UInt64((word >> 5) & 0x3FFF)
            let rt = Int(word & 0x1F)
            let bit = (regs.readX(rt) >> UInt64(bitPos)) & 1
            let take = isNZ ? bit == 1 : bit == 0
            if take {
                let offset = signExtend(imm14, from: 14) << 2
                regs.pc = pc &+ UInt64(bitPattern: offset)
            }
            return true
        }

        // --- Conditional branch (immediate): B.cond ---
        if (word & 0xFF00_0010) == 0x5400_0000 {
            let cond = Int(word & 0xF)
            let imm19 = UInt64((word >> 5) & 0x7FFFF)
            if regs.conditionPasses(cond) {
                let offset = signExtend(imm19, from: 19) << 2
                regs.pc = pc &+ UInt64(bitPattern: offset)
            }
            return true
        }

        // --- Exception generation: SVC / HLT / BRK ---
        if (word & 0xFF00_0000) == 0xD400_0000 {
            let opc = (word >> 21) & 7
            switch opc {
            case 0: // SVC
                try handleSyscall()
            case 1: // BRK
                throw ExecutionError.unsupported("BRK", word: word, pc: pc)
            case 2: // HLT #imm (treated as exit)
                halt(code: Int((word >> 5) & 0xFFFF))
            default:
                throw ExecutionError.unsupported("exception instruction", word: word, pc: pc)
            }
            return true
        }

        // --- System registers: MRS / MSR (the few we model) ---
        if (word & 0xFFC0_0000) == 0xD500_0000 {
            let l = (word >> 21) & 1
            let sysreg = (word >> 5) & 0x7FFF
            let rt = Int(word & 0x1F)
            let isNZCV = (word & 0xFFFF_F000) == 0xD53B_4000 || (word & 0xFFFF_F000) == 0xD51B_4000
            if isNZCV {
                if l == 1 { // MRS x, NZCV
                    regs.writeX(rt, UInt64(regs.nzcv) << 28)
                } else {    // MSR NZCV, x
                    regs.nzcv = UInt8((regs.readX(rt) >> 28) & 0xF)
                }
                return true
            }
            // TPIDR_EL0: op0=11, op1=011, CRn=13, CRm=0, op2=2 → 0xD53BD040/0xD51BD040
            if (word & 0xFFFF_FFE0) == 0xD53B_D040 && l == 1 {
                regs.writeX(rt, system.tpidrEL0); return true
            }
            if (word & 0xFFFF_FFE0) == 0xD51B_D040 && l == 0 {
                system.tpidrEL0 = regs.readX(rt); return true
            }
            _ = sysreg
            if l == 1 { regs.writeX(rt, 0) }
            return true
        }

        // --- Unconditional branch (register): BR / BLR / RET ---
        if (word & 0xFE00_0000) == 0xD600_0000 {
            let opc = (word >> 21) & 0xF
            let rn = Int((word >> 5) & 0x1F)
            let target = regs.readX(rn)
            switch opc {
            case 0: // BR
                regs.pc = target
            case 1: // BLR
                let link = pc &+ 4
                regs.writeX(30, link)
                regs.pc = target
            case 2: // RET
                regs.pc = target
            default:
                return false
            }
            return true
        }

        // --- Hints: NOP, YIELD, WFE, WFI... (all act as NOP here) ---
        if (word & 0xFFFF_F01F) == 0xD503_201F {
            let hint = (word >> 5) & 0x7F
            if hint == 2 { // WFE/WFI-ish: treat as NOP for now
                return true
            }
            return true
        }

        return false
    }
}
