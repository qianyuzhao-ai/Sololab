import AppKit
import Foundation
import Testing
@testable import Sololab

private final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    init(initial: [String: String] = [:]) {
        self.storage = initial
    }

    func saveSecret(_ value: String, account: String) throws {
        lock.withLock { storage[account] = value }
    }

    func loadSecret(account: String) throws -> String? {
        lock.withLock { storage[account] }
    }

    func deleteSecret(account: String) throws {
        _ = lock.withLock { storage.removeValue(forKey: account) }
    }
}

private final class MockAudioCaptureService: AudioCaptureService, @unchecked Sendable {
    private let lock = NSLock()
    var permission: MicrophonePermissionState = .authorized
    var requestResult = true
    var trailingData: Data? = Data([1, 2, 3, 4])
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var onPCMChunk: (@Sendable (Data) -> Void)?
    private var onLevel: (@Sendable (Float) -> Void)?
    private var onError: (@Sendable (String) -> Void)?

    func permissionState() -> MicrophonePermissionState {
        lock.withLock { permission }
    }

    func requestPermission() async -> Bool {
        let granted = lock.withLock { requestResult }
        if granted {
            lock.withLock { permission = .authorized }
        }
        return granted
    }

    func start(
        deviceUID: String?,
        onPCMChunk: @escaping @Sendable (Data) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws {
        lock.withLock {
            startCount += 1
            self.onPCMChunk = onPCMChunk
            self.onLevel = onLevel
            self.onError = onError
        }
    }

    func stop() -> Data? {
        lock.withLock {
            stopCount += 1
            onPCMChunk = nil
            onLevel = nil
            onError = nil
            return trailingData
        }
    }

    func emitPCM(_ data: Data) {
        let handler = lock.withLock { onPCMChunk }
        handler?(data)
    }

    func emitLevel(_ level: Float) {
        let handler = lock.withLock { onLevel }
        handler?(level)
    }
}

private final class MockGeminiTranscribeSession: GeminiTranscribeSessionProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var receivedConfig: VoiceTranscribeConfig?
    private(set) var sentAudioChunks: [Data] = []
    private(set) var didSendAudioStreamEnd = false
    private(set) var closeCount = 0
    var connectError: Error?
    var delayBeforeConnect: Duration?
    private var onEvent: (@Sendable (GeminiTranscribeEvent) -> Void)?
    private var onDisconnect: (@Sendable (String?) -> Void)?

    func connect(
        config: VoiceTranscribeConfig,
        onEvent: @escaping @Sendable (GeminiTranscribeEvent) -> Void,
        onDisconnect: @escaping @Sendable (String?) -> Void
    ) async throws {
        if let delay = lock.withLock({ delayBeforeConnect }) {
            try? await Task.sleep(for: delay)
        }
        if let err = lock.withLock({ connectError }) {
            throw err
        }
        lock.withLock {
            self.receivedConfig = config
            self.onEvent = onEvent
            self.onDisconnect = onDisconnect
        }
        onEvent(.setupComplete)
    }

    func sendAudio(_ pcmData: Data) async throws {
        lock.withLock { sentAudioChunks.append(pcmData) }
    }

    func sendAudioStreamEnd() async throws {
        lock.withLock { didSendAudioStreamEnd = true }
    }

    func close() {
        lock.withLock { closeCount += 1 }
    }

    func emit(_ event: GeminiTranscribeEvent) {
        let handler = lock.withLock { onEvent }
        handler?(event)
    }

    func simulateDisconnect(_ reason: String?) {
        let handler = lock.withLock { onDisconnect }
        handler?(reason)
    }
}

struct VoiceInputProtocolAndAudioTests {
    @Test func geminiProtocolEncodesSetupAudioAndStreamEndCorrectly() throws {
        let request = try GeminiTranscribeProtocol.makeRequest(apiKey: "AIzaTestKey1234")
        #expect(request.url?.absoluteString == GeminiTranscribeProtocol.endpointURLString)
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "AIzaTestKey1234")
        #expect(request.url?.query == nil)

