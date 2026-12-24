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
}
