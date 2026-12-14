import Foundation

// MARK: - Memory faults

public enum MemoryFault: Error, CustomStringConvertible, Equatable {
    case unmapped(address: UInt64, size: Int)
    case unaligned(address: UInt64, size: Int)
    case permissionDenied(address: UInt64, size: Int)

    public var description: String {
        switch self {
        case let .unmapped(a, s): return "unmapped memory at \(hex64(a)) (size \(s))"
        case let .unaligned(a, s): return "unaligned access at \(hex64(a)) (size \(s))"
        case let .permissionDenied(a, s): return "permission denied at \(hex64(a)) (size \(s))"
        }
    }
}

// MARK: - One page of memory

/// A single 4 KiB page. Allocated lazily: a mapping costs one dictionary entry
/// until the guest actually writes to that page, so a 64 MiB stack barely uses
/// any host memory. iOS / the sandbox only ever sees the pages in real use.
public final class MemoryPage {
    public static let size = 4096
    public static let pageShift = 12
    public static let pageMask: UInt64 = ~UInt64(size - 1)

    public let base: UInt64
    public let data: UnsafeMutablePointer<UInt8>

    init(base: UInt64) {
        self.base = base
        self.data = UnsafeMutablePointer<UInt8>.allocate(capacity: MemoryPage.size)
        self.data.initialize(repeating: 0, count: MemoryPage.size)
    }

    deinit {
        data.deinitialize(count: MemoryPage.size)
        data.deallocate()
    }

    @inline(__always)
    public func readByte(_ address: UInt64) -> UInt8 {
        data[Int(address &- base)]
    }

    @inline(__always)
    public func writeByte(_ address: UInt64, _ value: UInt8) {
        data[Int(address &- base)] = value
    }
}

// MARK: - Sparse memory bus

/// Sparse, page-granular memory. Each 4 KiB page is allocated by the host
/// separately, which is the point: nothing contiguous, nothing huge, and the
/// guest gets a wide 64-bit address space for free.
public final class MemoryBus {
    public static let permissionRead: UInt8 = 1
    public static let permissionWrite: UInt8 = 2
    public static let permissionExec: UInt8 = 4

    private var permissions: [UInt64: UInt8] = [:]
    /// Only written pages live here. Read-only / untouched pages are implicit
    /// zeros, exactly like an anonymous mmap on a real OS.
    private var pages: [UInt64: MemoryPage] = [:]
    private var emptyPages: [UInt64: (readable: Bool, executable: Bool)] = [:]

    public init() {}

    // MARK: Mapping

    public func map(address: UInt64, size: Int, permissions: UInt8) {
        guard size > 0 else { return }
        let firstPage = address >> UInt64(MemoryPage.pageShift)
        let lastAddress = address &+ UInt64(size) &- 1
        guard lastAddress >= address else { return }
        let lastPage = lastAddress >> UInt64(MemoryPage.pageShift)
        guard lastPage >= firstPage, lastPage - firstPage < 1 << 20 else { return }

        var p = firstPage
        while true {
            if let existing = pages[p] {
                // Re-mapping a dirty page: drop it, like fresh anonymous memory.
                _ = existing
                pages.removeValue(forKey: p)
            }
            self.permissions[p] = permissions
            emptyPages[p] = (
                readable: permissions & Self.permissionRead != 0,
                executable: permissions & Self.permissionExec != 0
            )
            if p == lastPage { break }
            p += 1
        }
    }

    public func unmap(address: UInt64, size: Int) {
        guard size > 0 else { return }
        let firstPage = address >> UInt64(MemoryPage.pageShift)
        let lastAddress = address &+ UInt64(size) &- 1
        guard lastAddress >= address else { return }
        let lastPage = lastAddress >> UInt64(MemoryPage.pageShift)
        var p = firstPage
        while true {
            permissions.removeValue(forKey: p)
            emptyPages.removeValue(forKey: p)
            pages.removeValue(forKey: p)
            if p == lastPage { break }
            p += 1
        }
    }

    public func permissions(at address: UInt64) -> UInt8? {
        permissions[address >> UInt64(MemoryPage.pageShift)]
    }

    public var mappedPageCount: Int { permissions.count }
    public var dirtyPageCount: Int { pages.count }

    /// All mapped page addresses, sorted (for the memory map UI).
    public func mappedPageAddresses() -> [UInt64] {
        permissions.keys.sorted().map { $0 << UInt64(MemoryPage.pageShift) }
    }

    /// Pages that have real storage allocated.
    public func dirtyPageAddresses() -> [UInt64] {
        pages.keys.sorted().map { $0 << UInt64(MemoryPage.pageShift) }
    }

    // MARK: Page access

    @inline(__always)
    private func writablePage(for address: UInt64) -> MemoryPage? {
        let pageNumber = address >> UInt64(MemoryPage.pageShift)
        guard let perms = permissions[pageNumber], perms & Self.permissionWrite != 0 else {
            return nil
        }
        if let page = pages[pageNumber] { return page }
        let page = MemoryPage(base: pageNumber << UInt64(MemoryPage.pageShift))
        pages[pageNumber] = page
        return page
    }

    @inline(__always)
    private func readablePage(for address: UInt64) -> MemoryPage? {
        let pageNumber = address >> UInt64(MemoryPage.pageShift)
        guard let perms = permissions[pageNumber], perms & Self.permissionRead != 0 else {
            return nil
        }
        return pages[pageNumber]
    }

