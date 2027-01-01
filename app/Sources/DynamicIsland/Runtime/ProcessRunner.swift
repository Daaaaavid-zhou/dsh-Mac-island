import Darwin
import Foundation

struct ProcessRunnerOutput: Sendable {
    let stdout: Data
    let stderr: Data
    let terminationStatus: Int32
}

enum ProcessRunnerError: Error, Equatable {
    case launch(String)
    case timedOut(TimeInterval)
    case cancelled

    var message: String {
        switch self {
        case .launch(let reason): return "无法启动进程：\(reason)"
        case .timedOut(let seconds): return "进程超过 \(Int(seconds)) 秒未响应，已终止"
        case .cancelled: return "进程已取消"
        }
    }
}

/// 一个只跑外部命令的受控执行器：并发读取 stdout/stderr，支持超时、任务取消和强制回收。
/// 每次调用独占一个 Process，不重试业务命令；调用方决定是否以及何时重试。
enum ProcessRunner {
    static func run(
        executable: String,
        arguments: [String],
        stdin: Data = Data(),
        timeout: TimeInterval = 15
    ) async throws -> ProcessRunnerOutput {
        let job = ProcessJob(executable: executable, arguments: arguments, stdin: stdin, timeout: timeout)
        return try await withTaskCancellationHandler {
            try await job.wait()
        } onCancel: {
            job.requestStop(.cancelled)
        }
    }
}

/// 由 ProcessRunner 独占；离开调用作用域后由 termination/readers 自己收尾，不捕获业务对象。
private final class ProcessJob: @unchecked Sendable {
    fileprivate enum StopReason {
        case timedOut(TimeInterval)
        case cancelled
    }

    private let executable: String
    private let arguments: [String]
    private let stdin: Data
    private let timeout: TimeInterval
    private let lock = NSLock()
    private let readers = DispatchGroup()
    private let process = Process()

    private var continuation: CheckedContinuation<ProcessRunnerOutput, Error>?
    private var stdout = Data()
    private var stderr = Data()
    private var stopReason: StopReason?
    private var finished = false
    private var timeoutWork: DispatchWorkItem?

    init(executable: String, arguments: [String], stdin: Data, timeout: TimeInterval) {
        self.executable = executable
        self.arguments = arguments
        self.stdin = stdin
        self.timeout = timeout
    }

    func wait() async throws -> ProcessRunnerOutput {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessRunnerOutput, Error>) in
            start(continuation)
        }
    }

    private func start(_ continuation: CheckedContinuation<ProcessRunnerOutput, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()

        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        readers.enter()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = output.fileHandleForReading.readDataToEndOfFile()
            guard let self else { return }
            self.lock.lock()
            self.stdout = data
            self.lock.unlock()
            self.readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            guard let self else { return }
            self.lock.lock()
            self.stderr = data
            self.lock.unlock()
            self.readers.leave()
        }

        process.terminationHandler = { [weak self] process in
            guard let self else { return }
            let status = process.terminationStatus
            // 退出时先让管道 EOF，再交付完整输出，避免父进程锁死或读到半截。
            self.readers.notify(queue: .global(qos: .utility)) { [weak self] in
                self?.finish(status: status)
            }
        }

        do {
            try process.run()
        } catch {
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            try? input.fileHandleForReading.close()
            readers.notify(queue: .global(qos: .utility)) { [weak self] in
                self?.failLaunch(error.localizedDescription)
            }
            return
        }

        if !stdin.isEmpty {
            try? input.fileHandleForWriting.write(contentsOf: stdin)
        }
        try? input.fileHandleForWriting.close()

        let work = DispatchWorkItem { [weak self] in
            self?.requestStop(.timedOut(self?.timeout ?? 15))
        }
        lock.lock()
        if stopReason != nil {
            lock.unlock()
            return
        }
        timeoutWork = work
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: work)
    }

    /// 超时或取消都先 SIGTERM；进程不配合时 0.5 秒后升级 SIGKILL，避免 helper 卡住。
    fileprivate func requestStop(_ reason: StopReason) {
        lock.lock()
        if finished || stopReason != nil {
            lock.unlock()
            return
        }
        stopReason = reason
        let isRunning = process.isRunning
        let pid = process.processIdentifier
        lock.unlock()
        timeoutWork?.cancel()
        if isRunning {
            kill(pid, SIGTERM)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let stillRunning = !self.finished
                self.lock.unlock()
                if stillRunning, pid > 0 { kill(pid, SIGKILL) }
            }
        }
    }

    private func finish(status: Int32) {
        timeoutWork?.cancel()
        lock.lock()
        guard !finished, let continuation else { lock.unlock(); return }
        finished = true
        let output = stdout
        let errors = stderr
        let reason = stopReason
        self.continuation = nil
        lock.unlock()

        switch reason {
        case .timedOut(let seconds): continuation.resume(throwing: ProcessRunnerError.timedOut(seconds))
        case .cancelled: continuation.resume(throwing: ProcessRunnerError.cancelled)
        case nil: continuation.resume(returning: .init(stdout: output, stderr: errors, terminationStatus: status))
        }
    }

    private func failLaunch(_ reason: String) {
        timeoutWork?.cancel()
        lock.lock()
        guard !finished, let continuation else { lock.unlock(); return }
        finished = true
        self.continuation = nil
        lock.unlock()
        continuation.resume(throwing: ProcessRunnerError.launch(reason))
    }
}
