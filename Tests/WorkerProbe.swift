import Foundation
import Darwin

@main struct WorkerProbe {
    @MainActor static func main() throws {
        signal(SIGPIPE, SIG_IGN)
        let url = URL(fileURLWithPath: "Engine", isDirectory: true)
        let engine = LocalEngine(folder: url)
        let flow = Dictation(engine: engine)
        let portuguese = try Sample.make(english: false)
        let english = try Sample.make(english: true)
        var notifications = [String]()
        var phase = 0
        let started = ProcessInfo.processInfo.systemUptime
        var sent = started
        flow.onEvent = { event in
            let now = ProcessInfo.processInfo.systemUptime
            switch event {
            case .ready:
                print("Cold start \(Int((now-started)*1_000)) ms", terminator: "\n")
                precondition(flow.start(.auto, edit: true))
                flow.preview(portuguese.pcm)
                flow.release(portuguese.pcm)
                sent = now
            case .partial: fatalError("Stale preview")
            case .editing(let raw, _): notifications.append(raw)
            case .finished(let response, let sample):
                precondition(notifications.last == response.raw && !sample)
                print("Raw: \(response.raw!)\nFinal: \(response.text!)")
                print("ASR \(response.speechMS!) ms, edit \(response.editMS!) ms, round trip \(Int((now-sent)*1_000)) ms")
                let expected = phase == 0 ? "quinta" : "thursday"
                precondition(response.text!.lowercased().contains(expected))
                phase += 1
                if phase == 1 {
                    precondition(flow.start(.auto, edit: true))
                    flow.release(portuguese.pcm)
                    flow.cancel()
                    precondition(flow.start(.auto, edit: true))
                    flow.release(english.pcm)
                    sent = now
                } else {
                    precondition(notifications.count == 2)
                    flow.stop()
                    print("PASS real MLX worker, final priority, repeat and cancel")
                    exit(0)
                }
            case .invalid, .failed:
                flow.stop()
                print("FAIL \(event)")
                exit(1)
            }
        }
        flow.warmUp()
        RunLoop.main.run()
    }
}
