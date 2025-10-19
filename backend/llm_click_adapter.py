import os, sys, time, json, base64, pathlib
from datetime import datetime,timezone
import requests
from openai import OpenAI

# ======= Config via ENV =======
AGENT_URL   = os.getenv("AGENT_URL", "http://127.0.0.1:8000")  # your agent over SSM tunnel
OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")  # required

SESSION_ID  = os.getenv("SESSION_ID", "sess-local")
COMMAND_ID  = os.getenv("COMMAND_ID", "cmd-local")
INSTRUCTION = os.getenv("INSTRUCTION", "Click the start button.")
ART_ROOT    = pathlib.Path(os.getenv("ARTIFACT_ROOT", "./artifacts"))
MODEL       = os.getenv("MODEL", "computer-use-preview")
MAX_TURNS   = int(os.getenv("MAX_TURNS", "25"))
WALLTIME_S  = int(os.getenv("WALLTIME_S", "900"))

if not OPENAI_API_KEY:
    print("Missing OPENAI_API_KEY", file=sys.stderr); sys.exit(2)

OUTDIR = ART_ROOT / SESSION_ID / COMMAND_ID
OUTDIR.mkdir(parents=True, exist_ok=True)

client = OpenAI()

def nowiso(): return datetime.now(timezone.utc).isoformat(timespec="seconds")

# ---------- Agent helpers (your Flask app) ----------
def take_screenshot_bytes() -> bytes:
    r = requests.get(f"{AGENT_URL}/screenshot", timeout=30)
    r.raise_for_status()
    screenshot_data = r.content
    print(f"Screenshot captured: {len(screenshot_data)} bytes")
    if len(screenshot_data) == 0:
        print("WARNING: Screenshot is empty!")
    return screenshot_data

def click_xy(x: int, y: int, button: str = "left"):
    r = requests.post(f"{AGENT_URL}/click", json={"x": int(x), "y": int(y), "button": button}, timeout=15)
    r.raise_for_status()
    return True

def type_text(text: str, interval: float = 0.05):
    r = requests.post(f"{AGENT_URL}/type", json={"text": text, "interval": interval}, timeout=15)
    r.raise_for_status()
    return True

def press_key(key: str, modifiers: list = None):
    payload = {"key": key}
    if modifiers:
        payload["modifiers"] = modifiers
    r = requests.post(f"{AGENT_URL}/key", json=payload, timeout=15)
    r.raise_for_status()
    return True

def press_shortcut(keys: list):
    r = requests.post(f"{AGENT_URL}/shortcut", json={"keys": keys}, timeout=15)
    r.raise_for_status()
    return True

def get_screen_dimensions():
    """Get screen dimensions from the first screenshot"""
    try:
        from PIL import Image
        import io
        screenshot_bytes = take_screenshot_bytes()
        image = Image.open(io.BytesIO(screenshot_bytes))
        return image.width, image.height
    except Exception:
        # Fallback to common resolution
        return 1920, 1080

# ---------- Utility ----------
def data_uri_png(png: bytes) -> str:
    return "data:image/png;base64," + base64.b64encode(png).decode("ascii")

def save_bytes(path: pathlib.Path, data: bytes):
    if len(data) == 0:
        print(f"WARNING: Attempting to save empty data to {path}")
    path.write_bytes(data)
    print(f"Saved {len(data)} bytes to {path}")
    return str(path)

def write_json(path: pathlib.Path, obj: dict):
    path.write_text(json.dumps(obj, indent=2)); return str(path)

