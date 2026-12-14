import Foundation

// MARK: - Registers

/// Architectural register file of an AArch64 core: x0–x30, SP, PC and the
/// NZCV condition flags. Kept as a tiny value type so it can be snapshotted
/// and shown in the UI without touching the memory subsystem.
public struct RegisterFile: Equatable, Sendable {
    /// x0 ... x30. Register 31 is SP or XZR depending on the instruction —
    /// use `readX` / `writeX` with `spAllowed` to pick the right meaning.
    public var x: [UInt64]
    public var sp: UInt64 = 0
    public var pc: UInt64 = 0
    public var n = false
    public var z = false
    public var c = false
    public var v = false

    public init() {
        x = Array(repeating: 0, count: 31)
    }

    /// Reads xN, WN (if `width32`), SP or XZR.
    public func readX(_ index: Int, spAllowed: Bool = false) -> UInt64 {
        if index == 31 { return spAllowed ? sp : 0 }
        guard index >= 0, index < 31 else { return 0 }
        return x[index]
    }

    public func readW(_ index: Int, spAllowed: Bool = false) -> UInt32 {
        UInt32(truncatingIfNeeded: readX(index, spAllowed: spAllowed))
    }

    /// Writes xN (zero-extends 32-bit values) or SP when `index == 31 && spAllowed`.
    public mutating func writeX(_ index: Int, _ value: UInt64, spAllowed: Bool = false) {
        if index == 31 {
            if spAllowed { sp = value }
            return
        }
        guard index >= 0, index < 31 else { return }
        x[index] = value
    }

    public mutating func writeW(_ index: Int, _ value: UInt32, spAllowed: Bool = false) {
        writeX(index, UInt64(value), spAllowed: spAllowed)
    }

    public var nzcv: UInt8 {
        get { (n ? 8 : 0) | (z ? 4 : 0) | (c ? 2 : 0) | (v ? 1 : 0) }
        set {
            n = newValue & 8 != 0
            z = newValue & 4 != 0
            c = newValue & 2 != 0
            v = newValue & 1 != 0
        }
    }

    public func nzcvString() -> String {
        "\(n ? "N" : "-")\(z ? "Z" : "-")\(c ? "C" : "-")\(v ? "V" : "-")"
    }

    /// Does the given 4-bit condition code pass with the current flags?
    public func conditionPasses(_ cond: Int) -> Bool {
        switch cond & 0xF {
        case 0x0: return z            // EQ
        case 0x1: return !z           // NE
        case 0x2: return c            // CS / HS
        case 0x3: return !c           // CC / LO
        case 0x4: return n            // MI
        case 0x5: return !n           // PL
        case 0x6: return v            // VS
        case 0x7: return !v           // VC
        case 0x8: return c && !z      // HI
        case 0x9: return !c || z      // LS
        case 0xA: return n == v       // GE
        case 0xB: return n != v       // LT
        case 0xC: return !z && n == v // GT
        case 0xD: return z || n != v  // LE
        default:  return true         // AL / NV
        }
    }
}

// MARK: - Bit helpers

@inline(__always)
func maskForBits(_ bits: Int) -> UInt64 {
    if bits >= 64 { return UInt64.max }
    return (UInt64(1) << UInt64(bits)) &- 1
}

@inline(__always)
func signExtend(_ value: UInt64, from bits: Int) -> Int64 {
    let shift = UInt64(64 - bits)
    return Int64(bitPattern: value << shift) >> Int64(shift)
}

/// Rotate `value` right by `amount` within a field of `width` bits (width <= 64).
@inline(__always)
func rotateRight(_ value: UInt64, by amount: Int, width: Int) -> UInt64 {
    let w = UInt64(width)
    let m = maskForBits(width)
    let v = value & m
    let a = UInt64(amount) % w
    if a == 0 { return v }
    return ((v >> a) | (v << (w - a))) & m
}

func hex64(_ value: UInt64) -> String {
    String(format: "0x%016llX", value)
}

func hex32(_ value: UInt32) -> String {
    String(format: "0x%08X", value)
}
