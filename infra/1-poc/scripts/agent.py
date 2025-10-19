from flask import Flask, request, send_file, jsonify
import pyautogui
import mss, io, time
from PIL import Image

app = Flask(__name__)
pyautogui.FAILSAFE = False  # set True if you want mouse to corner to abort

# ------------ helpers ------------
def screen_size():
    w, h = pyautogui.size()
    return int(w), int(h)

def clamp_xy(x, y):
    w, h = screen_size()
    return max(0, min(int(x), w-1)), max(0, min(int(y), h-1))

def as_int(d, key, default=None, required=False):
    if required and key not in d:
        raise ValueError(f"missing required field '{key}'")
    if key not in d:
        return default
    return int(d[key])

def as_float(d, key, default=None):
    return float(d.get(key, default))

# ---- Named shortcuts (convenience) ----
SHORTCUTS = {
    # Editing
    "select_all": ["ctrl", "a"],
    "copy":       ["ctrl", "c"],
    "paste":      ["ctrl", "v"],
    "cut":        ["ctrl", "x"],
    "undo":       ["ctrl", "z"],
    "redo":       ["ctrl", "y"],
    "save":       ["ctrl", "s"],
    "find":       ["ctrl", "f"],

    # Tabs & windows
    "new_tab":    ["ctrl", "t"],
    "close_tab":  ["ctrl", "w"],
    "task_view":  ["win", "tab"],
    "show_desktop":["win", "d"],
    "switch_app": ["alt", "tab"],  # may need focus on desktop

    # Browser zoom
    "zoom_in":    ["ctrl", "+"],
    "zoom_out":   ["ctrl", "-"],
    "zoom_reset": ["ctrl", "0"],

    # OS / tools
    "run_dialog": ["win", "r"],
    "snip":       ["win", "shift", "s"],   # Snipping Tool overlay
    "printscreen":["printscreen"],         # to clipboard
}

# ------------ basic endpoints ------------
@app.get("/health")
def health():
    return jsonify(status="ok"), 200

@app.get("/screen")
def screen():
    w, h = screen_size()
    return jsonify(width=w, height=h)

# GET /screenshot[?x=..&y=..&w=..&h=..]
@app.get("/screenshot")
def screenshot():
    try:
        x = request.args.get("x", type=int)
        y = request.args.get("y", type=int)
        w = request.args.get("w", type=int)
        h = request.args.get("h", type=int)

        with mss.mss() as sct:
            if all(v is not None for v in (x, y, w, h)):
                # region capture
                left, top = clamp_xy(x, y)
                mon = {"left": left, "top": top, "width": max(1, int(w)), "height": max(1, int(h))}
                img = sct.grab(mon)
            else:
                # full primary monitor
                mon = sct.monitors[1]
                img = sct.grab(mon)

            im = Image.frombytes("RGB", img.size, img.rgb)
            buf = io.BytesIO()
            im.save(buf, format="PNG")
            buf.seek(0)
            return send_file(buf, mimetype="image/png")
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 500

# ------------ mouse ------------
@app.post("/move")
def move():
    try:
        j = request.get_json(force=True) or {}
        x = as_int(j, "x", required=True)
        y = as_int(j, "y", required=True)
        duration = as_float(j, "duration", 0.0)
        x, y = clamp_xy(x, y)
        pyautogui.moveTo(x, y, duration=duration)
        return jsonify(ok=True, x=x, y=y, duration=duration)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

@app.post("/click")
def click():
    try:
        j = request.get_json(force=True) or {}
        x = as_int(j, "x", required=True)
        y = as_int(j, "y", required=True)
        button = j.get("button", "left")
        clicks = as_int(j, "clicks", 1)
        interval = as_float(j, "interval", 0.0)
        duration = as_float(j, "duration", 0.0)
        x, y = clamp_xy(x, y)
        pyautogui.moveTo(x, y, duration=duration)
        pyautogui.click(x=x, y=y, clicks=clicks, interval=interval, button=button)
        return jsonify(ok=True, x=x, y=y, button=button, clicks=clicks)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

