#!/usr/bin/env python3
"""Synthetic stdio ACP peer for session tests. No external agent is started."""
import json
import os
from pathlib import Path
import sys
import time


def send(**frame):
    print(json.dumps(dict(jsonrpc="2.0", **frame)), flush=True)


def update(kind, **fields):
    send(method="session/update", params=dict(sessionId=session_id, update=dict(sessionUpdate=kind, **fields)))


def message(text):
    update("agent_message_chunk", content=dict(type="text", text=text))


def models(active="alpha/0"):
    choices = [dict(value=f"{['alpha', 'beta', 'gamma'][i % 3]}/{i}") for i in range(60)]
    configs = [dict(id="model", currentValue=active, options=choices)]
    if active != "alpha/3":
        level = "high" if active == "alpha/0" else "low"
        configs.append(dict(id="thought_level", currentValue=level,
                            options=[dict(value=level, name=f"Thinking: {level}")]))
    return configs


assert os.environ["PI_SKIP_VERSION_CHECK"] == "1"
root = Path(__file__).parent.resolve()
if Path.cwd().is_relative_to(root) and (Path.cwd() / "project-id").exists():
    root = Path.cwd()
project = root / "project-id"
session_id = project.read_text() if project.exists() else "s"
factor = 3 if session_id == "beta" else 1
last_cwd = None
environment = "Pi environment"
if (root / "commands").exists():
    environment += "\n## Prompts\n- /explain\n"
