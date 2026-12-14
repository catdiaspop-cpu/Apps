import Foundation

// MARK: - Arithmetic helpers

extension CPU {

    /// Shared by ADDS/SUBS/CMP/CMN: 32/64-bit add with flags.
    @inline(__always)
    func addWithCarry(_ a: UInt64, _ b: UInt64, carryIn: UInt64, bits: Int) -> (result: UInt64, n: Bool, z: Bool, c: Bool, v: Bool) {
        let mask = maskForBits(bits)
        let x = a & mask
        let y = b & mask
        let result: UInt64
        let carry: Bool
        if bits == 64 {
            let (s1, o1) = x.addingReportingOverflow(y)
            let (s2, o2) = s1.addingReportingOverflow(carryIn)
            result = s2
            // Unsigned carry out: either the first add wrapped, or (with
            // carry-in = 1) the +1 step wrapped past 2^64.
            carry = o1 || o2
        } else {
            let sum = x &+ y &+ carryIn
            result = sum & mask
            carry = sum > mask
        }
        let signBit = UInt64(1) << UInt64(bits - 1)
        let n = result & signBit != 0
        let z = result == 0
        let v = ((x ^ result) & (y ^ result) & signBit) != 0
        return (result, n, z, carry, v)
    }

    @inline(__always)
    func setNZCV(_ flags: (result: UInt64, n: Bool, z: Bool, c: Bool, v: Bool)) {
        regs.n = flags.n
        regs.z = flags.z
        regs.c = flags.c
        regs.v = flags.v
    }

    @inline(__always)
    func writeResult(_ value: UInt64, index: Int, isSP: Bool, bits: Int) {
        if bits == 32 {
            regs.writeW(index, UInt32(truncatingIfNeeded: value), spAllowed: isSP)
        } else {
            regs.writeX(index, value, spAllowed: isSP)
        }
    }

    /// Decodes the AArch64 logical immediate (AND/ORR/EOR/ANDS bitmask).
    static func decodeLogicalImmediate(n: UInt32, immr: Int, imms: Int, bits: Int) -> UInt64? {
        // len = HighestSetBit(N : NOT(imms))
        let combined = (n << 6) | ((~UInt32(imms)) & 0x3F)
        guard combined != 0 else { return nil }
        let len = 31 - combined.leadingZeroBitCount
        guard len >= 1, len <= 6 else { return nil }
        let esize = 1 << len
        if esize > bits { return nil }
        let levels = esize - 1
        let s = UInt32(imms) & UInt32(levels)
        let r = UInt32(immr) & UInt32(levels)
        // An all-ones element (before rotation) is the reserved pattern.
        if s == UInt32(levels) { return nil }
        let welem: UInt64 = (s + 1 >= 64) ? UInt64.max : ((UInt64(1) << UInt64(s + 1)) &- 1)
        let rotated = rotateRight(welem, by: Int(r), width: esize)
        var result: UInt64 = 0
        var shift = 0
        while shift < bits {
            result |= rotated << UInt64(shift)
            shift += esize
        }
        return result & maskForBits(bits)
    }

    /// Sign / zero extends register values for the extended-register forms.
    @inline(__always)
    func extendRegister(_ value: UInt64, option: UInt32, shift: Int, bits: Int) -> UInt64 {
        let raw: UInt64
        switch option {
        case 0: raw = value & 0xFF                 // UXTB
        case 1: raw = value & 0xFFFF               // UXTH
        case 2: raw = value & 0xFFFF_FFFF          // UXTW
        case 3: raw = value                        // UXTX
        case 4: raw = UInt64(bitPattern: Int64(Int8(truncatingIfNeeded: value)))   // SXTB
        case 5: raw = UInt64(bitPattern: Int64(Int16(truncatingIfNeeded: value)))  // SXTH
        case 6: raw = UInt64(bitPattern: Int64(Int32(truncatingIfNeeded: value)))  // SXTW
        default: raw = value                       // SXTX
        }
        return (raw << UInt64(shift)) & maskForBits(bits)
    }
}

// MARK: - Instruction dispatch

extension CPU {
    public func execute(word: UInt32, pc: UInt64) throws {
        // Top-level decode groups (ARM ARM C4.1).
        let top = (word >> 25) & 0xF
        switch top {
        case 0b1000, 0b1001:
            if try decodeDataProcessingImmediate(word, pc: pc) { return }
        case 0b1010, 0b1011:
            if try decodeBranchSystem(word, pc: pc) { return }
        case 0b0100, 0b0110, 0b1100, 0b1110:
            if try decodeLoadStore(word, pc: pc) { return }
            if try decodeLoadStoreLiteral(word, pc: pc) { return }
        case 0b0101, 0b1101:
            if try decodeDataProcessingRegister(word, pc: pc) { return }
        default:
            break
        }
        // Fallbacks for groups that overlap (literal loads, some loads/stores).
        if try decodeLoadStore(word, pc: pc) { return }
        if try decodeLoadStoreLiteral(word, pc: pc) { return }
        if try decodeDataProcessingRegister(word, pc: pc) { return }
        if try decodeDataProcessingImmediate(word, pc: pc) { return }
        if try decodeBranchSystem(word, pc: pc) { return }
        throw ExecutionError.illegalInstruction(word, pc: pc)
    }
}
