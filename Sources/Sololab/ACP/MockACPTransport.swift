import Foundation

/// High-fidelity Mock ACP engine that simulates realistic reasoning streams,
/// multi-step plans, tool calls with diffs, and interactive permission approvals.
actor MockACPTransport: ACPTransport {
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingPermissions: [UUID: CheckedContinuation<PermissionDecision, Never>] = [:]
    private var sessionAutoApproved: Set<UUID> = []

    nonisolated func runTurn(
        sessionId: UUID,
        profile: ACPAgentProfile,
        prompt: String,
        workspacePath: String,
        contextFiles: [String]
    ) -> AsyncThrowingStream<ACPSessionEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.executeSimulatedTurn(
                    sessionId: sessionId,
                    profile: profile,
                    prompt: prompt,
                    workspacePath: workspacePath,
                    contextFiles: contextFiles,
                    continuation: continuation
                )
            }
            Task {
                await self.registerTask(task, for: sessionId)
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func resolvePermission(requestId: UUID, decision: PermissionDecision) async {
        if let continuation = pendingPermissions.removeValue(forKey: requestId) {
            continuation.resume(returning: decision)
        }
    }

    func cancelTurn(sessionId: UUID) async {
        if let task = activeTasks.removeValue(forKey: sessionId) {
            task.cancel()
        }
        // Unblock any pending permission wait for clean cancellation
        let pending = pendingPermissions
        pendingPermissions.removeAll()
        for (_, cont) in pending {
            cont.resume(returning: .deny)
        }
    }

    private func registerTask(_ task: Task<Void, Never>, for sessionId: UUID) {
        activeTasks[sessionId]?.cancel()
        activeTasks[sessionId] = task
    }

    private func clearTask(for sessionId: UUID) {
        activeTasks.removeValue(forKey: sessionId)
    }

    private func waitForPermission(requestId: UUID) async -> PermissionDecision {
        await withCheckedContinuation { continuation in
            pendingPermissions[requestId] = continuation
        }
    }

    private func isSessionAutoApproved(_ sessionId: UUID) -> Bool {
        sessionAutoApproved.contains(sessionId)
    }

    private func markSessionAutoApproved(_ sessionId: UUID) {
        sessionAutoApproved.insert(sessionId)
    }

    // MARK: - Simulation Script Execution

    private func executeSimulatedTurn(
        sessionId: UUID,
        profile: ACPAgentProfile,
        prompt: String,
        workspacePath: String,
        contextFiles: [String],
        continuation: AsyncThrowingStream<ACPSessionEvent, Error>.Continuation
    ) async {
        defer {
            clearTask(for: sessionId)
        }

        let scenario = buildScenario(for: profile, prompt: prompt, workspacePath: workspacePath, contextFiles: contextFiles)
        let turnStart = Date()
        continuation.yield(.turnStarted(turnId: UUID()))

        var plan = scenario.planSteps
        if !plan.isEmpty {
            plan[0].status = .inProgress
            continuation.yield(.planUpdated(plan))
        }

        // 1. Stream reasoning / thoughts
        let thoughtStart = Date()
        for chunk in tokenize(scenario.thoughtText, chunkSize: 18) {
            if Task.isCancelled {
                continuation.yield(.turnCancelled)
                continuation.finish()
                return
            }
            continuation.yield(.thoughtDelta(chunk))
            try? await Task.sleep(nanoseconds: UInt64.random(in: 24_000_000...52_000_000))
        }
        let thoughtDuration = Date().timeIntervalSince(thoughtStart)
        continuation.yield(.thoughtFinished(durationSeconds: max(0.6, thoughtDuration)))

        // 2. Execute tool call timeline
        for (index, spec) in scenario.tools.enumerated() {
            if Task.isCancelled {
                continuation.yield(.turnCancelled)
                continuation.finish()
                return
            }

            if index < plan.count {
                if index > 0 { plan[index - 1].status = .completed }
                plan[index].status = .inProgress
                continuation.yield(.planUpdated(plan))
            }

            var call = ACPToolCall(
                title: spec.title,
                kind: spec.kind,
                status: spec.requiresApproval && !isSessionAutoApproved(sessionId) ? .awaitingApproval : .running,
                targetPath: spec.targetPath,
                commandPreview: spec.commandPreview,
                outputPreview: nil,
                addedLines: nil,
                removedLines: nil,
                durationMs: nil
            )
            continuation.yield(.toolCallStarted(call))

            var approved = true
            if spec.requiresApproval && !isSessionAutoApproved(sessionId) {
                let request = ACPPermissionRequest(
                    toolCallId: call.id,
                    title: spec.approvalTitle ?? "Run local command",
                    command: spec.commandPreview ?? spec.title,
                    reason: spec.approvalReason ?? "Verify build and test assertions inside the workspace.",
                    risk: .medium
                )
                continuation.yield(.permissionRequested(request))
                let decision = await waitForPermission(requestId: request.id)

                if Task.isCancelled {
                    continuation.yield(.turnCancelled)
                    continuation.finish()
                    return
                }

                continuation.yield(.permissionResolved(requestId: request.id, decision: decision))
                switch decision {
                case .allowOnce:
                    call.status = .running
                    continuation.yield(.toolCallUpdated(call))
                case .allowSession:
                    markSessionAutoApproved(sessionId)
                    call.status = .running
                    continuation.yield(.toolCallUpdated(call))
                case .deny:
                    approved = false
                    call.status = .denied
                    call.outputPreview = "Execution skipped by user."
                    continuation.yield(.toolCallUpdated(call))
                }
            }

            if approved {
                let stepDelayMs = Int.random(in: 360...780)
                try? await Task.sleep(nanoseconds: UInt64(stepDelayMs) * 1_000_000)
                if Task.isCancelled {
                    continuation.yield(.turnCancelled)
                    continuation.finish()
                    return
                }
                call.status = .completed
                call.outputPreview = spec.outputPreview
                call.addedLines = spec.addedLines
                call.removedLines = spec.removedLines
                call.durationMs = stepDelayMs
                continuation.yield(.toolCallUpdated(call))
            }
        }

        // Mark all plan steps complete before final answer
        if !plan.isEmpty {
            for i in plan.indices {
                plan[i].status = .completed
            }
            continuation.yield(.planUpdated(plan))
        }

        // 3. Stream rich Markdown response token by token
        var emittedTokens = 0
        let inputTokens = max(180, prompt.count * 4 + contextFiles.count * 260)
        for chunk in tokenize(scenario.responseMarkdown, chunkSize: 10) {
            if Task.isCancelled {
                continuation.yield(.turnCancelled)
                continuation.finish()
                return
            }
            continuation.yield(.messageDelta(chunk))
            emittedTokens += max(2, chunk.count / 3)
            let elapsedMs = Int(Date().timeIntervalSince(turnStart) * 1000)
            continuation.yield(.usageUpdated(inputTokens: inputTokens, outputTokens: emittedTokens, latencyMs: elapsedMs))
            try? await Task.sleep(nanoseconds: UInt64.random(in: 14_000_000...32_000_000))
        }

        continuation.yield(.turnCompleted)
        continuation.finish()
    }

    // MARK: - Scenario Generator

    private struct ToolSpec {
        let title: String
        let kind: ACPToolKind
        let targetPath: String?
        let commandPreview: String?
        let outputPreview: String
        let addedLines: Int?
        let removedLines: Int?
        let requiresApproval: Bool
        let approvalTitle: String?
        let approvalReason: String?
    }

    private struct Scenario {
        let planSteps: [ACPPlanStep]
        let thoughtText: String
        let tools: [ToolSpec]
        let responseMarkdown: String
    }

    private func buildScenario(
        for profile: ACPAgentProfile,
        prompt: String,
        workspacePath: String,
        contextFiles: [String]
    ) -> Scenario {
        let lower = prompt.lowercased()
        let wantsApproval = lower.contains("test") || lower.contains("build") || lower.contains("run") || lower.contains("批准") || lower.contains("权限") || lower.contains("运行") || lower.contains("重构") || lower.contains("refactor")
        let focusHint = contextFiles.first ?? "Sources/Sololab/Views/SessionPaneView.swift"
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortTopic = trimmedPrompt.count > 44 ? String(trimmedPrompt.prefix(44)) + "…" : trimmedPrompt

        switch profile.name {
        case "Codex CLI":
            return Scenario(
                planSteps: [
                    ACPPlanStep(title: "Inspect workspace targets", detail: workspacePath),
                    ACPPlanStep(title: "Audit concurrency & ACP process lifecycle", detail: focusHint),
                    ACPPlanStep(title: "Run verification check", detail: "swift test --parallel")
                ],
                thoughtText: "Mapping the prompt (\(shortTopic)) to actor-isolated ACP stdio framing. Need bounded line buffering on stdout pipes, deterministic cancellation on SIGTERM, and zero main-actor blocking during high-frequency token streams.",
                tools: [
                    ToolSpec(
                        title: "Read ACPTransport.swift",
                        kind: .read,
                        targetPath: "Sources/Sololab/ACP/ACPTransport.swift",
                        commandPreview: nil,
                        outputPreview: "protocol ACPTransport: Sendable — 3 async entry points verified (runTurn, resolvePermission, cancelTurn).",
                        addedLines: nil,
                        removedLines: nil,
                        requiresApproval: false,
                        approvalTitle: nil,
                        approvalReason: nil
                    ),
                    ToolSpec(
                        title: "Run swift test --filter ACP",
                        kind: .execute,
                        targetPath: workspacePath,
                        commandPreview: "swift test --filter ACPFramingTests",
                        outputPreview: "Test Suite 'ACPFramingTests' passed in 0.142s (6 assertions, 0 warnings).",
                        addedLines: nil,
                        removedLines: nil,
                        requiresApproval: wantsApproval,
                        approvalTitle: "Approve workspace test command",
                        approvalReason: "Codex CLI wants to run `swift test` to verify ACP JSON-RPC framing & cancellation."
                    )
                ],
                responseMarkdown: """
                ### Systems Assessment (`codex-acp`)

                For **"\(shortTopic)"**, I recommend keeping the ACP transport layer strictly isolated behind an `actor` so multiple local CLIs can stream concurrently without starving SwiftUI's frame budget:

                - **NDJSON Stdio Framing**: Drain `FileHandle.bytes.lines` off the main thread and batch token deltas on a ~16ms frame cadence (60fps) before emitting to `@MainActor`.
                - **Graceful Cancellation**: Send ACP `session/cancel` first, then escalate to `SIGTERM` after 400ms if a subprocess stalls.
                - **Zero-copy Permission Gate**: Suspend tool execution via `CheckedContinuation` until the inline approval card commits.

                ```swift
                actor StdioACPProcess {
                    func dispatch(_ request: JSONRPCRequest) async throws {
                        var payload = try encoder.encode(request)
                        payload.append(0x0A) // NDJSON delimiter
                        try stdinHandle.write(contentsOf: payload)
                    }
                }
                ```

                Ready to wire this into `LocalStdioACPTransport` whenever you switch a profile from **Mock ACP** to **Local CLI**.
                """
            )

        case "Gemini CLI":
            return Scenario(
                planSteps: [
                    ACPPlanStep(title: "Synthesize cross-file context", detail: "\(max(1, contextFiles.count)) pinned references"),
                    ACPPlanStep(title: "Evaluate spatial layout & information hierarchy", detail: "Focus / Split / Grid"),
                    ACPPlanStep(title: "Draft refined proposal", detail: "Design & architecture notes")
                ],
                thoughtText: "Reviewing '\(shortTopic)' across the full workbench surface. Balancing information density in Split Compare mode requires keeping secondary chrome quiet (low-opacity hairlines, translucent sidebar) so streaming text stays effortless to scan across 2–3 columns.",
                tools: [
                    ToolSpec(
                        title: "Search design tokens & springs",
                        kind: .search,
                        targetPath: "Sources/Sololab/DesignSystem/",
                        commandPreview: "rg 'SololabMotion|SololabPalette' Sources/",
                        outputPreview: "Found 4 calibrated spring curves (snappy, fluid, tactile, gentle) and adaptive Light/Dark surface tokens.",
                        addedLines: nil,
                        removedLines: nil,
                        requiresApproval: false,
                        approvalTitle: nil,
                        approvalReason: nil
                    ),
                    ToolSpec(
                        title: "Compare layout geometry",
                        kind: .read,
                        targetPath: focusHint,
                        commandPreview: nil,
                        outputPreview: "Analyzed scroll-edge fade mask, concentric corner radii (18pt composer → 10pt inner controls), and tabular counters.",
                        addedLines: nil,
                        removedLines: nil,
                        requiresApproval: false,
                        approvalTitle: nil,
                        approvalReason: nil
                    )
                ],
                responseMarkdown: """
                ### Architecture & UX Synthesis (`gemini --experimental-acp`)

                Looking holistically at **"\(shortTopic)"**, three details elevate a multi-agent workbench from "chat wrapper" to a calm macOS instrument:

                1. **Quiet Chrome, Vivid State**: Keep surfaces calibrated neutral (`#F8F8F7` light / `#131315` dark) and reserve color exclusively for *meaning* — agent identity dots, active streaming breath, and amber permission prompts.
                2. **Parallel Scanability**: In **Split Compare** and **Mission Grid**, align tabular timers (`monospacedDigit`) and tool pills on a shared baseline so your eye compares progress across Claude, Codex, and Gemini effortlessly.
                3. **Zero-Latency Keyboard Flow**: Keep `⌘K` Command Palette completely unanimated on open/close so power users never wait on chrome.

                ```swift
                // Critically damped morph: fast, interruptible, zero overshoot
                withAnimation(SololabMotion.fluid) {
                    store.layoutMode = .split
                }
                ```

                Want me to compare two alternative inspector layouts side-by-side?
                """
            )

        case "OpenCode":
            return Scenario(
                planSteps: [
                    ACPPlanStep(title: "Scan local workspace entry points", detail: workspacePath),
                    ACPPlanStep(title: "Draft minimal patch", detail: focusHint)
                ],
                thoughtText: "Fast path for '\(shortTopic)': keeping implementation tight, modular, and easy to iterate on locally without adding third-party dependencies.",
                tools: [
                    ToolSpec(
                        title: "Patch interaction polish",
                        kind: .edit,
                        targetPath: focusHint,
                        commandPreview: nil,
                        outputPreview: "Applied tactile button scale (0.97) and blur-bridged state swap on composer Send/Stop button.",
                        addedLines: 18,
                        removedLines: 5,
                        requiresApproval: false,
                        approvalTitle: nil,
                        approvalReason: nil
                    )
                ],
                responseMarkdown: """
                ### Quick Iteration (`opencode acp`)

                Trimmed approach for **"\(shortTopic)"**:

                - Keep every interactive control responsive on **pointer-down** (`scaleEffect(0.97)` with `0.20s` tactile spring).
                - Use `.contentTransition(.numericText())` on elapsed seconds and token counters so numbers roll smoothly instead of jittering.
                - Keep the ACP command registry editable live so you can plug in any custom binary (`opencode acp`, `aider`, internal wrappers) in seconds.

                ```bash
                # Example custom ACP entry in Agent Registry
                opencode acp --model local/qwen3-coder
                ```
                """
            )

        default:
            // Claude Code & Custom Agents
            return Scenario(
                planSteps: [
                    ACPPlanStep(title: "Inspect active context & view hierarchy", detail: focusHint),
                    ACPPlanStep(title: "Refine SwiftUI motion & tactile transitions", detail: "Critically damped springs"),
                    ACPPlanStep(title: "Validate build & interaction states", detail: "Light + Dark parity")
                ],
                thoughtText: "Thinking through '\(shortTopic)'. I want the interaction to feel unmistakably macOS-native: translucent sidebar depth, concentric radii, critically damped springs that stay interruptible mid-flight, and subtle specular highlights in dark mode without any visual clutter.",
                tools: [
                    ToolSpec(
                        title: "Read \(URL(fileURLWithPath: focusHint).lastPathComponent)",
                        kind: .read,
                        targetPath: focusHint,
                        commandPreview: nil,
                        outputPreview: "Loaded 214 lines — inspected message stream layout, disclosure transitions, and floating composer geometry.",
                        addedLines: nil,
                        removedLines: nil,
                        requiresApproval: false,
                        approvalTitle: nil,
                        approvalReason: nil
                    ),
                    ToolSpec(
                        title: "Edit MotionTokens.swift",
                        kind: .edit,
                        targetPath: "Sources/Sololab/DesignSystem/MotionTokens.swift",
                        commandPreview: nil,
                        outputPreview: "Refined spring response curves and added accessibilityReduceMotion crossfade fallbacks.",
                        addedLines: 34,
                        removedLines: 9,
                        requiresApproval: false,
                        approvalTitle: nil,
                        approvalReason: nil
                    ),
                    ToolSpec(
                        title: "Verify SwiftPM build",
                        kind: .execute,
                        targetPath: workspacePath,
                        commandPreview: "swift build --target Sololab",
                        outputPreview: "Build complete! (1.84s) — 0 errors, 0 strict concurrency warnings.",
                        addedLines: nil,
                        removedLines: nil,
                        requiresApproval: wantsApproval,
                        approvalTitle: "Run SwiftPM build verification",
                        approvalReason: "\(profile.name) requests permission to verify the target compiles cleanly."
                    )
                ],
                responseMarkdown: """
                ### Craft Plan (`\(profile.commandLinePreview)`)

                I've mapped out **"\(shortTopic)"** with a focus on tactile macOS responsiveness and clean separation from the ACP protocol layer:

                - **Interruptible Physics**: Transitions use critically damped springs (`response: 0.24–0.34, dampingFraction: 0.94–1.0`) so toggling Split mode, expanding Thought chains, or dismissing the Inspector never feels stiff or bouncy.
                - **Scroll-Edge Depth**: Instead of hard `1pt` dividers above the floating composer, a soft canvas fade mask lets conversation content dissolve smoothly beneath the glass input dock.
                - **Multi-Agent Flow**: Switch to **Split** to run multiple ACP agents side-by-side with Broadcast Prompt, or open **Grid** to monitor every streaming agent in real time.

                ```swift
                struct TactileComposerDock: View {
                    var body: some View {
                        // Concentric 18pt outer shell + 10pt inner action controls
                        RoundedRectangle(cornerRadius: SololabMetrics.composerRadius, style: .continuous)
                            .fill(SololabPalette.composerBackground)
                    }
                }
                ```

                Try typing a prompt with **"run test"** or **"运行测试"** to experience the interactive ACP permission approval card inline, or switch to **Split** mode to broadcast to two agents at once.
                """
            )
        }
    }

    private func tokenize(_ text: String, chunkSize: Int) -> [String] {
        var result: [String] = []
        var idx = text.startIndex
        while idx < text.endIndex {
            let next = text.index(idx, offsetBy: chunkSize, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[idx..<next]))
            idx = next
        }
        return result
    }
}