    // MARK: Byte / word access

    @inline(__always)
    public func readU8(_ address: UInt64) throws -> UInt8 {
        let pageNumber = address >> UInt64(MemoryPage.pageShift)
        guard let perms = permissions[pageNumber], perms & Self.permissionRead != 0 else {
            throw MemoryFault.unmapped(address: address, size: 1)
        }
        guard let page = pages[pageNumber] else { return 0 }
        return page.readByte(address)
    }

    public func readU16(_ address: UInt64) throws -> UInt16 {
        guard address & 1 == 0 else { throw MemoryFault.unaligned(address: address, size: 2) }
        let a = UInt16(try readU8(address))
        let b = UInt16(try readU8(address &+ 1))
        return a | (b << 8)
    }

    public func readU32(_ address: UInt64) throws -> UInt32 {
        guard address & 3 == 0 else { throw MemoryFault.unaligned(address: address, size: 4) }
        // Fast path: all four bytes in one dirty page.
        if address & 0xFFF <= 0xFFC {
            let pageNumber = address >> UInt64(MemoryPage.pageShift)
            guard let perms = permissions[pageNumber], perms & Self.permissionRead != 0 else {
                throw MemoryFault.unmapped(address: address, size: 4)
            }
            guard let page = pages[pageNumber] else { return 0 }
            let offset = Int(address &- page.base)
            let p = page.data + offset
            return UInt32(p[0]) | (UInt32(p[1]) << 8) | (UInt32(p[2]) << 16) | (UInt32(p[3]) << 24)
        }
        let b0 = UInt32(try readU8(address))
        let b1 = UInt32(try readU8(address &+ 1))
        let b2 = UInt32(try readU8(address &+ 2))
        let b3 = UInt32(try readU8(address &+ 3))
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }

    public func readU64(_ address: UInt64) throws -> UInt64 {
        guard address & 7 == 0 else { throw MemoryFault.unaligned(address: address, size: 8) }
        let lo = UInt64(try readU32(address))
        let hi = UInt64(try readU32(address &+ 4))
        return lo | (hi << 32)
    }

    public func writeU8(_ address: UInt64, _ value: UInt8) throws {
        guard let page = writablePage(for: address) else {
            throw MemoryFault.permissionDenied(address: address, size: 1)
        }
        page.writeByte(address, value)
    }

    public func writeU16(_ address: UInt64, _ value: UInt16) throws {
        guard address & 1 == 0 else { throw MemoryFault.unaligned(address: address, size: 2) }
        try writeU8(address, UInt8(truncatingIfNeeded: value))
        try writeU8(address &+ 1, UInt8(truncatingIfNeeded: value >> 8))
    }

    public func writeU32(_ address: UInt64, _ value: UInt32) throws {
        guard address & 3 == 0 else { throw MemoryFault.unaligned(address: address, size: 4) }
        if address & 0xFFF <= 0xFFC {
            guard let page = writablePage(for: address) else {
                throw MemoryFault.permissionDenied(address: address, size: 4)
            }
            let p = page.data + Int(address &- page.base)
            p[0] = UInt8(truncatingIfNeeded: value)
            p[1] = UInt8(truncatingIfNeeded: value >> 8)
            p[2] = UInt8(truncatingIfNeeded: value >> 16)
            p[3] = UInt8(truncatingIfNeeded: value >> 24)
            return
        }
        try writeU8(address, UInt8(truncatingIfNeeded: value))
        try writeU8(address &+ 1, UInt8(truncatingIfNeeded: value >> 8))
        try writeU8(address &+ 2, UInt8(truncatingIfNeeded: value >> 16))
        try writeU8(address &+ 3, UInt8(truncatingIfNeeded: value >> 24))
    }

    public func writeU64(_ address: UInt64, _ value: UInt64) throws {
        guard address & 7 == 0 else { throw MemoryFault.unaligned(address: address, size: 8) }
        try writeU32(address, UInt32(truncatingIfNeeded: value))
        try writeU32(address &+ 4, UInt32(truncatingIfNeeded: value >> 32))
    }

    // MARK: Bulk helpers

    public func readBytes(at address: UInt64, count: Int) throws -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(count)
        for i in 0..<count { out.append(try readU8(address &+ UInt64(i))) }
        return out
    }

    public func writeBytes(at address: UInt64, _ bytes: [UInt8]) throws {
        for (i, b) in bytes.enumerated() { try writeU8(address &+ UInt64(i), b) }
    }

    /// Fetches a 32-bit instruction word.
    public func fetchInstruction(at address: UInt64) throws -> UInt32 {
        guard address & 3 == 0 else { throw MemoryFault.unaligned(address: address, size: 4) }
        let pageNumber = address >> UInt64(MemoryPage.pageShift)
        guard let perms = permissions[pageNumber], perms & Self.permissionExec != 0 else {
            throw MemoryFault.permissionDenied(address: address, size: 4)
        }
        return try readU32(address)
    }

    /// Raw 4 KiB snapshot of a page for the hex viewer (zeros if untouched).
    public func pageSnapshot(at pageAddress: UInt64) -> [UInt8] {
        let pageNumber = pageAddress >> UInt64(MemoryPage.pageShift)
        if let page = pages[pageNumber] {
            return Array(UnsafeBufferPointer(start: page.data, count: MemoryPage.size))
        }
        return Array(repeating: 0, count: MemoryPage.size)
    }
}
