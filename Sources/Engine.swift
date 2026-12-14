import Foundation
import Darwin

enum SpokenLanguage: String, CaseIterable, Codable { case auto, pt, en }

struct Request: Encodable {
    let id: String
    let pcm: Data
    let language: SpokenLanguage
    let edit: Bool
    let preview: Bool
}

struct Response: Decodable {
    let type: String
    var id: String? = nil
    var code: String? = nil
    var raw: String? = nil
    var text: String? = nil
    var preview: Bool? = nil
    var speechMS: Int? = nil
    var editMS: Int? = nil
}

@MainActor
protocol EngineChannel: AnyObject {
    var receive: ((Response) -> Void)? { get set }
    func load()
    func process(_ request: Request)
    func stop()
}

@MainActor
final class LocalEngine: EngineChannel {
    var receive: ((Response) -> Void)?
    private var process: Process?
    private var input: FileHandle?
    private let sending = DispatchQueue(label: "nekoe.writer", qos: .userInitiated)
    private var lease = UUID()
    private var timeout: DispatchWorkItem?
    private let folder: URL

    init(folder: URL = LocalEngine.engineURL) { self.folder = folder }

    nonisolated static var engineURL: URL {
        let bundle = Bundle.main.bundleURL
        #if DEBUG
        // <checkout>/.build/debug/Nekoe.app
        return bundle.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Engine")
        #else
        let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let id = Bundle.main.object(forInfoDictionaryKey: "NekoeEngineRevision") as? String ?? "unknown"
        return data.appendingPathComponent("Nekoe/Engines").appendingPathComponent(id)
        #endif
    }

    func load() {
        stop()
        let child = Process()
        let outgoing = Pipe()
        let incoming = Pipe()
        child.executableURL = folder.appendingPathComponent(".venv/bin/python")
        child.currentDirectoryURL = folder
        child.arguments = ["-B", "-u", "-s", "worker.py", "serve"]
        child.standardInput = outgoing
        child.standardOutput = incoming
        child.standardError = FileHandle.nullDevice
        child.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
            "LANG": "en_US.UTF-8", "PYTHONUTF8": "1", "PYTHONNOUSERSITE": "1",
            "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "DO_NOT_TRACK": "1"
        ]
        let expected = lease
        process = child
        input = outgoing.fileHandleForWriting
        do { try child.run() } catch { failure("runtime"); return }
        armTimeout(seconds: 100)
        let reader = incoming.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            defer {
                try? reader.close()
                DispatchQueue.main.async { [weak self] in
                    guard let self, expected == self.lease else { return }
                    self.failure("runtime")
                }
            }
            let decoder = JSONDecoder()
            // FileHandle.read(upToCount:) can wait for the entire buffer
            // on Darwin. A pipe may only have a single short readiness line.
            var bytes = [UInt8](repeating: 0, count: 16_384)
            while true {
                let n = bytes.withUnsafeMutableBytes { ptr in
                    Darwin.read(reader.fileDescriptor, ptr.baseAddress!, ptr.count)
                }
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return }
                buffer.append(contentsOf: bytes.prefix(n))
                guard buffer.count <= 262_144 else { return }
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer[..<newline]
                    guard let event = try? decoder.decode(Response.self, from: line) else { return }
                    buffer.removeSubrange(...newline)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, expected == self.lease else { return }
                        if event.type == "fatal" { self.failure(event.code ?? "runtime"); return }
                        if event.type != "editing" { self.timeout?.cancel() }
                        self.receive?(event)
                    }
                }
            }
        }
    }

    // Keep pipe backpressure, JSON serialization and Base64 off the main loop.
    func process(_ request: Request) {
        guard let input else { failure("runtime"); return }
        armTimeout(seconds: request.preview ? 25 : 75)
        let expected = lease
        sending.async { [weak self] in
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                var data = try encoder.encode(request)
                data.append(10)
                try input.write(contentsOf: data)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, expected == self.lease else { return }
                    self.failure("runtime")
                }
            }
        }
    }

    private func armTimeout(seconds: Int) {
        timeout?.cancel()
        let expected = lease
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.lease == expected else { return }
            self.failure("timeout")
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
    }

    private func failure(_ code: String) {
        stop()
        receive?(Response(type: "fatal", code: code))
    }

    func stop() {
        lease = UUID()
        timeout?.cancel()
        timeout = nil
        let writer = input
        input = nil
        if let child = process, child.isRunning {
            // A worker may still be inside a long Metal call. Kill only our child.
            child.terminate()
            for _ in 0..<10 where child.isRunning { usleep(5_000) }
            if child.isRunning { _ = Darwin.kill(child.processIdentifier, SIGKILL) }
        }
        sending.async { try? writer?.close() }
        process = nil
    }
}
