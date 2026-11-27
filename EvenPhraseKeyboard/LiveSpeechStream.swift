import Foundation

enum SpeechStreamEvent {
    case sendingAudio
    case preview(String)
    case transcript(String)
    case failed(DictationIssue)
}

@MainActor
protocol LiveSpeechStream: AnyObject {
    func connect()
    func append(_ audio: Data)
    func finish()
    func cancel()
}

@MainActor
enum SpeechStreamFactory {
    static func make(
        model: SpeechModel,
        apiKey: String,
        options: DictationOptions,
        settings: VoiceSettings,
        sampleRate: Int,
        simulate: Bool,
        receive: @escaping (SpeechStreamEvent) -> Void
    ) throws -> any LiveSpeechStream {
        let session: any SpeechSocketSession
        switch model.provider {
        case .deepgram:
            session = DeepgramStream(
                modelID: model.id, apiKey: apiKey, options: options, sampleRate: sampleRate,
                smartFormatting: settings.isEnabled(.smartFormatting)
            )
        case .soniox:
            session = try SonioxStream(modelID: model.id, apiKey: apiKey, options: options, sampleRate: sampleRate)
        case .openAI:
            session = try OpenAIStream(
                modelID: model.id, apiKey: apiKey, options: options, sampleRate: sampleRate,
                delay: settings.openAITranscriptionDelay
            )
        }
        return WebSocketSpeechStream(session: session, sampleRate: sampleRate, simulate: simulate, receive: receive)
    }
}

typealias SpeechMessage = URLSessionWebSocketTask.Message

@MainActor
protocol SpeechSocketSession {
    var provider: SpeechProvider { get }
    var request: URLRequest { get }
    var configuration: SpeechMessage? { get }
    var isReady: Bool { get }
    var minimumAudioBytes: Int { get }
    var finishMessage: SpeechMessage { get }

    func audioMessage(_ pcm: Data) -> SpeechMessage
    mutating func receive(_ message: String) -> SpeechStreamEvent?
}

extension SpeechSocketSession {
    var configuration: SpeechMessage? { nil }
    var isReady: Bool { true }
    var minimumAudioBytes: Int { MemoryLayout<Int16>.size }

    func audioMessage(_ pcm: Data) -> SpeechMessage { .data(pcm) }

    func failure(status: Int? = nil) -> SpeechStreamEvent {
        switch status {
        case 401, 403: .failed(.rejectedKey(provider))
        case 402: .failed(.billing(provider))
        case 429: .failed(.message("\(provider.title) usage limit reached"))
        default: .failed(.message("\(provider.title) couldn’t transcribe this audio"))
        }
    }
}

@MainActor
private final class WebSocketSpeechStream: LiveSpeechStream {
    private enum State {
        case streaming, draining, waitingForFinal, closed
    }

    private static let network: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 140
        configuration.timeoutIntervalForResource = 140
        return URLSession(configuration: configuration, delegate: DirectProviderConnection(), delegateQueue: nil)
    }()

    private var session: any SpeechSocketSession
    private let socket: any SpeechSocket
    private let receiveEvent: (SpeechStreamEvent) -> Void
    private let bufferLimit: Int
    private var state = State.streaming
    private var pendingConfiguration: SpeechMessage?
    private var pendingAudio = [Data]()
    private var pendingBytes = 0
    private var sentBytes = 0
    private var sending: Task<Void, Never>?
    private var receiving: Task<Void, Never>?

    init(
        session: any SpeechSocketSession,
        sampleRate: Int,
        simulate: Bool,
        receive: @escaping (SpeechStreamEvent) -> Void
    ) {
        self.session = session
        pendingConfiguration = session.configuration
        bufferLimit = sampleRate * MemoryLayout<Int16>.size * 3
        receiveEvent = receive

        #if DEBUG && targetEnvironment(simulator)
        if simulate {
            socket = SimulatedSpeechSocket(provider: session.provider, request: session.request)
            return
        }
        #endif

        let task = Self.network.webSocketTask(with: session.request)
        task.maximumMessageSize = 1_048_576
        socket = task
    }

    func connect() {
        socket.resume()
        receiving = Task { [weak self, socket] in
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self, self.state != .closed else { return }
                    self.handle(message)
                }
            } catch {
                self?.connectionFailed()
            }
        }
        sendPending()
    }

    func append(_ audio: Data) {
        guard state == .streaming, !audio.isEmpty else { return }
        guard pendingBytes + audio.count <= bufferLimit else {
            complete(.failed(.message("Connection too slow. Tap to retry.")))
            return
        }
        pendingAudio.append(audio)
        pendingBytes += audio.count
        sendPending()
    }

    func finish() {
        guard state == .streaming else { return }
        state = .draining
        sendPending()
    }

    func cancel() {
        guard state != .closed else { return }
        state = .closed
        socket.cancel(with: .normalClosure, reason: nil)
        sending?.cancel()
        receiving?.cancel()
        pendingAudio.removeAll()
        pendingConfiguration = nil
        pendingBytes = 0
    }

    private func sendPending() {
        guard sending == nil, state != .closed else { return }
        sending = Task { [weak self] in await self?.sendQueuedAudio() }
    }

    private func sendQueuedAudio() async {
        defer { sending = nil }
        do {
            if let configuration = pendingConfiguration {
                pendingConfiguration = nil
                try await socket.send(configuration)
            }
            guard session.isReady else { return }
            while state != .closed, !pendingAudio.isEmpty {
                let audio = pendingAudio.removeFirst()
                try await socket.send(session.audioMessage(audio))
                guard state != .closed else { return }
                pendingBytes -= audio.count
                let isFirstPacket = sentBytes == 0
                sentBytes += audio.count
                if isFirstPacket { receiveEvent(.sendingAudio) }
            }
            if state == .draining {
                guard sentBytes >= session.minimumAudioBytes else {
                    complete(.transcript(""))
                    return
                }
                state = .waitingForFinal
                try await socket.send(session.finishMessage)
            }
        } catch {
            connectionFailed()
        }
    }

    private func handle(_ message: SpeechMessage) {
        guard case .string(let text) = message else { return }
        let wasReady = session.isReady
        let event = session.receive(text)
        if !wasReady, session.isReady { sendPending() }
        switch event {
        case .preview(let text):
            receiveEvent(.preview(text))
        case .transcript(let text):
            if state == .waitingForFinal {
                complete(.transcript(text.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        case .failed(let issue):
            complete(.failed(issue))
        default:
            break
        }
    }

    private func connectionFailed() {
        let task = socket as? URLSessionWebSocketTask
        let response = task?.response as? HTTPURLResponse
        switch response?.statusCode {
        case 401, 402, 403, 429:
            complete(session.failure(status: response?.statusCode))
        default:
            complete(.failed(.message("\(session.provider.title) disconnected. Tap to retry.")))
        }
    }

    private func complete(_ event: SpeechStreamEvent) {
        guard state != .closed else { return }
        cancel()
        receiveEvent(event)
    }
}

@MainActor
protocol SpeechSocket: AnyObject {
    func resume()
    func send(_ message: SpeechMessage) async throws
    func receive() async throws -> SpeechMessage
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

extension URLSessionWebSocketTask: SpeechSocket {}

private final class DirectProviderConnection: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

func speechConfigurationMessage(_ configuration: [String: Any]) throws -> SpeechMessage {
    let data = try JSONSerialization.data(withJSONObject: configuration)
    return .string(String(decoding: data, as: UTF8.self))
}
