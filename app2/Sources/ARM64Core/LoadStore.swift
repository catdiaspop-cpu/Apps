import Foundation

// MARK: - Loads and Stores

extension CPU {

    /// size/opc → operation description for the single-register forms.
    private enum MemOp {
        case store(bytes: Int)            // STRB/H/W/X
        case loadUnsigned(bytes: Int)     // LDRB/H/W/X
        case loadSigned(bytes: Int, to64: Bool) // LDRSB/H/W/SW
    }

    private func classify(size: UInt32, opc: UInt32) -> MemOp? {
        let bytes = 1 << Int(size)
        switch (size, opc) {
        case (_, 0): return .store(bytes: bytes)
        case (_, 1): return .loadUnsigned(bytes: bytes)
        case (0, 2), (1, 2): return .loadSigned(bytes: bytes, to64: true)
        case (0, 3), (1, 3): return .loadSigned(bytes: bytes, to64: false)
        case (2, 2): return .loadSigned(bytes: 4, to64: true) // LDRSW
        case (3, 2): return nil // PRFM
        default: return nil
        }
    }

    private func perform(_ op: MemOp, address: UInt64, rt: Int) throws {
        switch op {
        case let .store(bytes):
            let value = regs.readX(rt)
            switch bytes {
            case 1: try memory.writeU8(address, UInt8(truncatingIfNeeded: value))
            case 2: try memory.writeU16(address, UInt16(truncatingIfNeeded: value))
            case 4: try memory.writeU32(address, UInt32(truncatingIfNeeded: value))
            default: try memory.writeU64(address, value)
            }
        case let .loadUnsigned(bytes):
            switch bytes {
            case 1: regs.writeW(rt, UInt32(try memory.readU8(address)))
            case 2: regs.writeW(rt, UInt32(try memory.readU16(address)))
            case 4: regs.writeW(rt, try memory.readU32(address))
            default: regs.writeX(rt, try memory.readU64(address))
            }
        case let .loadSigned(bytes, to64):
            let raw: Int64
            switch bytes {
            case 1: raw = Int64(Int8(bitPattern: try memory.readU8(address)))
            case 2: raw = Int64(Int16(bitPattern: try memory.readU16(address)))
            case 4: raw = Int64(Int32(bitPattern: try memory.readU32(address)))
            default: raw = Int64(bitPattern: try memory.readU64(address))
            }
            if to64 {
                regs.writeX(rt, UInt64(bitPattern: raw))
            } else {
                regs.writeW(rt, UInt32(truncatingIfNeeded: raw))
            }
        }
    }

    private func performPair(load: Bool, is64: Bool, address: UInt64, rt: Int, rt2: Int) throws {
        if is64 {
            if load {
                let a = try memory.readU64(address)
                let b = try memory.readU64(address &+ 8)
                regs.writeX(rt, a)
                regs.writeX(rt2, b)
            } else {
                try memory.writeU64(address, regs.readX(rt))
                try memory.writeU64(address &+ 8, regs.readX(rt2))
            }
        } else {
            if load {
                let a = try memory.readU32(address)
                let b = try memory.readU32(address &+ 4)
                regs.writeW(rt, a)
                regs.writeW(rt2, b)
            } else {
                try memory.writeU32(address, regs.readW(rt))
                try memory.writeU32(address &+ 4, regs.readW(rt2))
            }
        }
    }

