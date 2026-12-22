import Foundation

@MainActor
final class AntigravitySession {
    typealias Object = [String: Any]
    private let chat: Conversation
    private let process = ACPProcess()
    private var directory = ""
    private var sessionID: String?
    private var acceptsResources = false
    private var pendingPrompt: [Object] = []
    private var requestID = 0
    private var method = ""
    private var timeout: Task<Void, Never>?
    private var cancelling = false
    private var tools: [String: Int] = [:]
    private var permissions: [(id: Any, title: String, options: [(label: String, id: String)])] = []
    var onClose: (() -> Void)?

    init(chat: Conversation) { self.chat = chat }

    func start(executable: URL, directory: URL) throws {
        self.directory = directory.path
        process.onLine = { [weak self] in self?.receive($0) }
        process.onFailure = { [weak self] in self?.close($0) }
        try process.start(executable: executable, directory: directory)
    }

    func submit(_ prompt: [Object]) {
        tools.removeAll()
        pendingPrompt = prompt
        if sessionID != nil {
            sendPrompt()
        } else {
            request("initialize", ["protocolVersion": 1, "clientCapabilities": Object()])
        }
    }

    private func sendPrompt() {
        guard let sessionID else { return }
        guard acceptsResources || pendingPrompt.count == 1 else {
            finish("当前 agy 不支持文本附件。")
            return
        }
        request("session/prompt", ["sessionId": sessionID, "prompt": pendingPrompt])
        pendingPrompt = []
    }

    private func write(_ message: Object) {
        var frame = message
        frame["jsonrpc"] = "2.0"
        do {
            var data = try JSONSerialization.data(withJSONObject: frame)
            data.append(10)
            process.write(data)
        } catch {
            close("无法编码 ACP 请求。")
        }
    }

    private func request(_ name: String, _ params: Object) {
        method = name
        requestID += 1
        if name != "session/prompt" { scheduleTimeout(seconds: 30) }
        write(["id": requestID, "method": name, "params": params])
    }

