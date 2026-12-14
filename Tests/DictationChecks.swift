import Foundation

@MainActor final class ControlledWorker: EngineChannel {
    var receive: ((Response) -> Void)?
    var requests = [Request]()
    func load() {}
    func process(_ request: Request) { requests.append(request) }
    func stop() { requests.removeAll() }
    func resolve(_ request: Request, _ text: String) {
        receive?(.init(type: "result", id: request.id, raw: text, text: text, preview: request.preview))
    }
}

@main @MainActor
struct DictationChecks {
    static func main() {
        let backend = ControlledWorker()
        let flow = Dictation(engine: backend)
        var written = [String]()
        var captions = [String]()
        var examples = [String]()
        var invalid = 0
        let full = Data(repeating: 9, count: 80_000)
        let preview = Data(repeating: 7, count: 45_000)
        flow.onEvent = { event in
            switch event {
            case .finished(let result, let sample):
                if sample { examples.append(result.text!) }
                else { written.append(result.text!) }
            case .invalid: invalid += 1
            case .partial(let caption): captions.append(caption)
            default: break
            }
        }

        // Start and release during cold initialization. The audio is kept
        // until the model becomes ready. No preview from a different take.
        flow.warmUp()
        precondition(flow.start(.pt, edit: true))
        flow.preview(preview)
        flow.release(full)
        flow.release(full)
        precondition(backend.requests.isEmpty)
        backend.receive?(.init(type: "ready"))
        precondition(backend.requests.count == 1 && backend.requests[0].pcm == full)
        backend.resolve(backend.requests[0], "Bom dia.")
        precondition(written == ["Bom dia."])

        for _ in 0..<32 {
            precondition(flow.start(.auto, edit: true))
            precondition(!flow.start(.en, edit: false))
            flow.preview(preview)
            let p = backend.requests.last!
            precondition(p.preview && !p.edit)
            flow.preview(preview)
            flow.release(full)
            precondition(backend.requests.last?.id == p.id)
            backend.resolve(p, "never insert this")
            let final = backend.requests.last!
            precondition(final.id != p.id && final.edit && final.pcm == full)
            backend.receive?(.init(type: "editing", id: final.id, raw: "not ready"))
            backend.resolve(p, "late preview")
            backend.resolve(final, "final")
            backend.resolve(final, "duplicate")
        }
        precondition(captions.isEmpty)
        precondition(written == ["Bom dia."] + Array(repeating: "final", count: 32))
        precondition(flow.start(.en, edit: false))
        flow.preview(preview)
        backend.resolve(backend.requests.last!, "render this")
        flow.release(full)
        let cancelled = backend.requests.last!
        flow.cancel()
        precondition(flow.start(.pt, edit: true))
        flow.release(full)
        backend.resolve(cancelled, "expired")
        backend.resolve(backend.requests.last!, "only this")
        precondition(captions == ["render this"] && written.last == "only this")
        precondition(written.count == 34 && !flow.working)
        precondition(flow.start(.en, edit: false))
        flow.release(full)
        let prior = backend.requests.last!
        precondition(flow.start(.pt, edit: true))
        flow.release(full)
        backend.resolve(prior, "one")
        let later = backend.requests.last!
        precondition(prior.language == .en && !prior.edit && later.language == .pt && later.edit)
        backend.resolve(later, "dois")
        precondition(Array(written.suffix(2)) == ["one", "dois"])
        precondition(flow.start(.en, edit: false))
        flow.release(Data())
        precondition(flow.start(.en, edit: false))
        flow.release(full)
        backend.resolve(backend.requests.last!, " ")
        precondition(invalid == 2 && !flow.working)
        flow.example(full, language: .auto, edit: true)
        precondition(!flow.start(.pt, edit: true))
        backend.resolve(backend.requests.last!, "sample")
        precondition(examples == ["sample"] && written.count == 36)
        precondition(flow.start(.pt, edit: true))
        flow.release(full)
        let stale = backend.requests.last!
        backend.receive?(.init(type: "fatal", code: "runtime"))
        backend.resolve(stale, "obsolete")
        precondition(!flow.ready && !flow.working && written.count == 36)
        flow.stop()
        print("PASS  Cold starts, 32 repeated takes, release during preview, Esc, ordering, examples and failure")
    }
}
