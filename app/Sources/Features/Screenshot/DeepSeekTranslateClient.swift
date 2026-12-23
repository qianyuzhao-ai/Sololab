import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct EncodedTranslationImage: Equatable, Sendable {
    let mimeType: String
    let data: Data
    let width: Int
    let height: Int

    var dataURI: String {
        "data:\(mimeType);base64,\(data.base64EncodedString())"
    }
}

enum ImageEncodingError: LocalizedError, Equatable, Sendable {
    case resizeFailed
    case encodeFailed

    var errorDescription: String? {
        switch self {
        case .resizeFailed: "缩放截图用于视觉识别时失败。"
        case .encodeFailed: "编码截图图像数据失败。"
        }
    }
}

/// Prepares a redacted screenshot crop for DeepSeek Flash vision translation:
/// caps long edge to 2048px and prefers lossless PNG, falling back to JPEG (0.88) above 1.5 MiB.
enum ImageRedactionEncoder {
    static let defaultMaxLongEdge = 2048
    static let defaultMaxPNGBytes = 1_500_000
    static let defaultJPEGQuality: CGFloat = 0.88

    static func encodeForTranslation(
        _ image: CGImage,
        maxLongEdge: Int = defaultMaxLongEdge,
        maxPNGBytes: Int = defaultMaxPNGBytes,
        jpegQuality: CGFloat = defaultJPEGQuality
    ) throws -> EncodedTranslationImage {
        let prepared = try downscaleIfNeeded(image, maxLongEdge: maxLongEdge)
        let pngData = try encode(prepared, type: .png, quality: nil)
        if pngData.count <= maxPNGBytes {
            return EncodedTranslationImage(
                mimeType: "image/png",
                data: pngData,
                width: prepared.width,
                height: prepared.height
            )
        }

        let jpegData = try encode(prepared, type: .jpeg, quality: jpegQuality)
        return EncodedTranslationImage(
            mimeType: "image/jpeg",
            data: jpegData,
            width: prepared.width,
            height: prepared.height
        )
    }

    static func encodePNG(_ image: CGImage) throws -> Data {
        try encode(image, type: .png, quality: nil)
    }

    static func downscaleIfNeeded(_ image: CGImage, maxLongEdge: Int) throws -> CGImage {
        let longEdge = max(image.width, image.height)
        guard longEdge > maxLongEdge, maxLongEdge > 0 else {
            return image
        }

        let ratio = CGFloat(maxLongEdge) / CGFloat(longEdge)
        let targetWidth = max(1, Int(round(CGFloat(image.width) * ratio)))
        let targetHeight = max(1, Int(round(CGFloat(image.height) * ratio)))
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ImageEncodingError.resizeFailed
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let resized = context.makeImage() else {
            throw ImageEncodingError.resizeFailed
        }
        return resized
    }

    private static func encode(_ image: CGImage, type: UTType, quality: CGFloat?) throws -> Data {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            type.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageEncodingError.encodeFailed
        }

        var options: [CFString: Any] = [:]
        if let quality {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(destination, image, options.isEmpty ? nil : options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageEncodingError.encodeFailed
        }
        return mutableData as Data
    }
}

// MARK: - DeepSeek Flash Vision API Client

enum DeepSeekTranslateError: LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case invalidAPIKey
    case insufficientBalance
    case rateLimited
    case httpError(statusCode: Int, message: String)
    case networkError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "尚未配置 DeepSeek API Key。"
        case .invalidAPIKey:
            return "DeepSeek API Key 无效或已过期，请检查后重试。"
        case .insufficientBalance:
            return "DeepSeek 账户余额不足，请充值后重试。"
        case .rateLimited:
            return "DeepSeek API 请求过于频繁，请稍后重试。"
        case .httpError(let code, let message):
            return message.isEmpty ? "DeepSeek API 返回错误（HTTP \(code)）。" : "DeepSeek API 错误（\(code)）：\(message)"
        case .networkError(let detail):
            return "网络连接中断：\(detail)"
        case .invalidResponse:
            return "未能解析 DeepSeek API 返回数据。"
        }
    }
}