@app.post("/doubleclick")
def doubleclick():
    try:
        j = request.get_json(force=True) or {}
        x = as_int(j, "x", required=True)
        y = as_int(j, "y", required=True)
        duration = as_float(j, "duration", 0.0)
        x, y = clamp_xy(x, y)
        pyautogui.moveTo(x, y, duration=duration)
        pyautogui.doubleClick(x=x, y=y)
        return jsonify(ok=True, x=x, y=y)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

@app.post("/drag")
def drag():
    try:
        j = request.get_json(force=True) or {}
        from_x = as_int(j, "from_x", required=True)
        from_y = as_int(j, "from_y", required=True)
        to_x   = as_int(j, "to_x", required=True)
        to_y   = as_int(j, "to_y", required=True)
        duration = as_float(j, "duration", 0.2)
        from_x, from_y = clamp_xy(from_x, from_y)
        to_x, to_y = clamp_xy(to_x, to_y)
        pyautogui.moveTo(from_x, from_y, duration=0)
        pyautogui.dragTo(to_x, to_y, duration=duration, button=j.get("button", "left"))
        return jsonify(ok=True, from_x=from_x, from_y=from_y, to_x=to_x, to_y=to_y, duration=duration)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

@app.post("/scroll")
def scroll():
    try:
        j = request.get_json(force=True) or {}
        clicks = as_int(j, "clicks", required=True)  # negative = down, positive = up
        # optional: scroll at a given point
        x = j.get("x"); y = j.get("y")
        if x is not None and y is not None:
            x, y = clamp_xy(int(x), int(y))
            pyautogui.moveTo(x, y, duration=0)
        pyautogui.scroll(clicks)
        return jsonify(ok=True, clicks=clicks)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

# ------------ keyboard ------------
@app.post("/type")
def type_text():
    try:
        j = request.get_json(force=True) or {}
        text = j.get("text", "")
        if not text:
            return jsonify(ok=False, error="text is required"), 400
        interval = as_float(j, "interval", 0.02)
        pyautogui.write(text, interval=interval)
        return jsonify(ok=True, typed=len(text), interval=interval)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

@app.post("/key")
def key_press():
    try:
        j = request.get_json(force=True) or {}
        key = j.get("key")
        if not key:
            return jsonify(ok=False, error="key is required"), 400
        pyautogui.press(key)
        return jsonify(ok=True, key=key)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

@app.post("/hotkey")
def hotkey():
    try:
        j = request.get_json(force=True) or {}
        keys = j.get("keys")
        if not keys or not isinstance(keys, list) or not all(isinstance(k, str) for k in keys):
            return jsonify(ok=False, error="keys (list[str]) is required"), 400
        pyautogui.hotkey(*keys)
        return jsonify(ok=True, keys=keys)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

@app.get("/shortcuts")
def list_shortcuts():
    return jsonify(available=sorted(SHORTCUTS.keys()))

@app.post("/shortcut")
def run_shortcut():
    try:
        j = request.get_json(force=True) or {}
        if "name" in j:
            name = j["name"]
            keys = SHORTCUTS.get(name)
            if not keys:
                return jsonify(ok=False, error=f"unknown shortcut '{name}'"), 400
        elif "keys" in j and isinstance(j["keys"], list):
            keys = j["keys"]
        else:
            return jsonify(ok=False, error="provide 'name' or 'keys' (list)"), 400
        pyautogui.hotkey(*keys)
        return jsonify(ok=True, keys=keys)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

# ------------ utility ------------
@app.post("/sleep")
def sleep_ms():
    try:
        j = request.get_json(force=True) or {}
        ms = as_int(j, "ms", 200)
        time.sleep(ms/1000.0)
        return jsonify(ok=True, ms=ms)
    except Exception as e:
        return jsonify(ok=False, error=str(e)), 400

# ------------ main ------------
if __name__ == "__main__":
    # Bind to loopback only. Use SSM port-forward to access remotely.
    from waitress import serve
    serve(app, host="127.0.0.1", port=8000, threads=8)