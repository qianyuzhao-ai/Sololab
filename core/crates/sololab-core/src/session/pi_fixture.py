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
    send(method="session/update", params=dict(sessionId="s", update=dict(sessionUpdate=kind, **fields)))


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
root = Path(__file__).parent
turn = 0
last = ""
pending = None
for line in sys.stdin:
    req = json.loads(line)
    method = req["method"]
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
        result = dict(sessionId="s", _meta=dict(piAcp=dict(startupInfo="Pi environment")), configOptions=[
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
        assert req["params"]["cwd"] == os.getcwd()
        second = req["params"].get("cursor") == "next"
        result = dict(sessions=[dict(sessionId="s" if second else "other", cwd=os.getcwd(), title="same")])
        if not second or os.path.exists("repeat"):
            result["nextCursor"] = "next"
    elif method == "session/load":
        assert req["params"]["sessionId"] == "s" and req["params"]["cwd"] == os.getcwd()
        replay = (root / "replay").read_text() if (root / "replay").exists() else "selected"
        update("user_message_chunk", content=dict(type="text", text=replay))
        message("reply")
        result = {}
    elif method == "session/close":
        result = {}
    elif method == "_session/steering":
        assert pending and req["params"]["sessionId"] == "s"
        assert req["params"]["_meta"]["steering"]["idleBehavior"] == "promptRequired"
        outcome = req["params"]["prompt"][0]["text"]
        if outcome == "injected":
            send(id=req["id"], result=dict(outcome=outcome))
            message("accepted")
        send(id=pending, result=dict(stopReason="end_turn"))
        pending = None
        if outcome != "injected":
            send(id=req["id"], result=dict(outcome="injected" if outcome == "late" else outcome))
        continue
    elif method == "session/cancel":
        send(id=pending, result=dict(stopReason="cancelled"))
        pending = None
        continue
    elif method == "session/prompt":
        if action == "hold":
            pending = req["id"]
            message("working")
            continue
        if action == "/session":
            if last == "timeout":
                time.sleep(4)
            message(f"Tokens: in {3*turn}, out {2*turn}, cache read {4*turn}, cache write {turn}, total {10*turn}")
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
            if action == "revoke":
                update("available_commands_update", availableCommands=[])
            update("usage_update", used=42, size=100, cost=dict(amount=turn/4, currency="USD"))
            message("ok")
        result = dict(stopReason="end_turn")
    else:
        raise AssertionError(method)
    send(id=req["id"], result=result)
    if method == "session/new":
        message("Pi environment")
    if method in ("session/new", "session/load"):
        update("available_commands_update", availableCommands=[dict(name="session")])