struct DeepSeekTranslateConfig: Equatable, Sendable {
    let apiKey: String
    let targetLanguage: ScreenshotTranslationLanguage
    let displayMode: ScreenshotTranslationDisplayMode
    let preserveTerms: [String]
}

enum DeepSeekTranslateEvent: Equatable, Sendable {
    case delta(String)
    case completed(usage: DeepSeekUsage?, finishReason: String?)
}

enum DeepSeekSSEChunk: Equatable, Sendable {
    case delta(String)
    case usage(DeepSeekUsage)
    case finish(reason: String, usage: DeepSeekUsage?)
    case done
}

enum DeepSeekSSEParser {
    private struct Envelope: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
            }
            let delta: Delta?
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case delta
                case finishReason = "finish_reason"
            }
        }

        let choices: [Choice]?
        let usage: DeepSeekUsage?
    }

    static func parseLine(_ rawLine: String) -> [DeepSeekSSEChunk] {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return [] }
        let payload = trimmed.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return [] }
        if payload == "[DONE]" {
            return [.done]
        }

        guard let data = payload.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            return []
        }

        var chunks: [DeepSeekSSEChunk] = []
        if let choice = envelope.choices?.first {
            if let content = choice.delta?.content, !content.isEmpty {
                chunks.append(.delta(content))
            }
            if let finishReason = choice.finishReason, !finishReason.isEmpty {
                chunks.append(.finish(reason: finishReason, usage: envelope.usage))
                return chunks
            }
        }
        if let usage = envelope.usage {
            chunks.append(.usage(usage))
        }
        return chunks
    }
}

protocol DeepSeekTranslateService: Sendable {
    func streamTranslate(
        image: EncodedTranslationImage,
        config: DeepSeekTranslateConfig
    ) -> AsyncThrowingStream<DeepSeekTranslateEvent, Error>

    func testConnection(apiKey: String) async -> Result<Void, DeepSeekTranslateError>
}

final class DeepSeekTranslateClient: DeepSeekTranslateService, @unchecked Sendable {
    static let modelID = "deepseek-flash"
    static let defaultEndpoint = URL(string: "https://api.deepseek.com/chat/completions")!

    private let endpoint: URL
    private let session: URLSession

    init(endpoint: URL = DeepSeekTranslateClient.defaultEndpoint, session: URLSession = .shared) {
        self.endpoint = endpoint
        self.session = session
    }

    static func buildSystemPrompt(preserveTerms: [String]) -> String {
        var prompt = """
        你是面向开发者的精准屏幕视觉翻译助手。请识别图片中的文字并翻译为用户指定的目标语言。
        输出规则：
        1. 保留原文的段落层级、列表结构与表格对齐（可使用简洁 Markdown）；
        2. 代码块、CLI 命令、函数/变量名、API 字段、文件路径与错误码保持原样，不强行翻译；
        3. 若图中文字主要已是目标语言，请准确提取原文，并对其中关键报错或技术术语补充不超过 3 行的简明解释；
        4. 若图中无任何可识别文字，仅回复「未检测到可翻译的文字」；
        5. 直接输出译文正文，不要包含「好的」「以下是翻译」等寒暄前缀。
        """
        let cleanedTerms = preserveTerms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleanedTerms.isEmpty {
            prompt += "\n6. 以下专有名词或内部术语请保持原文不翻译：\(cleanedTerms.joined(separator: "、"))。"
        }
        return prompt
    }

    static func buildUserInstruction(
        targetLanguage: ScreenshotTranslationLanguage,
        displayMode: ScreenshotTranslationDisplayMode
    ) -> String {
        switch displayMode {
        case .translationOnly:
            return "目标语言：\(targetLanguage.promptDescription)。展示模式：仅输出译文。"
        case .bilingual:
            return "目标语言：\(targetLanguage.promptDescription)。展示模式：原文与译文逐段对照（每段先以 `> ` 引用原文，再另起一行给出对应译文）。"
        }
    }

