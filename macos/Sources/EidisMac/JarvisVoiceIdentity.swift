import AVFoundation
import Foundation
import Darwin

/// Bounded RAM-only buffer for the identical microphone turn sent to local STT.
final class JarvisVoiceIDCapture: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private var bytes = Data()
    private var invalid = false
    private let limit = 16000 * 2 * 120
    init?(source: AVAudioFormat) {
        guard source.sampleRate > 0, source.channelCount > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000,
                                         channels: 1, interleaved: true),
              let convert = AVAudioConverter(from: source, to: format) else { return nil }
        converter = convert
        target = format
    }
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !invalid else { return }
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength)*16000/buffer.format.sampleRate))+32
        guard let out = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:capacity) else { invalidate();return }
        var sent = false
        var error: NSError?
        let result=converter.convert(to:out,error:&error) { _,state in
            if sent { state.pointee = .noDataNow; return nil }
            sent=true; state.pointee = .haveData; return buffer
        }
        guard result != .error,error == nil else { invalidate();return }
        if out.frameLength == 0 { return }
        let audio=out.audioBufferList.pointee.mBuffers
        let count=Int(out.frameLength)*2
        guard let pointer=audio.mData, Int(audio.mDataByteSize)>=count,
              bytes.count+count<=limit else { invalidate();return }
        bytes.append(pointer.assumingMemoryBound(to: UInt8.self),count:count)
    }
    private func invalidate() { invalid=true; bytes.removeAll(keepingCapacity:false) }
    func take() -> Data? {
        lock.lock(); defer { lock.unlock() }
        let value=invalid || bytes.isEmpty ? nil : bytes
        invalidate()
        return value
    }
    func discard() {
        lock.lock(); defer { lock.unlock() }
        invalidate()
    }
}

enum JarvisVoiceIdentity {
    static var python: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/speaker/venv/bin/python")
    }
    static var worker: URL? { Bundle.main.url(forResource:"voice_gate",withExtension:"py") }
    /// 듣기 시작할 때 확인 프로그램을 미리 띄워 둔다 (첫 확인도 빨라지게).
    static func prewarm() {
        Task.detached(priority: .utility) { JarvisVoiceGateServer.shared.prewarm() }
    }

    static func verify(_ bytes: Data) async -> Bool {
        guard !bytes.isEmpty, bytes.count<=16000*2*120, let worker,
              FileManager.default.isExecutableFile(atPath:python.path) else { return false }
        // 2026-12-02: 띄워 둔 확인 프로그램을 먼저 쓴다 (매번 새로 띄우면 1.8초). 안 되면 예전처럼 한 번 띄워서 확인.
        if let kept = await Task.detached(priority: .userInitiated, operation: {
            JarvisVoiceGateServer.shared.verify(bytes)
        }).value { return kept }
        let executable=python
        // All I/O is local RAM pipes. The worker is time-bounded and no audio
        // or vector is written to a file, log, URL or external service.
        return await Task.detached(priority:.userInitiated) {
            let p=Process(), input=Pipe(), output=Pipe()
            p.executableURL=executable
            p.arguments=["-I","-B","-u",worker.path,"command"]
            p.standardInput=input; p.standardOutput=output
            p.standardError=FileHandle.nullDevice
            guard fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1) != -1 else { return false }
            do { try p.run() } catch { return false }
            let watchdog=DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+25,execute:watchdog)
            defer {
                watchdog.cancel()
                try? input.fileHandleForWriting.close()
                try? output.fileHandleForReading.close()
                if p.isRunning { p.terminate() }
            }
            do {
                try input.fileHandleForWriting.write(contentsOf:bytes)
                try input.fileHandleForWriting.close()
            } catch { return false }
            let data=output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return p.terminationStatus==0 && data==Data("ACCEPT\n".utf8)
        }.value
    }
}

/// voice_gate.py "serve" 모드를 계속 띄워 두는 연결. 소리는 파이프(RAM)로만 오가고 파일·로그에 남지 않는다.
final class JarvisVoiceGateServer: @unchecked Sendable {
    static let shared = JarvisVoiceGateServer()
    private let queue = DispatchQueue(label: "eidis.voicegate.server")
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var pending = Data()
    private var failures = 0

    func prewarm() { queue.sync { _ = ensureRunning() } }

    /// nil = 계속 띄워 둔 확인 프로그램을 쓸 수 없음 (호출한 쪽이 예전 방식으로 확인)
    func verify(_ bytes: Data) -> Bool? {
        queue.sync {
            guard ensureRunning(), let input, let process else { return nil }
            var frame = Data()
            var size = UInt32(bytes.count).littleEndian
            withUnsafeBytes(of: &size) { frame.append(contentsOf: $0) }
            frame.append(bytes)
            do { try input.write(contentsOf: frame) } catch { stop(); return nil }
            guard let line = readLine(process: process, timeout: 10) else { stop(); return nil }
            return line == "ACCEPT"
        }
    }

    private func ensureRunning() -> Bool {
        if let process, process.isRunning { return true }
        stop()
        guard failures < 3, let worker = JarvisVoiceIdentity.worker,
              FileManager.default.isExecutableFile(atPath: JarvisVoiceIdentity.python.path) else { return false }
        let p = Process(), inPipe = Pipe(), outPipe = Pipe()
        p.executableURL = JarvisVoiceIdentity.python
        p.arguments = ["-I", "-B", "-u", worker.path, "serve"]
        p.standardInput = inPipe; p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        guard fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return false }
        do { try p.run() } catch { failures += 1; return false }
        process = p; input = inPipe.fileHandleForWriting; output = outPipe.fileHandleForReading
        pending = Data()
        guard readLine(process: p, timeout: 30) == "READY" else { failures += 1; stop(); return false }
        failures = 0
        return true
    }

    private func readLine(process: Process, timeout: Double) -> String? {
        guard let output else { return nil }
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }
        while true {
            if let newline = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...newline)
                return line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let chunk = output.availableData
            if chunk.isEmpty { return nil }
            pending.append(chunk)
            if pending.count > 4096 { return nil }
        }
    }

    private func stop() {
        try? input?.close()
        try? output?.close()
        if let process, process.isRunning { process.terminate() }
        process = nil; input = nil; output = nil; pending = Data()
    }
}