        #expect(throws: GeminiTranscribeClientError.invalidAPIKey) {
            _ = try GeminiTranscribeProtocol.makeRequest(apiKey: "   ")
        }

        let config = VoiceTranscribeConfig(
            apiKey: "AIzaTestKey1234",
            mode: .smart,
            languageCodes: ["zh-CN", "en-US"],
            customVocabulary: ["Sololab", "ACP", "sololab"]
        )
        let setupData = try GeminiTranscribeProtocol.makeSetupPayload(config: config)
        let setupJSON = try #require(try JSONSerialization.jsonObject(with: setupData) as? [String: Any])
        let setup = try #require(setupJSON["setup"] as? [String: Any])
        #expect(setup["model"] as? String == "models/gemini-transcribe-live-1")
        let genConfig = try #require(setup["generationConfig"] as? [String: Any])
        #expect(genConfig["responseModalities"] as? [String] == ["TEXT"])
        let transcription = try #require(setup["inputAudioTranscription"] as? [String: Any])
        #expect(transcription["mode"] as? String == "SMART")
        #expect(transcription["languageCodes"] as? [String] == ["zh-CN", "en-US"])
        #expect(transcription["customVocabulary"] as? [String] == ["Sololab", "ACP"])

        let pcm = Data([0x01, 0x02, 0x03, 0x04])
        let audioData = try GeminiTranscribeProtocol.makeAudioPayload(pcmData: pcm)
        let audioJSON = try #require(try JSONSerialization.jsonObject(with: audioData) as? [String: Any])
        let realtimeInput = try #require(audioJSON["realtimeInput"] as? [String: Any])
        let audio = try #require(realtimeInput["audio"] as? [String: Any])
        #expect(audio["mimeType"] as? String == "audio/pcm;rate=16000")
        #expect(audio["data"] as? String == pcm.base64EncodedString())

        let endData = try GeminiTranscribeProtocol.makeAudioStreamEndPayload()
        let endJSON = try #require(try JSONSerialization.jsonObject(with: endData) as? [String: Any])
        let endInput = try #require(endJSON["realtimeInput"] as? [String: Any])
        #expect(endInput["audioStreamEnd"] as? Bool == true)
    }

    @Test func geminiProtocolParsesAllServerEventShapes() {
        let setupEvents = GeminiTranscribeProtocol.parseServerMessage(Data(#"{"setupComplete":{}}"#.utf8))
        #expect(setupEvents == [.setupComplete])

        let interimJSON = #"{"serverContent":{"interimInputTranscription":{"text":"您输入"}}}"#
        #expect(GeminiTranscribeProtocol.parseServerMessage(Data(interimJSON.utf8)) == [.interim("您输入")])

        let finalJSON = #"{"serverContent":{"inputTranscription":{"text":"语音输入测试。","languageCode":"zh-CN"},"turnComplete":true}}"#
        #expect(GeminiTranscribeProtocol.parseServerMessage(Data(finalJSON.utf8)) == [
            .final(text: "语音输入测试。", languageCode: "zh-CN"),
            .turnComplete
        ])

        let modelTurnJSON = #"{"serverContent":{"modelTurn":{"parts":[{"text":"Hello "},{"text":"Sololab"}]},"generationComplete":true}}"#
        #expect(GeminiTranscribeProtocol.parseServerMessage(Data(modelTurnJSON.utf8)) == [
            .final(text: "Hello Sololab", languageCode: nil),
            .turnComplete
        ])

        let errorJSON = #"{"error":{"code":403,"message":"API key not valid"}}"#
        #expect(GeminiTranscribeProtocol.parseServerMessage(Data(errorJSON.utf8)) == [.serverError("API key not valid")])
    }

    @Test func preRollRingBufferCapsBytesAndPreservesSampleAlignment() {
        let ring = PreRollRingBuffer(maxBytes: 10)
        ring.append(Data([1, 2, 3, 4, 5, 6]))
        ring.append(Data([7, 8, 9, 10, 11, 12]))
        let drained = ring.drain().reduce(into: Data()) { $0.append($1) }
        #expect(drained.count == 10)
        #expect(drained.count % 2 == 0)
        #expect(Array(drained) == [3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
        #expect(ring.drain().isEmpty)
    }

    @Test func pcmChunkAccumulatorSlicesSteadyChunksAndComputesRMS() {
        let acc = PCMChunkAccumulator(chunkByteSize: 640)
        var loudSamples = [Int16](repeating: 12_000, count: 500)
        let data = Data(bytes: &loudSamples, count: loudSamples.count * 2) // 1000 bytes
        let (chunks, level) = acc.append(data)
        #expect(chunks.count == 1)
        #expect(chunks[0].count == 640)
        #expect(level > 0.3)

        let remainder = acc.flushRemaining()
        #expect(remainder?.count == 360)

        let silence = Data(repeating: 0, count: 640)
        #expect(PCMChunkAccumulator.normalizedRMS(pcm16LE: silence) == 0)
    }

    @Test func transcriptPostProcessorCleansCJKSpacingAndPreservesEnglishSpacing() {
        let raw = "语音 输入测试，喂喂喂，你好，这里是语音输入 相关 测试。把 Composer 的 padding 调成 DS.Space.lg"
        let normalized = VoiceTranscriptPostProcessor.normalizeFinalText(raw)
        #expect(normalized == "语音输入测试，喂喂喂，你好，这里是语音输入相关测试。把 Composer 的 padding 调成 DS.Space.lg")

        #expect(VoiceTranscriptPostProcessor.combinedLiveText(committed: "Hello", interim: "world") == "Hello world")
        #expect(VoiceTranscriptPostProcessor.combinedLiveText(committed: "你好", interim: "世界") == "你好世界")
    }

    @Test func keychainMaskingAndVocabularyClamping() {
        #expect(KeychainSecretStore.maskedPreview(of: "AIzaSyD12345678909xQ2") == "AIza…9xQ2")
        #expect(KeychainSecretStore.maskedPreview(of: "short") == "••••")

        let many = (0..<1_200).map { "Term\($0)" }
        let clamped = VoiceVocabularyParser.deduplicateAndClamp(many)
        #expect(clamped.count == 1_000)
    }
}