    static func buildRequestBody(
        image: EncodedTranslationImage,
        config: DeepSeekTranslateConfig
    ) throws -> Data {
        let payload: [String: Any] = [
            "model": modelID,
            "stream": true,
            "stream_options": ["include_usage": true],
            "temperature": 0.1,
            "max_tokens": 4096,
            "thinking": ["type": "disabled"],
            "messages": [
                [
                    "role": "system",
                    "content": buildSystemPrompt(preserveTerms: config.preserveTerms)
                ],
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "image_url",
                            "image_url": ["url": image.dataURI]
                        ],
                        [
                            "type": "text",
                            "text": buildUserInstruction(
                                targetLanguage: config.targetLanguage,
                                displayMode: config.displayMode
                            )
                        ]
                    ]
                ]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [])
    }

    func streamTranslate(
        image: EncodedTranslationImage,
        config: DeepSeekTranslateConfig
    ) -> AsyncThrowingStream<DeepSeekTranslateEvent, Error> {
        let endpoint = self.endpoint
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedKey.isEmpty else {
                        throw DeepSeekTranslateError.missingAPIKey
                    }

                    var request = URLRequest(url: endpoint)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 25
                    request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.httpBody = try Self.buildRequestBody(image: image, config: config)

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw DeepSeekTranslateError.invalidResponse
                    }

                    guard (200..<300).contains(http.statusCode) else {
                        var errorBody = Data()
                        for try await byte in bytes {
                            errorBody.append(byte)
                            if errorBody.count >= 8192 { break }
                        }
                        throw Self.mapHTTPError(statusCode: http.statusCode, body: errorBody)
                    }

                    var latestUsage: DeepSeekUsage?
                    var latestFinishReason: String?
                    var finished = false

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        let chunks = DeepSeekSSEParser.parseLine(line)
                        for chunk in chunks {
                            switch chunk {
                            case .delta(let text):
                                continuation.yield(.delta(text))
                            case .usage(let usage):
                                latestUsage = usage
                            case .finish(let reason, let usage):
                                latestFinishReason = reason
                                if let usage { latestUsage = usage }
                            case .done:
                                finished = true
                                continuation.yield(.completed(usage: latestUsage, finishReason: latestFinishReason))
                            }
                        }
                        if finished { break }
                    }

                    if !finished && !Task.isCancelled {
                        continuation.yield(.completed(usage: latestUsage, finishReason: latestFinishReason))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as DeepSeekTranslateError {
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: DeepSeekTranslateError.networkError(error.localizedDescription))
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func testConnection(apiKey: String) async -> Result<Void, DeepSeekTranslateError> {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return .failure(.missingAPIKey)
        }

        let payload: [String: Any] = [
            "model": Self.modelID,
            "stream": false,
            "max_tokens": 1,
            "thinking": ["type": "disabled"],
            "messages": [
                ["role": "user", "content": "ping"]
            ]
        ]

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 12
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                return .failure(Self.mapHTTPError(statusCode: http.statusCode, body: data))
            }
            return .success(())
        } catch {
            return .failure(.networkError(error.localizedDescription))
        }
    }

    static func mapHTTPError(statusCode: Int, body: Data) -> DeepSeekTranslateError {
        let detail = extractErrorMessage(from: body)
        switch statusCode {
        case 401:
            return .invalidAPIKey
        case 402:
            return .insufficientBalance
        case 429:
            return .rateLimited
        default:
            return .httpError(statusCode: statusCode, message: detail)
        }
    }

    private static func extractErrorMessage(from data: Data) -> String {
        struct ErrorEnvelope: Decodable {
            struct Inner: Decodable {
                let message: String?
            }
            let error: Inner?
            let message: String?
        }
        if let decoded = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            if let message = decoded.error?.message, !message.isEmpty { return message }
            if let message = decoded.message, !message.isEmpty { return message }
        }
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(200)
            .description ?? ""
    }
}