    private func scheduleTimeout(seconds: Int) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.close("Antigravity 未响应，已断开连接。")
        }
    }

    func receive(_ line: String) {
        guard let frame = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object else {
            close("无法解析 Antigravity 的 ACP 响应。")
            return
        }
        if let name = frame["method"] as? String {
            let params = frame["params"] as? Object ?? [:]
            if let id = frame["id"] {
                if name == "session/request_permission" {
                    permission(id, params)
                } else {
                    write(["id": id, "error": ["code": -32601, "message": "Method not supported"]])
                }
            } else if name == "session/update", matches(params), !cancelling,
                      let update = params["update"] as? Object {
                apply(update)
            }
            return
        }
        guard !method.isEmpty, frame["id"] as? Int == requestID else { return }
        timeout?.cancel()
        let completed = method
        method = ""
        if cancelling { finish("已停止"); return }
        if let error = frame["error"] as? Object {
            let message = error["message"] as? String ?? "请求失败"
            let hint = (error["code"] as? Int == -32000) ? "，请先在终端运行 agy login。" : ""
            if completed == "session/prompt" { finish(message + hint) } else { close(message + hint) }
            return
        }
        guard let result = frame["result"] as? Object else { close("ACP 响应缺少结果。"); return }
        switch completed {
        case "initialize":
            guard result["protocolVersion"] as? Int == 1 else { close("需要支持 ACP v1 的 agy。"); return }
            let capabilities = result["agentCapabilities"] as? Object
            acceptsResources = (capabilities?["promptCapabilities"] as? Object)?["embeddedContext"] as? Bool == true
            request("session/new", ["cwd": directory, "mcpServers": [Object]()])
        case "session/new":
            guard let id = result["sessionId"] as? String, !id.isEmpty else {
                close("Antigravity 未返回会话 ID。")
                return
            }
            sessionID = id
            if let models = result["models"] as? Object, let current = models["currentModelId"] as? String {
                let choices = models["availableModels"] as? [Object]
                chat.model = choices?.first { $0["modelId"] as? String == current }?["name"] as? String ?? current
            }
            sendPrompt()
        case "session/prompt":
            switch result["stopReason"] as? String {
            case "end_turn": finish()
            case "cancelled": finish("已停止")
            case "max_tokens", "max_turn_requests": finish("已达到本轮输出限制。")
            default: finish("Antigravity 已结束本轮：\(result["stopReason"] as? String ?? "未知原因")")
            }
        default: break
        }
    }

    private func matches(_ params: Object) -> Bool {
        sessionID != nil && params["sessionId"] as? String == sessionID && method == "session/prompt"
    }

    private func apply(_ update: Object) {
        switch update["sessionUpdate"] as? String {
        case "agent_message_chunk":
            guard let content = update["content"] as? Object, let text = content["text"] as? String,
                  !text.isEmpty else { return }
            let end = chat.blocks.count - (chat.waiting ? 1 : 0)
            if end > 0, case .prose(let previous) = chat.blocks[end - 1] {
                chat.blocks[end - 1] = .prose(previous + text)
            } else {
                chat.blocks.insert(.prose(text), at: end)
            }
        case "tool_call", "tool_call_update":
            guard let id = update["toolCallId"] as? String else { return }
            let index = tools[id] ?? (chat.blocks.count - (chat.waiting ? 1 : 0))
            var title = "工具调用", status = "pending", detail = ""
            if tools[id] != nil, case .activity(_, let name, let state, let body) = chat.blocks[index] {
                (title, status, detail) = (name, state, body)
            }
            let block = Block.activity("wrench", update["title"] as? String ?? title,
                                       update["status"] as? String ?? status, Self.details(update) ?? detail)
            if tools[id] == nil {
                chat.blocks.insert(block, at: index)
                tools[id] = index
            } else {
                chat.blocks[index] = block
            }
        default: break
        }
    }

    private static func details(_ call: Object) -> String? {
        let parts = (call["content"] as? [Object] ?? []).compactMap { ($0["content"] as? Object)?["text"] as? String }
        if !parts.isEmpty { return parts.joined(separator: "\n") }
        guard let raw = call["rawInput"] ?? call["rawOutput"],
              let data = try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .fragmentsAllowed]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func permission(_ id: Any, _ params: Object) {
        guard matches(params), !cancelling, let call = params["toolCall"] as? Object,
              let options = params["options"] as? [Object], !options.isEmpty else {
            deny(id)
            return
        }
        var choices: [(String, String)] = []
        for option in options {
            guard let label = option["name"] as? String, let key = option["optionId"] as? String else {
                deny(id)
                return
            }
            choices.append((label, key))
        }
        if Set(choices.map { $0.0 }).count != choices.count {
            choices = choices.map { ("\($0.0) (\($0.1))", $0.1) }
        }
        let title = [call["title"] as? String ?? "请求权限", Self.details(call)].compactMap { $0 }.joined(separator: "\n")
        permissions.append((id, title, choices))
        if permissions.count == 1 { showPermission() }
    }

    private func showPermission() {
        if let next = permissions.first {
            chat.blocks.append(.question(next.title, next.options.map(\.label)))
        }
    }

    func answer(_ choice: String) {
        guard let first = permissions.first, chat.waiting,
              let option = first.options.first(where: { $0.label == choice }) else { return }
        permissions.removeFirst()
        chat.blocks.removeLast()
        chat.blocks.append(.note("\(first.title) · \(choice)"))
        write(["id": first.id, "result": ["outcome": ["outcome": "selected", "optionId": option.id]]])
        showPermission()
    }

    private func deny(_ id: Any) {
        write(["id": id, "result": ["outcome": ["outcome": "cancelled"]]])
    }

    func cancel() {
        guard chat.running, !cancelling else { return }
        guard let sessionID else { close("已停止"); return }
        cancelling = true
        for permission in permissions { deny(permission.id) }
        permissions.removeAll()
        if chat.waiting { chat.blocks.removeLast() }
        write(["method": "session/cancel", "params": ["sessionId": sessionID]])
        scheduleTimeout(seconds: 5)
    }

    private func finish(_ message: String? = nil) {
        timeout?.cancel()
        if !pendingPrompt.isEmpty, chat.draft.isEmpty, case let .prompt(text, _) = chat.blocks.last {
            chat.draft = text
            chat.files = pendingPrompt.compactMap { block in
                guard let resource = block["resource"] as? Object, let uri = resource["uri"] as? String else { return nil }
                return URL(string: uri)?.path
            }
            chat.blocks.removeLast()
        }
        pendingPrompt = []
        if chat.waiting { chat.blocks.removeLast() }
        permissions.removeAll()
        chat.running = false
        cancelling = false
        if let message { chat.blocks.append(.note(message)) }
    }

    func close(_ message: String? = nil) {
        process.close()
        finish(message)
        onClose?()
        onClose = nil
    }
}