    func decodeLoadStore(_ word: UInt32, pc: UInt64) throws -> Bool {
        // FP/SIMD loads & stores (V bit set at 26) are not modelled yet.
        if (word >> 26) & 1 == 1 { return false }

        // ---- Load/store register pair: STP / LDP (and LDPSW, LDNP/STNP) ----
        // opc(2) 101 0 V 0 L imm7 Rt2 Rn Rt — with index mode in bits 24:23
        if (word & 0x3A00_0000) == 0x2800_0000 && (word >> 26) & 1 == 0 {
            let opc = (word >> 30) & 3
            let load = (word >> 22) & 1 == 1
            let rt2 = Int((word >> 10) & 0x1F)
            let rn = Int((word >> 5) & 0x1F)
            let rt = Int(word & 0x1F)
            let imm7 = signExtend(UInt64((word >> 15) & 0x7F), from: 7)
            if opc == 1 {
                // LDPSW: load signed words into 64-bit registers
                guard load else { return false }
                let scale = 4
                let offset = imm7 * Int64(scale)
                let base = regs.readX(rn, spAllowed: true)
                let address = base &+ UInt64(bitPattern: offset)
                let a = Int64(Int32(bitPattern: try memory.readU32(address)))
                let b = Int64(Int32(bitPattern: try memory.readU32(address &+ 4)))
                regs.writeX(rt, UInt64(bitPattern: a))
                regs.writeX(rt2, UInt64(bitPattern: b))
                return true
            }
            guard opc == 0 || opc == 2 else { return false }
            let is64 = opc == 2
            let scale: Int64 = is64 ? 8 : 4
            let offset = imm7 * scale
            let base = regs.readX(rn, spAllowed: true)
            let mode = (word >> 23) & 3 // 0 no-alloc (LDNP/STNP), 1 post-index, 2 signed offset, 3 pre-index
            let address = mode == 1 ? base : base &+ UInt64(bitPattern: offset)
            try performPair(load: load, is64: is64, address: address, rt: rt, rt2: rt2)
            if mode == 1 {
                regs.writeX(rn, base &+ UInt64(bitPattern: offset), spAllowed: true)
            } else if mode == 3 {
                regs.writeX(rn, address, spAllowed: true)
            }
            return true
        }

        // ---- Load register (literal) ----
        // opc(2) 011 0 00 imm19 Rt
        if (word & 0x3B00_0000) == 0x1800_0000 {
            let opc = (word >> 30) & 3
            let imm19 = signExtend(UInt64((word >> 5) & 0x7FFFF), from: 19) << 2
            let rt = Int(word & 0x1F)
            let address = pc &+ UInt64(bitPattern: imm19)
            switch opc {
            case 0: regs.writeW(rt, try memory.readU32(address))
            case 1: regs.writeX(rt, try memory.readU64(address))
            case 2: regs.writeX(rt, UInt64(bitPattern: Int64(Int32(bitPattern: try memory.readU32(address)))))
            default: break // PRFM
            }
            return true
        }

        // Single-register forms all have bits 29:27 = 111, bit 26 = V = 0.
        guard (word & 0x3B00_0000) == 0x3800_0000 || (word & 0x3B00_0000) == 0x3900_0000 else {
            return false
        }
        let size = (word >> 30) & 3
        let opc = (word >> 22) & 3
        let rt = Int(word & 0x1F)
        let rn = Int((word >> 5) & 0x1F)
        guard let op = classify(size: size, opc: opc) else {
            // PRFM or reserved: treat as no-op fetch hint
            if size == 3 && opc == 2 { return true }
            throw ExecutionError.illegalInstruction(word, pc: pc)
        }

        // Unsigned immediate offset (bits 25:24 = 01)
        if (word & 0x3B00_0000) == 0x3900_0000 {
            let imm12 = UInt64((word >> 10) & 0xFFF)
            let scale = UInt64(size)
            let offset = imm12 << scale
            let base = regs.readX(rn, spAllowed: true)
            try perform(op, address: base &+ offset, rt: rt)
            return true
        }

        // Unscaled / pre-index / post-index / register offset (bits 25:24 = 00)
        let imm9 = signExtend(UInt64((word >> 12) & 0x1FF), from: 9)
        let modeBits = (word >> 10) & 3
        let base = regs.readX(rn, spAllowed: true)
        if modeBits == 0 {
            // Unscaled: LDUR/STUR
            try perform(op, address: base &+ UInt64(bitPattern: imm9), rt: rt)
            return true
        } else if modeBits == 1 {
            // Post-index
            try perform(op, address: base, rt: rt)
            regs.writeX(rn, base &+ UInt64(bitPattern: imm9), spAllowed: true)
            return true
        } else if modeBits == 3 {
            // Pre-index
            let address = base &+ UInt64(bitPattern: imm9)
            try perform(op, address: address, rt: rt)
            regs.writeX(rn, address, spAllowed: true)
            return true
        }
        // modeBits == 2 with bit 21 set: register offset
        if (word >> 21) & 1 == 1 {
            let rm = Int((word >> 16) & 0x1F)
            let option = (word >> 13) & 7
            let s = (word >> 12) & 1
            let index = extendRegister(regs.readX(rm), option: option, shift: 0, bits: 64)
            let shift = s == 1 ? Int(size) : 0
            let scaled = index << UInt64(shift)
            try perform(op, address: base &+ scaled, rt: rt)
            return true
        }
        throw ExecutionError.illegalInstruction(word, pc: pc)
    }

    /// Handles LDR literal separately in case the dispatch lands in a group
    /// that skipped it; currently a no-op pass-through.
    func decodeLoadStoreLiteral(_ word: UInt32, pc: UInt64) throws -> Bool { false }
}
