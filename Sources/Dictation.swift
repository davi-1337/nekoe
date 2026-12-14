import Foundation

// This is the only place where audio is routed to the worker. A preview
// cannot turn into an insertion, even if it arrives after the key goes up.
@MainActor
final class Dictation {
    struct Take {
        let id = UUID().uuidString
        let language: SpokenLanguage
        let edit: Bool
        let sample: Bool
    }

    enum Event {
        case ready
        case failed(String)
        case partial(String)
        case editing(String, sample: Bool)
        case finished(Response, sample: Bool)
        case invalid(sample: Bool)
    }
    private struct Pending {
        let take: Take
        let audio: Data
    }
    private struct Flight {
        let id: String
        let take: Take
        let preview: Bool
        var discard = false
    }

    private let engine: EngineChannel
    private var queued = [Pending]()
    private var current: Flight?
    private(set) var active: Take?
    private(set) var ready = false
    var onEvent: ((Event) -> Void)?
    var listening: Bool { active != nil }
    var pending: Bool { !queued.isEmpty || (current?.preview == false && current?.discard == false) }
    var working: Bool { listening || pending }
    var sampling: Bool { current?.take.sample == true && current?.discard == false || queued.contains { $0.take.sample } }
    var acceptsPreview: Bool { ready && listening && current == nil && queued.isEmpty }

    init(engine: EngineChannel) {
        self.engine = engine
        engine.receive = { [weak self] message in self?.handle(message) }
    }

    func warmUp() {
        stop()
        engine.load()
    }

    func start(_ language: SpokenLanguage, edit: Bool) -> Bool {
        guard !listening, !sampling, queued.count < 2 else { return false }
        active = Take(language: language, edit: edit, sample: false)
        return true
    }

    func preview(_ audio: Data) {
        guard let active, acceptsPreview, audio.count >= 16_000 else { return }
        send(active, audio: audio, preview: true)
    }

    func release(_ audio: Data) {
        guard let take = active else { return }
        active = nil
        enqueue(take, audio: audio)
    }

    func example(_ audio: Data, language: SpokenLanguage, edit: Bool) {
        guard !working else { return }
        enqueue(Take(language: language, edit: edit, sample: true), audio: audio)
    }

    private func enqueue(_ take: Take, audio: Data) {
        guard audio.count >= 4_800, audio.count <= 90 * 32_000, audio.count % 2 == 0 else {
            onEvent?(.invalid(sample: take.sample))
            return
        }
        queued.append(Pending(take: take, audio: audio))
        advance()
    }

    private func advance() {
        guard ready, current == nil, !queued.isEmpty else { return }
        let item = queued.removeFirst()
        send(item.take, audio: item.audio, preview: false)
    }

    private func send(_ take: Take, audio: Data, preview: Bool) {
        let id = UUID().uuidString
        current = Flight(id: id, take: take, preview: preview)
        engine.process(Request(id: id, pcm: audio, language: take.language,
                               edit: take.edit && !preview, preview: preview))
    }

    func cancel() {
        active = nil
        queued.removeAll()
        current?.discard = true
    }

    func stop() {
        cancel()
        ready = false
        current = nil
        engine.stop()
    }

    private func handle(_ response: Response) {
        switch response.type {
        case "ready":
            ready = true
            onEvent?(.ready)
            advance()
        case "fatal":
            cancel()
            ready = false
            current = nil
            onEvent?(.failed(response.code ?? "runtime"))
        default:
            guard let job = current, job.id == response.id else { return }
            if response.type == "editing" {
                if !job.discard && !job.preview && job.take.edit {
                    onEvent?(.editing(response.raw ?? "", sample: job.take.sample))
                }
                return
            }
            current = nil
            defer { advance() }
            guard !job.discard else { return }
            if job.preview {
                if job.take.id == active?.id, response.type == "result",
                   response.preview == true, let partial = response.raw, !partial.isEmpty {
                    onEvent?(.partial(partial))
                }
            } else if response.type == "result", response.preview == false,
                      let text = response.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                onEvent?(.finished(response, sample: job.take.sample))
            } else {
                onEvent?(.invalid(sample: job.take.sample))
            }
        }
    }
}