turn = 0
last = ""
pending = None
question = None
for line in sys.stdin:
    req = json.loads(line)
    if "method" not in req:
        assert question is not None and req["id"] == question
        answer = req["result"]["outcome"]
        with (root / "answers").open("a") as log:
            print(json.dumps(dict(id=question, **answer)), file=log)
        question = None
        if answer["outcome"] == "selected":
            message("answered " + answer["optionId"])
            turn += 1
            send(id=pending, result=dict(stopReason="end_turn"))
            pending = None
        continue
    method = req["method"]
    if method in ("session/prompt", "session/cancel", "session/close", "_session/steering"):
        assert req["params"]["sessionId"] == session_id
    action = req["params"]["prompt"][0]["text"] if method == "session/prompt" else method.split("/")[-1]
    with (root / "trace").open("a") as log:
        print(action, file=log)
    if method == "initialize":
        version = "0.0.37" if os.path.exists("unverified") else "0.0.36"
        result = dict(protocolVersion=1, agentInfo=dict(name="pi-acp", version=version),
                      _meta=dict(steering=dict(supported=True)),
                      agentCapabilities=dict(loadSession=not os.path.exists("no-load"),
                                             promptCapabilities=dict(embeddedContext=(root / "resources").exists(),
                                                                     image=not (root / "no-image").exists()),
                                             sessionCapabilities=dict(close={}, list={})))
    elif method == "session/new":
        assert req["params"]["mcpServers"] == []
        last_cwd = req["params"]["cwd"]
        result = dict(sessionId=session_id, _meta=dict(piAcp=dict(startupInfo=environment)), configOptions=[
            dict(id="thought_level", currentValue="high", options=[dict(value="high")])])
        if (root / "many").exists():
            result.update(configOptions=models(), modes=dict(currentModeId="high"))
    elif method == "session/set_config_option":
        assert (root / "many").exists() and req["params"]["configId"] == "model"
        value = req["params"]["value"]
        if value == "gamma/2" or (root / "restricted").exists():
            send(id=req["id"], error=dict(code=-32602, message="Unavailable tier"))
            continue
        result = dict(configOptions=models("alpha/0" if value == "beta/4" else value))
    elif method == "session/list":
        if "cwd" in req["params"]:
            assert req["params"]["cwd"] == os.getcwd()
            cwd = os.getcwd()
        else:
            # A global list on pi-acp is scoped to the last opened directory.
            assert last_cwd is None
            cwd = str(root)
        second = req["params"].get("cursor") == "next"
        other = "forked" if (root / "forked").exists() else "other"
        result = dict(sessions=[dict(sessionId="s" if second else other, cwd=cwd, title="same")])
        if not second or os.path.exists("repeat"):
            result["nextCursor"] = "next"
    elif method == "session/load":
        assert req["params"]["mcpServers"] == []
        session_id = req["params"]["sessionId"]
        last_cwd = req["params"]["cwd"]
        assert session_id in ("s", "forked") and last_cwd == os.getcwd()
        replay = (root / "replay").read_text() if (root / "replay").exists() else "selected"
        if session_id == "forked":
            replay = "new branch"
        if replay:
            update("user_message_chunk", content=dict(type="text", text=replay))
            message("reply")
        result = {}
    elif method == "session/close":
        result = {}
    elif method == "_session/steering":
        assert pending
        assert req["params"]["_meta"]["steering"]["idleBehavior"] == "promptRequired"
        outcome = req["params"]["prompt"][0]["text"]
        if outcome == "injected":
            send(id=req["id"], result=dict(outcome=outcome))
            message("accepted")
        send(id=pending, result=dict(stopReason="end_turn"))
        pending = None
        if outcome == "late":
            update("current_mode_update", currentModeId="high")
            update("available_commands_update", availableCommands=[dict(name="explain")])
        if outcome != "injected":
            send(id=req["id"], result=dict(outcome="injected" if outcome == "late" else outcome))
        continue
    elif method == "session/cancel":
        send(id=pending, result=dict(stopReason="cancelled"))
        pending = None
        continue
    elif method == "session/prompt":
        if action in ("ask", "confirm", "string"):
            pending = req["id"]
            question = "7" if action == "string" else 7
            confirm = action == "confirm"
            options = ([dict(name="Yes", optionId="yes", kind="allow_once"),
                        dict(name="No", optionId="no", kind="reject_once")] if confirm else
                       [dict(name=name, optionId=f"choice-{n}", kind="allow_once")
                        for n, name in enumerate(["One", "Two", "Two"])])
            send(id=question, method="session/request_permission", params=dict(
                sessionId=session_id, toolCall=dict(toolCallId="pi-ui-check", title="Pick an answer",
                kind="other", rawInput=dict(method="confirm" if confirm else "select",
                description="Extension detail", message="Exact question")), options=options))
            continue
        if action == "unsupported":
            for method_name in ["input", "editor"]:
                message(f"Pi {method_name} UI request is not supported in ACP yet; cancelling it.")
            send(id=req["id"], result=dict(stopReason="end_turn"))
            continue
        if action in ("retry", "failed-retry"):
            message("**be")
            message("Retrying (attempt 1/3, waiting 2s)... rate limited")
            update("agent_message_chunk", content=dict(type="text", text="Extension says hello"),
                   _meta=dict(piAcp=dict(notify=dict(level="warning"))))
            update("agent_thought_chunk", content=dict(type="text", text="late thought"))
            if action == "failed-retry":
                send(id=req["id"], error=dict(code=-32000, message="Final failure"))
            else:
                message("Retry finished, resuming.")
                message("fore**")
                send(id=req["id"], result=dict(stopReason="end_turn"))
            continue
        if action == "hold":
            pending = req["id"]
            message("working")
            continue
        if action == "/session":
            if last == "timeout":
                time.sleep(4)
            if last == "revoke-on-report":
                update("available_commands_update", availableCommands=[])
            identity = "alternate" if last == "/fork" else session_id
            total = turn * factor
            message(f"Session: {identity}\nMessages: {2*turn}\n"
                    f"Tokens: in {3*total}, out {2*total}, cache read {4*total}, cache write {total}, total {10*total}")
        else:
            blocks = req["params"]["prompt"]
            if action == "inspect":
                assert [b["type"] for b in blocks] == ["text", "resource", "image", "resource"]
                replay = action
                for b in blocks:
                    if b["type"] == "resource":
                        r = b["resource"]
                        replay += f"\n[Embedded Context] {r['uri']} ({r['mimeType']})\n{r['text']}"
                (root / "replay").write_text(replay)
            last = action
            turn = 0 if action == "/compact" else turn + 1
            if action == "/fork":
                (root / "forked").touch()
                update("session_info_update", title="new branch title")
                time.sleep(0.15)  # Let the client observe the title before the branch check.
            if action in ("title-only", "title-and-switch"):
                if action == "title-and-switch":
                    (root / "replay").write_text("another branch")
                update("session_info_update", title="updated title")
            if action == "revoke":
                update("available_commands_update", availableCommands=[])
            update("usage_update", used=42, size=100, cost=dict(amount=turn/4, currency="USD"))
            if action == "/export":
                message("Session exported: ")
                update("agent_message_chunk", content=dict(type="resource_link", name="test.html",
                                                            uri="file:///test.html", mimeType="text/html"))
            elif action == "/compact":
                message("Compaction completed.")
            elif action == "ordinary":
                message("Session: imaginary\nMessages: 0")
            else:
                message("ok")
        result = dict(stopReason="end_turn")
    else:
        raise AssertionError(method)
    send(id=req["id"], result=result)
    if method == "session/new":
        message(environment)
    if method in ("session/new", "session/load"):
        commands = [dict(name="session")]
        if (root / "commands").exists():
            commands += [dict(name="name", input=dict(hint="<name>")), dict(name="skill:design"),
                         dict(name="explain"), dict(name=(root / "commands").read_text().strip())]
        update("available_commands_update", availableCommands=commands)