# ---------- Main loop ----------
def run():
    t0 = time.time()
    transcript = {
        "session_id": SESSION_ID,
        "command_id": COMMAND_ID,
        "instruction": INSTRUCTION,
        "steps": [],
        "started_at": nowiso()
    }

    # First screenshot
    frame = take_screenshot_bytes()
    save_bytes(OUTDIR / "initial.png", frame)
    print(f"Initial screenshot captured: {len(frame)} bytes")
    
    # Get actual screen dimensions for computer_use_preview tool
    screen_width, screen_height = get_screen_dimensions()

    # First turn: instruction + screenshot
    turn_input = [
        {"type": "input_text", "text": INSTRUCTION},
        {"type": "input_image", "image_url": data_uri_png(frame)},
    ]

    status = "SUCCEEDED"

    for turn_idx in range(1, MAX_TURNS + 1):
        if time.time() - t0 > WALLTIME_S:
            status = "TIMEOUT"
            break

        resp = client.responses.create(
            model=MODEL,
            input=[{"role": "user", "content": turn_input}],
            # Enable LLM computer use (preview) with all required parameters
            tools=[{
                "type": "computer_use_preview",
                "display_width": screen_width,
                "display_height": screen_height,
                "environment": "windows"
            }],
            truncation="auto"  # Required for computer-use-preview model
        )

        # Collect computer tool calls (if any)
        tool_calls = []
        print("Response:", resp)
        print("Output items:")
        for item in (resp.output or []):
            print(f"  Item: {item}")
            print(f"  Item type: {getattr(item, 'type', 'NO_TYPE')}")
            print(f"  Item attributes: {dir(item)}")
            
            # Check for computer tool calls - they have type='computer_call'
            if hasattr(item, 'type') and item.type == "computer_call":
                tool_calls.append(item)
                print(f"  -> Added to tool_calls")
            elif hasattr(item, 'type') and item.type == "tool" and hasattr(item, 'tool_name') and item.tool_name == "computer_use_preview":
                # Fallback for different response formats
                if hasattr(item, 'calls'):
                    tool_calls.extend(item.calls)
                else:
                    tool_calls.append(item)
                print(f"  -> Added to tool_calls (fallback)")
                
        print(f"Total tool_calls found: {len(tool_calls)}")

        if not tool_calls:
            # No more actions -> capture final screenshot and finish
            frame = take_screenshot_bytes()
            save_bytes(OUTDIR / f"turn{turn_idx:02d}_final.png", frame)
            transcript["steps"].append({
                "n": len(transcript["steps"]) + 1,
                "turn": turn_idx,
                "action": "finish",
                "screenshot": f"turn{turn_idx:02d}_final.png",
                "ts": nowiso()
            })
            break

        # Execute only click + screenshot; reject others
        for call_idx, call in enumerate(tool_calls, start=1):
            # Handle both dictionary and object access
            if hasattr(call, 'actions'):
                actions = call.actions
            elif hasattr(call, 'action'):
                actions = [call]  # Single action
            else:
                actions = [call] if call else []
                
            for act in actions:
                # Get action type - check if it's a nested action object
                if hasattr(act, 'action') and hasattr(act.action, 'type'):
                    # This is a ResponseComputerToolCall with nested action
                    action_obj = act.action
                    a_type = action_obj.type
                elif hasattr(act, 'type'):
                    # Direct action object
                    action_obj = act
                    a_type = act.type
                else:
                    # Fallback
                    action_obj = act
                    a_type = "unknown"
                    
                # Build params dictionary
                params = {}
                if hasattr(action_obj, '__dict__'):
                    params = {k: v for k, v in action_obj.__dict__.items() if k not in ['type', 'action']}
                
                step = {
                    "n": len(transcript["steps"]) + 1,
                    "turn": turn_idx,
                    "call": call_idx,
                    "action": a_type,
                    "params": params,
                    "ts": nowiso()
                }

                try:
                    if a_type == "click":
                        x = getattr(action_obj, 'x', None) or params.get('x')
                        y = getattr(action_obj, 'y', None) or params.get('y')
                        button = getattr(action_obj, 'button', 'left') or params.get('button', 'left')
                        
                        if x is not None and y is not None:
                            x, y = int(x), int(y)
                            click_xy(x, y, button)
                            step["result"] = {"ok": True}
                        else:
                            step["result"] = {"ok": False, "error": "missing x or y coordinate"}
                    elif a_type == "screenshot":
                        # no-op here; we'll always grab a screenshot below
                        step["result"] = {"ok": True}
                    elif a_type == "wait":
                        # Handle wait action - just acknowledge it
                        duration = getattr(action_obj, 'duration', None) or params.get('duration', 1)
                        step["result"] = {"ok": True, "wait_duration": duration}
                        print(f"AI requested wait action (duration: {duration})")
                    elif a_type == "keypress" or a_type == "key":
                        # Handle keypress actions
                        keys = getattr(action_obj, 'keys', None) or params.get('keys', [])
                        key = getattr(action_obj, 'key', None) or params.get('key', '')
                        
                        if keys and len(keys) > 0:
                            # Multiple keys - treat as shortcut (e.g., WIN+R)
                            # Convert to lowercase for pyautogui compatibility
                            keys_lower = [k.lower().replace('win', 'winleft') for k in keys]
                            press_shortcut(keys_lower)
                            step["result"] = {"ok": True, "keys_pressed": keys_lower}
                            print(f"AI pressed key combination: {keys} -> {keys_lower}")
                        elif key:
                            # Single key press
                            key_lower = key.lower()
                            press_key(key_lower)
                            step["result"] = {"ok": True, "key_pressed": key_lower}
                            print(f"AI pressed key: {key} -> {key_lower}")
                        else:
                            step["result"] = {"ok": False, "error": "missing keys or key parameter"}
                    elif a_type == "type":
                        # Handle typing text
                        text = getattr(action_obj, 'text', None) or params.get('text', '')
                        if text:
                            type_text(text)
                            step["result"] = {"ok": True, "text_typed": text}
                            print(f"AI typed text: '{text}'")
                        else:
                            step["result"] = {"ok": False, "error": "missing text parameter"}
                    else:
                        # Log unsupported actions but don't fail completely
                        step["result"] = {"ok": True, "note": f"unsupported action: {a_type}"}
                        print(f"AI requested unsupported action: {a_type}")
                except Exception as e:
                    step["result"] = {"ok": False, "error": str(e)}

                # ALWAYS follow with a fresh screenshot
                frame = take_screenshot_bytes()
                shot_name = f"turn{turn_idx:02d}_after-{a_type}.png"
                save_bytes(OUTDIR / shot_name, frame)
                step["screenshot"] = shot_name
                transcript["steps"].append(step)

        # Next turn input is just the latest screenshot
        turn_input = [{"type": "input_image", "image_url": data_uri_png(frame)}]

    # Finalize results - capture fresh final screenshot
    try:
        final_frame = take_screenshot_bytes()
        save_bytes(OUTDIR / "final.png", final_frame)
        print(f"Final screenshot saved: {len(final_frame)} bytes")
    except Exception as e:
        print(f"Error capturing final screenshot: {e}")
        # Fallback to last known frame
        save_bytes(OUTDIR / "final.png", frame)
        print(f"Fallback screenshot saved: {len(frame)} bytes")
    duration = int(time.time() - t0)
    result = {
        "session_id": SESSION_ID,
        "command_id": COMMAND_ID,
        "status": status,
        "summary": f'LLM computer-use (click+screenshot only) for: "{INSTRUCTION}"',
        "metrics": {
            "steps": len(transcript["steps"]),
            "duration_secs": duration
        },
        "artifacts": {
            "transcript_path": str(OUTDIR / "transcript.json"),
            "last_screenshot_path": str(OUTDIR / "final.png"),
        },
        "errors": []
    }
    write_json(OUTDIR / "transcript.json", transcript)
    write_json(OUTDIR / "result.json", result)
    print(json.dumps({"result_path": str(OUTDIR / 'result.json')}))

if __name__ == "__main__":
    sys.exit(run() or 0)