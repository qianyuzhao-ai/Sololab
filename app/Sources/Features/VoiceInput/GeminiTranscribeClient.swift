import Foundation

enum GeminiTranscribeEvent: Equatable, Sendable {
    case setupComplete
    case interim(String)
    case final(text: String, languageCode: String?)
    case turnComplete
    case serverError(String)
}

enum GeminiTranscribeClientError: LocalizedError, Equatable {
    case invalidAPIKey
    case handshakeTimeout
    case invalidEndpoint
    case notConnected
    case transportError(String)
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .invalidAPIKey:
            return "Gemini API Key 为空或格式无效。"
        case .handshakeTimeout:
            return "连接 Gemini 语音服务超时，请检查网络代理或 API Key。"
        case .invalidEndpoint:
            return "无法构造 Gemini WebSocket 地址。"
        case .notConnected:
            return "语音识别会话尚未建立连接。"
        case .transportError(let message):
            return message
        case .serverError(let message):
            return message
        }
    }
}

/// Pure wire-protocol encoder/decoder for `gemini-transcribe-live-1` (`v1beta` `BidiGenerateContent`).
enum GeminiTranscribeProtocol {
    static let endpointURLString =
        "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

    static func makeRequest(apiKey: String) throws -> URLRequest {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GeminiTranscribeClientError.invalidAPIKey }
        guard let url = URL(string: endpointURLString) else {
            throw GeminiTranscribeClientError.invalidEndpoint
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(trimmed, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    static func makeSetupPayload(config: VoiceTranscribeConfig) throws -> Data {
        var transcription: [String: Any] = [
            "mode": config.mode.rawValue
        ]
        if !config.languageCodes.isEmpty {
            transcription["languageCodes"] = config.languageCodes
        }
        if !config.customVocabulary.isEmpty {
            transcription["customVocabulary"] = Array(config.customVocabulary.prefix(VoiceTranscribeConfig.maxVocabularyEntries))
        }

        let payload: [String: Any] = [
            "setup": [
                "model": VoiceTranscribeConfig.modelID,
                "generationConfig": [
                    "responseModalities": ["TEXT"]
                ],
                "inputAudioTranscription": transcription
            ]
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    static func makeAudioPayload(pcmData: Data) throws -> Data {
        let payload: [String: Any] = [
            "realtimeInput": [
                "audio": [
                    "mimeType": "audio/pcm;rate=16000",
                    "data": pcmData.base64EncodedString()
                ]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    static func makeAudioStreamEndPayload() throws -> Data {
        let payload: [String: Any] = [
            "realtimeInput": [
                "audioStreamEnd": true
            ]
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    static func parseServerMessage(_ data: Data) -> [GeminiTranscribeEvent] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        var events: [GeminiTranscribeEvent] = []

        if let errorObj = root["error"] as? [String: Any] {
            let message = (errorObj["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            events.append(.serverError(message?.isEmpty == false ? message! : "Gemini 服务返回异常"))
            return events
        }

        if root["setupComplete"] != nil {
            events.append(.setupComplete)
        }

        if let goAway = root["goAway"] as? [String: Any] {
            let timeLeft = goAway["timeLeft"] as? String
            let detail = timeLeft.map { "服务端即将断开连接（剩余 \($0)）" } ?? "服务端主动结束了本次会话"
            events.append(.serverError(detail))
        }

        if let serverContent = root["serverContent"] as? [String: Any] {
            if let interim = serverContent["interimInputTranscription"] as? [String: Any],
               let text = interim["text"] as? String {
                events.append(.interim(text))
            }

            var receivedDedicatedFinal = false
            if let finalObj = serverContent["inputTranscription"] as? [String: Any],
               let text = finalObj["text"] as? String {
                let lang = finalObj["languageCode"] as? String
                events.append(.final(text: text, languageCode: lang))
                receivedDedicatedFinal = true
            }

            // Fallback: some Live API responses deliver text via modelTurn.parts[].text.
            if !receivedDedicatedFinal,
               let modelTurn = serverContent["modelTurn"] as? [String: Any],
               let parts = modelTurn["parts"] as? [[String: Any]] {
                let joined = parts.compactMap { $0["text"] as? String }.joined()
                if !joined.isEmpty {
                    events.append(.final(text: joined, languageCode: nil))
                }
            }

            let turnComplete = (serverContent["turnComplete"] as? Bool) ?? false
            let generationComplete = (serverContent["generationComplete"] as? Bool) ?? false
            if turnComplete || generationComplete {
                events.append(.turnComplete)
            }
        }

        return events
    }
}

protocol GeminiTranscribeSessionProtocol: AnyObject, Sendable {
    func connect(
        config: VoiceTranscribeConfig,
        onEvent: @escaping @Sendable (GeminiTranscribeEvent) -> Void,
        onDisconnect: @escaping @Sendable (String?) -> Void
    ) async throws
    func sendAudio(_ pcmData: Data) async throws
    func sendAudioStreamEnd() async throws
    func close()
}

final class GeminiTranscribeClient: GeminiTranscribeSessionProtocol, @unchecked Sendable {
    private let session: URLSession
    private let handshakeTimeout: Duration
    private let pingInterval: Duration

    private let lock = NSLock()
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var isClosed = false

    init(
        session: URLSession = .shared,
        handshakeTimeout: Duration = .seconds(8),
        pingInterval: Duration = .seconds(20)
    ) {
        self.session = session
        self.handshakeTimeout = handshakeTimeout
        self.pingInterval = pingInterval
    }

    func connect(
        config: VoiceTranscribeConfig,
        onEvent: @escaping @Sendable (GeminiTranscribeEvent) -> Void,
        onDisconnect: @escaping @Sendable (String?) -> Void
    ) async throws {
        close()

        let request = try GeminiTranscribeProtocol.makeRequest(apiKey: config.apiKey)
        let setupData = try GeminiTranscribeProtocol.makeSetupPayload(config: config)
        guard let setupText = String(data: setupData, encoding: .utf8) else {
            throw GeminiTranscribeClientError.transportError("无法序列化初始化消息")
        }

        let task = session.webSocketTask(with: request)
        lock.withLock {
            isClosed = false
            webSocketTask = task
        }

        task.resume()
        try await task.send(.string(setupText))

        let setupGate = SetupHandshakeGate()

        let receiver = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    let payloadData: Data? = switch message {
                    case .data(let data): data
                    case .string(let text): text.data(using: .utf8)
                    @unknown default: nil
                    }
                    guard let payloadData else { continue }
                    let events = GeminiTranscribeProtocol.parseServerMessage(payloadData)
                    for event in events {
                        switch event {
                        case .setupComplete:
                            setupGate.succeed()
                        case .serverError(let msg):
                            setupGate.fail(GeminiTranscribeClientError.serverError(msg))
                        default:
                            break
                        }
                        onEvent(event)
                    }
                } catch {
                    let closedByClient = self.markClosedState()
                    if closedByClient {
                        setupGate.fail(CancellationError())
                    } else {
                        let friendly = Self.describeCloseError(error, task: task)
                        setupGate.fail(GeminiTranscribeClientError.transportError(friendly))
                        onDisconnect(friendly)
                    }
                    return
                }
            }
        }

        let pinger = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: self.pingInterval)
                } catch {
                    return
                }
                guard !self.isMarkedClosed else { return }
                task.sendPing { _ in }
            }
        }

        lock.withLock {
            receiveTask = receiver
            pingTask = pinger
        }

        do {
            try await setupGate.wait(timeout: handshakeTimeout)
        } catch {
            close()
            throw error
        }
    }

    func sendAudio(_ pcmData: Data) async throws {
        guard let task = activeTask() else { throw GeminiTranscribeClientError.notConnected }
        let payload = try GeminiTranscribeProtocol.makeAudioPayload(pcmData: pcmData)
        guard let text = String(data: payload, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }

    func sendAudioStreamEnd() async throws {
        guard let task = activeTask() else { throw GeminiTranscribeClientError.notConnected }
        let payload = try GeminiTranscribeProtocol.makeAudioStreamEndPayload()
        guard let text = String(data: payload, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }

    func close() {
        let (task, receiver, pinger) = lock.withLock { () -> (URLSessionWebSocketTask?, Task<Void, Never>?, Task<Void, Never>?) in
            isClosed = true
            let t = webSocketTask
            let r = receiveTask
            let p = pingTask
            webSocketTask = nil
            receiveTask = nil
            pingTask = nil
            return (t, r, p)
        }

        pinger?.cancel()
        receiver?.cancel()
        task?.cancel(with: .normalClosure, reason: nil)
    }

    static func testConnection(apiKey: String) async -> Result<Void, GeminiTranscribeClientError> {
        let client = GeminiTranscribeClient()
        defer { client.close() }
        do {
            try await client.connect(
                config: VoiceTranscribeConfig(apiKey: apiKey, mode: .smart),
                onEvent: { _ in },
                onDisconnect: { _ in }
            )
            return .success(())
        } catch let error as GeminiTranscribeClientError {
            return .failure(error)
        } catch {
            return .failure(.transportError(error.localizedDescription))
        }
    }

    private func activeTask() -> URLSessionWebSocketTask? {
        lock.withLock {
            guard !isClosed else { return nil }
            return webSocketTask
        }
    }

    private var isMarkedClosed: Bool {
        lock.withLock { isClosed }
    }

    private func markClosedState() -> Bool {
        lock.withLock { isClosed }
    }

    private static func describeCloseError(_ error: Error, task: URLSessionWebSocketTask) -> String {
        if let reasonData = task.closeReason,
           let reason = String(data: reasonData, encoding: .utf8),
           !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return reason
        }
        if task.closeCode == .policyViolation || task.closeCode == .invalid {
            return "鉴权失败或请求被服务端拒绝，请检查 Gemini API Key。"
        }
        return error.localizedDescription
    }
}

private final class SetupHandshakeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Void, Error>?
    private var continuation: CheckedContinuation<Void, Error>?

    func succeed() {
        complete(.success(()))
    }

    func fail(_ error: Error) {
        complete(.failure(error))
    }

    private func complete(_ next: Result<Void, Error>) {
        let cont: CheckedContinuation<Void, Error>? = lock.withLock {
            guard result == nil else { return nil }
            result = next
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(with: next)
    }

    func wait(timeout: Duration) async throws {
        try await withTaskCancellationHandler {
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.fail(GeminiTranscribeClientError.handshakeTimeout)
            }
            defer { timeoutTask.cancel() }

            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let existing: Result<Void, Error>? = lock.withLock {
                    if let existing = result {
                        return existing
                    }
                    continuation = cont
                    return nil
                }
                if let existing {
                    cont.resume(with: existing)
                }
            }
        } onCancel: {
            fail(CancellationError())
        }
    }
}
