# adapter.py
import os, sys, json, time, hashlib, pathlib
from datetime import datetime
import requests

"""
ENV (set by Orchestrator):
  SESSION_ID           e.g., "sess-abc123"
  COMMAND_ID           e.g., "cmd-001"
  INSTRUCTION          natural-language instruction (string)
  AGENT_URL            default http://127.0.0.1:8000
  MAX_STEPS            default 40
  SESSION_TIMEOUT      default 900
  ARTIFACT_ROOT        default ./artifacts
"""

AGENT_URL = os.getenv("AGENT_URL", "http://127.0.0.1:8000")
SESSION_ID = os.getenv("SESSION_ID")
COMMAND_ID = os.getenv("COMMAND_ID")
INSTRUCTION = os.getenv("INSTRUCTION", "")
MAX_STEPS = int(os.getenv("MAX_STEPS", "40"))
SESSION_TIMEOUT = int(os.getenv("SESSION_TIMEOUT", "900"))
ARTIFACT_ROOT = pathlib.Path(os.getenv("ARTIFACT_ROOT", "./artifacts"))

if not (SESSION_ID and COMMAND_ID and INSTRUCTION):
    print("Missing SESSION_ID/COMMAND_ID/INSTRUCTION", file=sys.stderr)
    sys.exit(2)

OUTDIR = ARTIFACT_ROOT / SESSION_ID / COMMAND_ID
OUTDIR.mkdir(parents=True, exist_ok=True)

def nowiso():
    return datetime.utcnow().isoformat(timespec="seconds") + "Z"

def screenshot_bytes():
    r = requests.get(f"{AGENT_URL}/screenshot", timeout=15)
    r.raise_for_status()
    return r.content

def agent_click(x, y, button="left"):
    r = requests.post(f"{AGENT_URL}/click", json={"x": x, "y": y, "button": button}, timeout=15)
    r.raise_for_status()
    return r.json()

def agent_type(txt: str):
    r = requests.post(f"{AGENT_URL}/type", json={"text": txt}, timeout=30)
    r.raise_for_status()
    return r.json()

def agent_key(key: str):
    r = requests.post(f"{AGENT_URL}/key", json={"key": key}, timeout=15)
    r.raise_for_status()
    return r.json()

def save_png(path, data):
    path = pathlib.Path(path)
    path.write_bytes(data)
    return str(path)

def simple_plan(instruction: str):
    """
    super simple: if instruction starts with 'type ', send to /type.
    otherwise: try to 'type' the whole instruction, then take a screenshot.
    Replace this planner with your LLM 'computer-use' calls later.
    """
    s = instruction.strip()
    steps = []
    if s.lower().startswith("type "):
        txt = s[5:].strip()
        if (txt.startswith('"') and txt.endswith('"')) or (txt.startswith("'") and txt.endswith("'")):
            txt = txt[1:-1]
        steps.append({"action": "type", "text": txt})
    else:
        steps.append({"action": "type", "text": instruction})
    steps.append({"action": "screenshot"})
    return steps

def run():
    transcript = {
        "session_id": SESSION_ID,
        "command_id": COMMAND_ID,
        "instruction": INSTRUCTION,
        "steps": [],
        "started_at": nowiso(),
    }

    start_ts = time.time()
    last_hash = None
    stagnant = 0

    # initial screenshot for diff
    try:
        init_img = screenshot_bytes()
        save_png(OUTDIR / "initial.png", init_img)
        last_hash = hashlib.sha256(init_img).hexdigest()
    except Exception:
        pass  # not fatal

    plan = simple_plan(INSTRUCTION)
    step_count = 0

    for step in plan:
        if time.time() - start_ts > SESSION_TIMEOUT:
            status = "TIMEOUT"
            break

        step_count += 1
        if step_count > MAX_STEPS:
            break

        t0 = time.time()
        action = step["action"]

        if action == "type":
            agent_type(step["text"])
        elif action == "click":
            agent_click(step["x"], step["y"], step.get("button", "left"))
        elif action == "key":
            agent_key(step["key"])
        elif action == "screenshot":
            pass  # always take a shot after
        else:
            # ignore unknown in this minimal adapter
            pass

        # take screenshot after each action
        frame = screenshot_bytes()
        png_path = OUTDIR / f"step_{step_count:03d}.png"
        save_png(png_path, frame)

        h = hashlib.sha256(frame).hexdigest()
        stagnant = stagnant + 1 if h == last_hash else 0
        last_hash = h

        transcript["steps"].append({
            "n": step_count,
            "action": action,
            "params": {k: v for k, v in step.items() if k != "action"},
            "screenshot_path": str(png_path),
            "latency_ms": int((time.time() - t0) * 1000),
            "ts": nowiso(),
        })

        # very light "no progress" break (for real agent you’ll make this smarter)
        if stagnant >= 8:
            break

    # finalize
    final_png = OUTDIR / "final.png"
    save_png(final_png, frame)
    duration = int(time.time() - start_ts)

    result = {
        "session_id": SESSION_ID,
        "command_id": COMMAND_ID,
        "status": "SUCCEEDED",
        "summary": f'Executed instruction: "{INSTRUCTION}"',
        "metrics": {
            "steps": len(transcript["steps"]),
            "duration_secs": duration,
            "avg_action_latency_ms": int(sum(s["latency_ms"] for s in transcript["steps"]) / max(1, len(transcript["steps"]))),
            "ttfi_secs": 0
        },
        "artifacts": {
            "transcript_path": str(OUTDIR / "transcript.json"),
            "last_screenshot_path": str(final_png),
        },
        "errors": []
    }

    (OUTDIR / "transcript.json").write_text(json.dumps(transcript, indent=2))
    (OUTDIR / "result.json").write_text(json.dumps(result, indent=2))
    print(json.dumps({"result_path": str(OUTDIR / "result.json")}))
    return 0

if __name__ == "__main__":
    try:
        sys.exit(run())
    except Exception as e:
        errdir = OUTDIR
        errdir.mkdir(parents=True, exist_ok=True)
        (errdir / "result.json").write_text(json.dumps({
            "session_id": SESSION_ID,
            "command_id": COMMAND_ID,
            "status": "FAILED",
            "summary": f"Adapter error: {e}",
            "metrics": {"steps": 0, "duration_secs": 0, "avg_action_latency_ms": 0, "ttfi_secs": 0},
            "artifacts": {},
            "errors": [str(e)]
        }, indent=2))
        sys.exit(1)