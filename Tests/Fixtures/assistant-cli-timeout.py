#!/usr/bin/python3 -I
"""Local fake ACP, Codex and Claude processes for timeout and cancellation tests."""
import json
import os
import signal
import sys
import time
import uuid

fixture_root = os.path.dirname(os.path.realpath(__file__))
if not os.path.realpath(os.getcwd()).startswith(fixture_root + os.sep):
    sys.exit(64)

with open(os.path.join(fixture_root, "children.pid"), "a", encoding="utf-8") as registry:
    registry.write(str(os.getpid()) + "\n")


def send(value):
    print(json.dumps(value), flush=True)


def stubborn():
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    with open("stubborn-ready", "w", encoding="utf-8") as marker:
        marker.write("ready")
    time.sleep(30)


if "--acp" in sys.argv:
    for line in sys.stdin:
        message = json.loads(line)
        if "id" not in message:
            continue
        identifier = message["id"]
        method = message.get("method")
        if method == "session/new":
            send({"id": identifier, "result": {"sessionId": "fixture"}})
        elif method == "session/prompt":
            text = message["params"]["prompt"][0].get("text", "")
            if "[ignores-term]" in text:
                stubborn()
            if "[provider-error]" in text:
                send({"id": identifier, "error": {"code": -32000, "message": "fixture provider error"}})
                continue
            time.sleep(0.35)
            send({"method": "session/update", "params": {"update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": '{"ok":true}'}}}})
            send({"id": identifier, "result": {"stopReason": "end_turn"}})
        else:
            send({"id": identifier, "result": {}})
elif sys.argv[1:3] == ["delete", "--force"] and len(sys.argv) == 4:
    # `codex delete --force <id>`: removes the session's rollout and those of its subagents, and notes the delete.
    thread = sys.argv[3]
    sessions = os.path.join(fixture_root, "home", ".codex", "sessions")
    found = False
    for folder, _, files in os.walk(sessions):
        for name in files:
            path = os.path.join(folder, name)
            if name.endswith("-" + thread + ".jsonl"):
                os.remove(path)
                found = True
            elif name.endswith(".jsonl"):
                with open(path, encoding="utf-8") as rollout:
                    first = rollout.readline()
                if first and json.loads(first).get("payload", {}).get("session_id") == thread:
                    os.remove(path)
    with open(os.path.join(fixture_root, "codex-deleted.txt"), "a", encoding="utf-8") as log:
        log.write(thread + "\n")
    if not found:
        print("Error: failed to delete session", file=sys.stderr)
        sys.exit(1)
    print("Deleted session " + thread + ".")
elif "exec" in sys.argv:
    text = sys.stdin.read()
    if "--ephemeral" not in sys.argv:
        # A run that keeps its session writes a rollout, as codex 0.180 does, and names it first.
        thread = str(uuid.uuid4())
        folder = os.path.join(fixture_root, "home", ".codex", "sessions", time.strftime("%Y/%m/%d"))
        os.makedirs(folder, exist_ok=True)
        meta = {"type": "session_meta", "payload": {"id": thread, "session_id": thread, "originator": "codex_exec", "source": "exec",
                                                    "cwd": os.getcwd()}}
        with open(os.path.join(folder, "rollout-" + time.strftime("%Y-%m-%dT%H-%M-%S") + "-" + thread + ".jsonl"), "w",
                  encoding="utf-8") as rollout:
            rollout.write(json.dumps(meta) + "\n")
        send({"type": "thread.started", "thread_id": thread})
        if "[subagent]" in text:
            # A subagent the run started: a rollout of its own that names the run's session, with the record of its one
            # response. The run's own report (`turn.completed`) leaves it out.
            child = str(uuid.uuid4())
            now = time.time()
            stamp = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(now)) + ".%03dZ" % int(now % 1 * 1000)
            lines = [
                {"type": "session_meta", "timestamp": stamp, "payload": {
                    "id": child, "session_id": thread, "cwd": os.getcwd(),
                    "source": {"subagent": {"thread_spawn": {"parent_thread_id": thread, "depth": 1}}}}},
                {"type": "turn_context", "timestamp": stamp, "payload": {"turn_id": "turn-1", "cwd": os.getcwd(), "model": "fixture-helper"}},
                {"type": "token_usage_record", "timestamp": stamp, "payload": {
                    "response_id": "resp-" + child, "session_id": thread, "thread_id": child, "turn_id": "turn-1", "model": "fixture-helper",
                    "usage": {"input_tokens": 440, "cached_input_tokens": 400, "cache_write_input_tokens": 0, "output_tokens": 3}}},
            ]
            with open(os.path.join(folder, "rollout-" + time.strftime("%Y-%m-%dT%H-%M-%S") + "-" + child + ".jsonl"), "w",
                      encoding="utf-8") as rollout:
                rollout.write("".join(json.dumps(line) + "\n" for line in lines))
    with open(os.path.join(fixture_root, "codex-runs.jsonl"), "a", encoding="utf-8") as log:
        log.write(json.dumps({"ephemeral": "--ephemeral" in sys.argv, "agents_off": "agents.enabled=false" in sys.argv,
                              "asks_for_subagents": "start subagents" in text}) + "\n")
    if "[ignores-term]" in text:
        stubborn()
    if "[slow]" in text:
        time.sleep(5)
    time.sleep(0.35)
    send({"type": "item.completed", "item": {"type": "agent_message", "text": '{"ok":true}'}})
    send({"type": "turn.completed", "usage": {"input_tokens": 1000, "cached_input_tokens": 600, "output_tokens": 9}}
         if "[subagent]" in text else {"type": "turn.completed"})
elif "-p" in sys.argv:
    text = sys.stdin.read()
    # What a Claude run says before its result: the model it is on and the figures of each message.
    send({"type": "system", "subtype": "init", "model": "fixture-model"})
    send({"type": "assistant", "message": {"id": "msg_1", "model": "fixture-model", "content": [], "usage": {
        "input_tokens": 3, "cache_creation_input_tokens": 20, "cache_read_input_tokens": 100, "output_tokens": 7}}})
    if "[slow]" in text:
        time.sleep(5)
    time.sleep(0.35)
    send({"type": "result", "structured_output": {"ok": True}, "result": "", "is_error": False, "num_turns": 2, "modelUsage": {
        "fixture-model": {"inputTokens": 5, "outputTokens": 40, "cacheReadInputTokens": 300, "cacheCreationInputTokens": 20},
        "fixture-helper": {"inputTokens": 9, "outputTokens": 2, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0}}})
else:
    sys.exit(64)
