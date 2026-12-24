#!/usr/bin/env python3
"""Synthetic stdio ACP peer for session tests. No external agent is started."""
import json
import os
import sys
import time


def send(**frame):
    print(json.dumps(dict(jsonrpc="2.0", **frame)), flush=True)


def update(kind, **fields):
    send(method="session/update", params=dict(sessionId="s", update=dict(sessionUpdate=kind, **fields)))


def message(text):
    update("agent_message_chunk", content=dict(type="text", text=text))


assert os.environ["PI_SKIP_VERSION_CHECK"] == "1"
turn = 0
last = ""
for line in sys.stdin:
    req = json.loads(line)
    method = req["method"]
    action = req["params"]["prompt"][0]["text"] if method == "session/prompt" else method.split("/")[-1]
    with open("trace", "a") as log:
        print(action, file=log)
    if method == "initialize":
        version = "0.0.37" if os.path.exists("unverified") else "0.0.36"
        result = dict(protocolVersion=1, agentInfo=dict(name="pi-acp", version=version),
                      agentCapabilities=dict(loadSession=not os.path.exists("no-load"),
                                             sessionCapabilities=dict(close={}, list={})))
    elif method == "session/new":
        result = dict(sessionId="s", _meta=dict(piAcp=dict(startupInfo="Pi environment")), configOptions=[
            dict(id="thought_level", currentValue="high", options=[dict(value="high")])])
    elif method == "session/list":
        assert req["params"]["cwd"] == os.getcwd()
        second = req["params"].get("cursor") == "next"
        result = dict(sessions=[dict(sessionId="s" if second else "other", cwd=os.getcwd(), title="same")])
        if not second or os.path.exists("repeat"):
            result["nextCursor"] = "next"
    elif method == "session/load":
        assert req["params"]["sessionId"] == "s" and req["params"]["cwd"] == os.getcwd()
        update("user_message_chunk", content=dict(type="text", text="selected"))
        message("reply")
        result = {}
    elif method == "session/close":
        result = {}
    elif method == "session/prompt":
        if action == "/session":
            if last == "timeout":
                time.sleep(4)
            message(f"Tokens: in {3*turn}, out {2*turn}, cache read {4*turn}, cache write {turn}, total {10*turn}")
        else:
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
