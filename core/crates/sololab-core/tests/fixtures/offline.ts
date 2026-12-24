// Loaded only by Pi in a throwaway agent directory. This in-memory provider
// has no HTTP client, SDK imports, model connection, or user configuration.
export default function (pi: any) {
  const cost = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };
  pi.registerProvider("sololab-fixture", {
    api: "sololab-offline",
    baseUrl: "https://offline.invalid",
    apiKey: "offline-placeholder",
    models: [{
      type: "chat", id: "replay", name: "Replay", reasoning: false,
      input: ["text"], cost, contextWindow: 32768, maxTokens: 2048
    }],
    streamSimple(model: any, context: any) {
      const last = context.messages.at(-1);
      const input = typeof last?.content === "string" ? last.content : last?.content?.[0]?.text;
      // These fixed, harmless tool inputs exercise Pi's real tool hooks.
      // "sudo" is a quoted printf argument, never an executable.
      const actions = new Map<string, [string, object]>([
        ["tool:hello", ["hello", { name: "Sololab" }]],
        ["tool:allow", ["bash", { command: "printf '%s' 'sudo' > allowed-marker" }]],
        ["tool:deny", ["bash", { command: "printf '%s' 'sudo' > denied-marker" }]],
        ["tool:protect", ["write", { path: ".env.example", content: "overwritten" }]],
        ["tool:edit", ["edit", { path: "example.swift", oldText: "let n = 1", newText: "let n = 2" }]]
      ]);
      const action = last?.role === "user" ? actions.get(input) : undefined;
      const body = { type: "text", text: "fixture answer" };
      const partial: any = {
        role: "assistant", provider: model.provider, api: model.api, model: model.id,
        content: [], timestamp: Date.now(), stopReason: "stop",
        usage: { input: 8, output: 2, cacheRead: 0, cacheWrite: 0, totalTokens: 10,
                 cost: { ...cost, total: 0 } }
      };
      return {
        async *[Symbol.asyncIterator]() {
          yield { type: "start", partial };
          if (action) {
            const [name, args] = action;
            const call = { type: "toolCall", name, id: name + Date.now(), arguments: args };
            partial.content = [call];
            yield { type: "toolcall_start", contentIndex: 0, partial };
            yield { type: "toolcall_delta", contentIndex: 0, delta: JSON.stringify(args), partial };
            yield { type: "toolcall_end", contentIndex: 0, toolCall: call, partial };
            partial.stopReason = "toolUse";
            yield { type: "done", reason: "toolUse", message: partial };
            return;
          }
          partial.content = [body];
          yield { type: "text_start", contentIndex: 0, partial };
          yield { type: "text_delta", contentIndex: 0, delta: body.text, partial };
          yield { type: "text_end", contentIndex: 0, content: body.text, partial };
          yield { type: "done", reason: "stop", message: partial };
        },
        result: async () => partial
      };
    }
  });
}
