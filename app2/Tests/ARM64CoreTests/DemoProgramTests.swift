import XCTest
@testable import ARM64Core

final class DemoProgramTests: XCTestCase {

    func testHelloProgram() throws {
        let cpu = try DemoProgram.hello.instantiate()
        let state = try cpu.run(maxSteps: 1_000)
        XCTAssertEqual(state, .exited(code: 0))
        XCTAssertEqual(cpu.consoleText, "Hello, AArch64!")
    }

    func testSumProgram() throws {
        let cpu = try DemoProgram.sum.instantiate()
        let state = try cpu.run(maxSteps: 100_000)
        XCTAssertEqual(state, .exited(code: 0))
        XCTAssertEqual(cpu.consoleText, "5050")
        XCTAssertEqual(cpu.regs.x[0], 0) // exit code
    }

    func testFibonacciProgram() throws {
        let cpu = try DemoProgram.fibonacci.instantiate()
        let state = try cpu.run(maxSteps: 100_000)
        XCTAssertEqual(state, .exited(code: 0))
        XCTAssertEqual(cpu.consoleText, "6765")
    }

    func testSteppingThroughHello() throws {
        let cpu = try DemoProgram.hello.instantiate()
        try cpu.step() // adr
        XCTAssertEqual(cpu.regs.x[0], 0x8000)
        XCTAssertEqual(cpu.regs.pc, 0x4004)
        try cpu.step() // movz x8,#3
        XCTAssertEqual(cpu.regs.x[8], 3)
        try cpu.step() // svc puts
        XCTAssertEqual(cpu.consoleText, "Hello, AArch64!")
        XCTAssertEqual(cpu.regs.pc, 0x400C)
    }

    func testDisassemblyOfDemo() throws {
        let cpu = try DemoProgram.hello.instantiate()
        XCTAssertEqual(cpu.disassemble(at: 0x4000), "adr x0, 0x8000")
        XCTAssertEqual(cpu.disassemble(at: 0x4004), "movz x8, #3")
        XCTAssertEqual(cpu.disassemble(at: 0x4008), "svc #0")
    }
}
