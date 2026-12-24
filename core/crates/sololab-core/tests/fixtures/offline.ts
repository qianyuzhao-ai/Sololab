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
