// A Pi extension installed only in the isolated acceptance fixture.
// The harness sees only ACP permissions and notifications.
export default function (pi: any) {
  pi.registerCommand("fixture-dialog", {
    description: "Check extension UI routing",
    handler: async (arg: string, ctx: any) => {
      let answer: unknown;
      switch (arg) {
        case "select":
          answer = await ctx.ui.select("Choose a release", ["alpha", "beta", "beta 2"]);
          break;
        case "confirm":
          answer = await ctx.ui.confirm("Change this example?", "This is a fixture only.");
          break;
        case "input":
          answer = await ctx.ui.input("Write a name");
          break;
        case "editor":
          answer = await ctx.ui.editor("Edit a name", "fixture");
          break;
        case "custom":
          answer = await ctx.ui.custom((_tui: any, _theme: any, _keys: any, done: any) => {
            done("unexpected TUI");
            return { render: () => [] };
          });
          break;
      }
      ctx.ui.notify("fixture " + arg + " returned " + String(answer), "info");
    },
  });

  // Opaque entry handles stay inside Pi. Sololab only observes ACP traffic.
  let mark: string | undefined;
  pi.registerCommand("fixture-branch", {
    description: "Exercise Pi branch changes",
    handler: async (arg: string, ctx: any) => {
      if (arg === "mark") {
        mark = ctx.sessionManager.getLeafId();
        ctx.ui.notify(mark ? "fixture marked" : "no entry", "info");
        return;
      }
      if (arg === "new") {
        await ctx.newSession({
          withSession: async (next: any) => { await next.sendUserMessage("new branch"); },
        });
      } else if (mark && arg === "tree") {
        const result = await ctx.navigateTree(mark, { summarize: false });
        if (!result.cancelled) await pi.sendUserMessage("tree branch");
      } else if (mark && arg === "switch") {
        // The two handles stay inside this Pi process. Only the final
        // destination emits a response, after both switches have finished.
        const original = ctx.sessionManager.getSessionFile();
        await ctx.fork(mark, {
          position: "at",
          withSession: async (copy: any) => {
            const destination = copy.sessionManager.getSessionFile();
            await copy.switchSession(original, {
              withSession: async (source: any) => {
                await source.switchSession(destination, {
                  withSession: async (active: any) => {
                    active.ui.notify("fixture switched", "info");
                    await active.sendUserMessage("switch branch");
                  },
                });
              },
            });
          },
        });
      } else if (mark && arg === "fork") {
        await ctx.fork(mark, {
          position: "at",
          withSession: async (next: any) => { await next.sendUserMessage("forked branch"); },
        });
      }
    },
  });
}
