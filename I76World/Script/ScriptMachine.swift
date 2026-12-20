import I76Formats

/// Runs the programs of a mission side by side, as the original does it once per picture (0x414670 and 0x4149f0).
struct ScriptMachine: Sendable {
    /// One program with its own stack. Numbers on it can be addresses; those begin at `variables` and `stack`.
    private struct Process: Sendable {
        /// Where it goes on.
        var next: Int
        var stack: [Int]
        /// The first free place on the stack.
        var top: Int
        /// The place that the numbers of local variables and parameters count from.
        var frame: Int
        var flag = false
    }

    private enum Address {
        static let variables = 1 << 40
        static let stack = 1 << 41
    }

    private let code: [Script.Step]
    private(set) var variables: [Int32]
    private var processes: [Process]
    /// Programs that went wrong. They are stopped.
    private(set) var failures: [String] = []

    /// The original stops a program for this picture after so many instructions.
    private static let mostSteps = 1000
    private static let stackSize = 1064

    init(_ script: Script) {
        code = script.code
        variables = script.variables
        processes = script.machines.map { machine in
            var stack = [Int](repeating: 0, count: ScriptMachine.stackSize)
            for (i, variable) in machine.arguments.enumerated() { stack[i] = Address.variables + variable }
            // Then the caller's frame and the place to return to; there is no caller.
            let frame = machine.arguments.count + 1
            return Process(next: machine.start, stack: stack, top: frame + 1, frame: frame)
        }
    }

    /// Programs that have not come to their end.
    var running: Int { processes.count }

    /// Lets every program go on until it waits for the next picture.
    /// - Parameter act: does one action, given its place in the script's list and its arguments, which it may change.
    ///   What it returns decides the next jump, if it is an answer at all.
    mutating func run(_ act: (Int, inout [Int32]) -> Bool?) {
        var kept: [Process] = []
        for var process in processes {
            do {
                if try run(&process, act) { kept.append(process) }
            } catch { failures.append("\(error)") }
        }
        processes = kept
    }

    private struct Failure: Error, CustomStringConvertible { let description: String }

    /// - Returns: false once the program has ended.
    private mutating func run(_ process: inout Process, _ act: (Int, inout [Int32]) -> Bool?) throws -> Bool {
        var arguments: [Int] = []

        func place(_ i: Int) throws -> Int {
            guard process.stack.indices.contains(process.frame + i) else { throw Failure(description: "place \(i) of the stack at \(process.next)") }
            return process.frame + i
        }
        func push(_ value: Int) throws {
            guard process.top < process.stack.count else { throw Failure(description: "the stack is full at \(process.next)") }
            process.stack[process.top] = value
            process.top += 1
        }

        for _ in 0..<ScriptMachine.mostSteps {
            guard code.indices.contains(process.next) else { throw Failure(description: "there is no instruction \(process.next)") }
            let step = code[process.next]
            process.next += 1
            switch step {
            case .pushNumber(let n): try push(n)
            case .pushAddress(let i): try push(Address.stack + place(i))
            case .pushValue(let i): try push(process.stack[place(i)])
            case .passLocal(let i): arguments.append(Address.stack + (try place(i)))
            case .passParameter(let i): arguments.append(process.stack[try place(i)])
            case .grow(let n): process.top += n
            case .shrink(let n): process.top -= n
            case .jump(let to): process.next = to
            case .jumpIfNot(let to): if !process.flag { process.next = to }
            case .wait(let to):
                process.next = to
                return true
            case .call(let to):
                try push(process.frame)
                process.frame = process.top
                try push(process.next)
                process.next = to
            case .leave(let n):
                let frame = process.frame
                process.next = process.stack[try place(0)]
                process.frame = process.stack[try place(-1)]
                process.top = frame - n - 1
                guard process.top > 0 else { return false }
            case .action(let i):
                var values: [Int32] = []
                for address in arguments { values.append(try read(address, process)) }
                let before = values
                if let answer = act(i, &values) { process.flag = answer }
                for (i, address) in arguments.enumerated() where values[i] != before[i] { try write(values[i], to: address, &process) }
                arguments.removeAll(keepingCapacity: true)
            case .not: process.flag.toggle()
            }
            guard 0...process.stack.count ~= process.top else { throw Failure(description: "the stack ends at \(process.top) after \(process.next)") }
        }
        return true
    }

    private func read(_ address: Int, _ process: Process) throws -> Int32 {
        if process.stack.indices.contains(address - Address.stack) { return Int32(truncatingIfNeeded: process.stack[address - Address.stack]) }
        guard variables.indices.contains(address - Address.variables) else { throw Failure(description: "\(address) is no address, before \(process.next)") }
        return variables[address - Address.variables]
    }

    private mutating func write(_ value: Int32, to address: Int, _ process: inout Process) throws {
        if process.stack.indices.contains(address - Address.stack) {
            process.stack[address - Address.stack] = Int(value)
        } else {
            variables[address - Address.variables] = value
        }
    }
}