@MainActor
struct VoiceInputControllerTests {
    private func makeIsolatedSettings() -> (AppSettings, UserDefaults, String) {
        let suite = "dev.sololab.tests.voice.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (AppSettings(defaults: defaults), defaults, suite)
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func missingAPIKeyAndDeniedMicrophoneProduceClearErrors() async {
        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WorkbenchStore(chats: [])
        let emptySecrets = InMemorySecretStore()
        let audio = MockAudioCaptureService()
        let controller = VoiceInputController(
            store: store,
            settings: settings,
            secretStore: emptySecrets,
            audioEngine: audio,
            sessionFactory: { MockGeminiTranscribeSession() },
            insertionCenter: ComposerInsertionCenter()
        )

        controller.startRecordingSession()
        await waitUntil { controller.phase == .error(.missingAPIKey) }
        #expect(controller.phase == .error(.missingAPIKey))
        #expect(audio.startCount == 0)

        // Configure key but deny microphone permission.
        try? emptySecrets.saveSecret("AIzaValidKey123456", account: KeychainSecretStore.geminiAPIKeyAccount)
        audio.permission = .denied
        controller.startRecordingSession()
        await waitUntil { controller.phase == .error(.microphoneDenied) }
        #expect(controller.phase == .error(.microphoneDenied))
        controller.stop()
    }

    @Test func fullRecordingLifecycleInsertsWithoutClobberingDraftAndCoordinatesNotch() async {
        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WorkbenchStore(chats: [])
        store.current.draft = "已有草稿："
        let secrets = InMemorySecretStore(initial: [KeychainSecretStore.geminiAPIKeyAccount: "AIzaValidKey123456"])
        let audio = MockAudioCaptureService()
        let session = MockGeminiTranscribeSession()
        let coordinator = NotchCoordinator()
        var quotaDismissed = false
        coordinator.dismissQuotaIfVisible = { quotaDismissed = true }

        let controller = VoiceInputController(
            store: store,
            settings: settings,
            secretStore: secrets,
            notchCoordinator: coordinator,
            audioEngine: audio,
            sessionFactory: { session },
            insertionCenter: ComposerInsertionCenter(),
            finalizationTimeout: .milliseconds(500)
        )

        controller.startRecordingSession()
        await waitUntil { controller.phase == .listening }

        #expect(quotaDismissed == true)
        #expect(coordinator.isQuotaHoverSuppressed == true)
        #expect(coordinator.canOpenQuotaDetailsFromMenu() == false)
        #expect(controller.phase == .listening)
        #expect(audio.startCount == 1)

        // Emit interim then final transcript.
        session.emit(.interim("您输入"))
        await waitUntil { controller.displayText == "您输入" }
        #expect(controller.displayText == "您输入")

        controller.finishRecording()
        #expect(controller.phase == .finalizing)
        #expect(audio.stopCount >= 1)

        await waitUntil { session.didSendAudioStreamEnd }
        #expect(session.didSendAudioStreamEnd == true)

        session.emit(.final(text: "语音 输入测试。", languageCode: "zh-CN"))
        await waitUntil { controller.phase == .completed }

        #expect(controller.phase == .completed)
        #expect(controller.finalText == "语音输入测试。")
        #expect(store.current.draft == "已有草稿：语音输入测试。")
        #expect(store.current.blocks.isEmpty) // Never auto-sends ACP prompt

        // In static completed state, clicking quota menu is allowed and dismisses voice panel.
        #expect(coordinator.canOpenQuotaDetailsFromMenu() == true)
        #expect(controller.phase == .idle)
        #expect(coordinator.isQuotaHoverSuppressed == false)
        controller.stop()
    }

    @Test func midSessionDisconnectPreservesPartialTextForRecovery() async {
        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WorkbenchStore(chats: [])
        let secrets = InMemorySecretStore(initial: [KeychainSecretStore.geminiAPIKeyAccount: "AIzaValidKey123456"])
        let audio = MockAudioCaptureService()
        let session = MockGeminiTranscribeSession()

        let controller = VoiceInputController(
            store: store,
            settings: settings,
            secretStore: secrets,
            audioEngine: audio,
            sessionFactory: { session },
            insertionCenter: ComposerInsertionCenter()
        )

        controller.startRecordingSession()
        await waitUntil { controller.phase == .listening }
        #expect(controller.phase == .listening)

        session.emit(.interim("这是断网前说的一半"))
        await waitUntil { controller.displayText == "这是断网前说的一半" }
        session.simulateDisconnect("网络不可达")
        await waitUntil { controller.phase == .error(.disconnectedWithPartial("网络不可达")) }

        #expect(controller.phase == .error(.disconnectedWithPartial("网络不可达")))
        #expect(controller.displayText == "这是断网前说的一半")

        controller.insertPartialTextAndComplete()
        #expect(controller.phase == .completed)
        #expect(store.current.draft == "这是断网前说的一半")
        controller.stop()
    }

    @Test func lockedComposerFallsBackToClipboardInsteadOfOverwriting() async {
        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let store = WorkbenchStore(chats: [])
        store.current.draft = "保留原草稿"
        store.current.syncError = "同步失败"
        let secrets = InMemorySecretStore(initial: [KeychainSecretStore.geminiAPIKeyAccount: "AIzaValidKey123456"])
        let audio = MockAudioCaptureService()
        let session = MockGeminiTranscribeSession()

        let controller = VoiceInputController(
            store: store,
            settings: settings,
            secretStore: secrets,
            audioEngine: audio,
            sessionFactory: { session },
            insertionCenter: ComposerInsertionCenter(),
            pasteboard: pasteboard
        )

        controller.startRecordingSession()
        await waitUntil { controller.phase == .listening }
        controller.finishRecording()
        await waitUntil { session.didSendAudioStreamEnd }
        session.emit(.final(text: "复制到剪贴板兜底", languageCode: "zh-CN"))
        await waitUntil { controller.phase == .copied }

        #expect(controller.phase == .copied)
        #expect(store.current.draft == "保留原草稿")
        #expect(pasteboard.string(forType: .string) == "复制到剪贴板兜底")
        controller.stop()
    }
}
