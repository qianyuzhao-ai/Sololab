import AVFoundation
import CoreAudio
import Foundation

/// Thread-safe FIFO ring buffer that keeps at most `maxBytes` of the newest PCM audio
/// so the opening syllable isn't lost while the WebSocket handshake completes.
final class PreRollRingBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let maxBytes: Int
    private var chunks: [Data] = []
    private var totalBytes = 0

    /// Default 500ms of 16kHz / Mono / Int16 PCM = 16,000 bytes.
    init(maxBytes: Int = 16_000) {
        self.maxBytes = max(1, maxBytes)
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        chunks.append(data)
        totalBytes += data.count
        while totalBytes > maxBytes, !chunks.isEmpty {
            let overflow = totalBytes - maxBytes
            if chunks[0].count <= overflow {
                totalBytes -= chunks[0].count
                chunks.removeFirst()
            } else {
                // Keep alignment on 2-byte Int16 sample boundary.
                let dropCount = overflow - (overflow % 2)
                if dropCount > 0 {
                    chunks[0] = chunks[0].dropFirst(dropCount)
                    totalBytes -= dropCount
                }
                break
            }
        }
    }

    func drain() -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        let result = chunks
        chunks.removeAll(keepingCapacity: false)
        totalBytes = 0
        return result
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        chunks.removeAll(keepingCapacity: false)
        totalBytes = 0
    }
}

/// Pure helper that accumulates converted PCM bytes into steady ~100ms chunks
/// and computes smoothed RMS amplitude envelopes.
final class PCMChunkAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private let chunkByteSize: Int
    private var buffer = Data()
    private var smoothedLevel: Float = 0

    /// 16,000 Hz × 0.1 s × 2 bytes/sample = 3,200 bytes.
    init(chunkByteSize: Int = 3_200) {
        self.chunkByteSize = max(320, chunkByteSize - (chunkByteSize % 2))
    }

    func append(_ pcmBytes: Data) -> (chunks: [Data], level: Float) {
        guard !pcmBytes.isEmpty else { return ([], smoothedLevel) }
        let instantLevel = Self.normalizedRMS(pcm16LE: pcmBytes)

        lock.lock()
        defer { lock.unlock() }

        // Fast attack (~40ms), slower release (~140ms) for smooth visual bounce.
        let alpha: Float = instantLevel > smoothedLevel ? 0.55 : 0.24
        smoothedLevel = smoothedLevel + alpha * (instantLevel - smoothedLevel)
        if smoothedLevel < 0.015 { smoothedLevel = 0 }

        buffer.append(pcmBytes)
        var ready: [Data] = []
        while buffer.count >= chunkByteSize {
            ready.append(Data(buffer.prefix(chunkByteSize)))
            buffer.removeFirst(chunkByteSize)
        }
        return (ready, smoothedLevel)
    }

    func flushRemaining() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard !buffer.isEmpty else { return nil }
        let remainder = buffer
        buffer.removeAll(keepingCapacity: false)
        smoothedLevel = 0
        return remainder
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        buffer.removeAll(keepingCapacity: false)
        smoothedLevel = 0
    }

    static func normalizedRMS(pcm16LE data: Data) -> Float {
        let sampleCount = data.count / 2
        guard sampleCount > 0 else { return 0 }
        var sumSquares: Double = 0
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                let normalized = Double(samples[i]) / Double(Int16.max)
                sumSquares += normalized * normalized
            }
        }
        let rms = sqrt(sumSquares / Double(sampleCount))
        // Noise gate + gentle logarithmic boost so normal speech spans 0.15...0.95.
        let noiseFloor = 0.012
        guard rms > noiseFloor else { return 0 }
        let boosted = min(1.0, log10(1.0 + (rms - noiseFloor) * 32.0) / log10(1.0 + 32.0 * 0.22))
        return Float(max(0, min(1, boosted)))
    }
}

enum MicrophonePermissionState: Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
}

protocol AudioCaptureService: AnyObject, Sendable {
    func permissionState() -> MicrophonePermissionState
    func requestPermission() async -> Bool
    func start(
        deviceUID: String?,
        onPCMChunk: @escaping @Sendable (Data) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws
    func stop() -> Data?
}

final class AudioCaptureEngine: AudioCaptureService, @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private let accumulator = PCMChunkAccumulator(chunkByteSize: 3_200)
    private var configObserver: NSObjectProtocol?

    static var targetFormat: AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    }

    static func availableInputDevices() -> [VoiceAudioDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        return discovery.devices
            .map { VoiceAudioDevice(id: $0.uniqueID, name: $0.localizedName) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func permissionState() -> MicrophonePermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    func start(
        deviceUID: String?,
        onPCMChunk: @escaping @Sendable (Data) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws {
        _ = stop()
        accumulator.reset()

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode

        if let uid = deviceUID?.trimmingCharacters(in: .whitespacesAndNewlines), !uid.isEmpty {
            try? Self.selectInputDevice(uid: uid, on: inputNode)
        }

        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw NSError(
                domain: "SololabVoiceAudio",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "未检测到可用的麦克风输入通道。"]
            )
        }

        let targetFormat = Self.targetFormat
        guard let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            throw NSError(
                domain: "SololabVoiceAudio",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "无法初始化 16kHz PCM 音频转换器。"]
            )
        }

        let accumulator = self.accumulator
        let ratio = targetFormat.sampleRate / hwFormat.sampleRate

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: hwFormat) { buffer, _ in
            let outputFrameCapacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCapacity) else {
                return
            }

            nonisolated(unsafe) var consumed = false
            var convError: NSError?
            let status = converter.convert(to: converted, error: &convError) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, convError == nil, converted.frameLength > 0,
                  let channelData = converted.int16ChannelData else {
                return
            }

            let byteCount = Int(converted.frameLength) * MemoryLayout<Int16>.size
            let pcmData = Data(bytes: channelData[0], count: byteCount)
            let (chunks, level) = accumulator.append(pcmData)
            onLevel(level)
            for chunk in chunks {
                onPCMChunk(chunk)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw NSError(
                domain: "SololabVoiceAudio",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "启动麦克风失败：\(error.localizedDescription)"]
            )
        }

        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            let active = self.engine === audioEngine
            self.lock.unlock()
            if active && !audioEngine.isRunning {
                onError("音频输入设备已变更或断开连接。")
            }
        }

        lock.lock()
        self.engine = audioEngine
        self.configObserver = observer
        lock.unlock()
    }

    func stop() -> Data? {
        lock.lock()
        let activeEngine = engine
        let observer = configObserver
        engine = nil
        configObserver = nil
        lock.unlock()

        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let activeEngine {
            activeEngine.inputNode.removeTap(onBus: 0)
            activeEngine.stop()
            activeEngine.reset()
        }
        return accumulator.flushRemaining()
    }

    private static func selectInputDevice(uid: String, on inputNode: AVAudioInputNode) throws {
        var deviceID = AudioDeviceID(0)
        var cfUID: CFString = uid as CFString
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) { uidPtr in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                UInt32(MemoryLayout<CFString>.size),
                uidPtr,
                &dataSize,
                &deviceID
            )
        }
        guard status == noErr, deviceID != 0 else { return }
        inputNode.withAudioUnit { audioUnit in
            guard let audioUnit else { return }
            _ = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }
    }
}
