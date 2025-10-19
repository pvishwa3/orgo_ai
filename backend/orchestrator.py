# orchestrator.py
import os, uuid, json, subprocess, threading
from pathlib import Path
from datetime import datetime, timezone
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

"""
Local orchestrator:
- Pretends you have a 'pool' with one instance (the EC2 you resume manually).
- For each command, spawns adapter.py as a subprocess pointed at AGENT_URL.
- Tracks command status and reads artifacts from ./artifacts.

Run:
  pip install fastapi uvicorn requests pydantic
  export ARTIFACT_ROOT=./artifacts
  export AGENT_URL=http://127.0.0.1:8000    # your SSM port-forward
  uvicorn orchestrator:app --host 0.0.0.0 --port 8081
"""

ARTIFACT_ROOT = Path(os.getenv("ARTIFACT_ROOT", "./artifacts"))
ADAPTER_PY = os.getenv("ADAPTER_PY", str(Path(__file__).with_name("adapter.py")))
AGENT_URL = os.getenv("AGENT_URL", "http://127.0.0.1:8000")

app = FastAPI(title="Local Orchestrator (Option B)", version="1.0")

POOL = {"ec2-1": {"state": "READY"}}  # pretend pool
SESSIONS = {}                         # session_id -> {instance_id, status, ...}
COMMANDS = {}                         # (session_id, command_id) -> record

class StartSessionReq(BaseModel):
    instruction: str | None = None
    session_timeout: int = Field(default=900, ge=60, le=3600)
    max_steps: int = Field(default=40, ge=1, le=200)

class StartSessionResp(BaseModel):
    session_id: str
    status: str
    instance_id: str
    message: str

class CommandReq(BaseModel):
    instruction: str
    session_timeout: int = Field(default=900, ge=60, le=3600)
    max_steps: int = Field(default=40, ge=1, le=200)

class CommandResp(BaseModel):
    session_id: str
    command_id: str
    status: str
    message: str

def nowiso():
    return datetime.now(timezone.utc).isoformat()

def allocate_instance():
    for iid, rec in POOL.items():
        if rec["state"] == "READY":
            rec["state"] = "ALLOCATED"
            return iid
    return None

def release_instance(iid: str):
    POOL[iid]["state"] = "READY"

def spawn_adapter(session_id: str, command_id: str, instruction: str, max_steps: int, timeout_s: int):
    env = os.environ.copy()
    env.update({
        "SESSION_ID": session_id,
        "COMMAND_ID": command_id,
        "INSTRUCTION": instruction,
        "AGENT_URL": AGENT_URL,
        "MAX_STEPS": str(max_steps),
        "SESSION_TIMEOUT": str(timeout_s),
        "ARTIFACT_ROOT": str(ARTIFACT_ROOT),
    })
    (ARTIFACT_ROOT / session_id / command_id).mkdir(parents=True, exist_ok=True)
    proc = subprocess.Popen(["python", ADAPTER_PY], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    # capture output asynchronously (optional)
    def _collect():
        out, err = proc.communicate()
        COMMANDS[(session_id, command_id)]["stdout"] = out
        COMMANDS[(session_id, command_id)]["stderr"] = err
    threading.Thread(target=_collect, daemon=True).start()

    return proc

@app.post("/sessions", response_model=StartSessionResp)
def start_session(req: StartSessionReq):
    iid = allocate_instance()
    if not iid:
        raise HTTPException(status_code=503, detail="No READY instances")
    sid = f"sess-{uuid.uuid4().hex[:8]}"
    SESSIONS[sid] = {"instance_id": iid, "status": "RUNNING", "started_at": nowiso(), "last_active": nowiso()}

    # optional first command
    if req.instruction:
        cid = f"cmd-{uuid.uuid4().hex[:8]}"
        COMMANDS[(sid, cid)] = {
            "status": "RUNNING",
            "instruction": req.instruction,
            "started_at": nowiso(),
            "result_path": str(ARTIFACT_ROOT / sid / cid / "result.json"),
        }
        p = spawn_adapter(sid, cid, req.instruction, req.max_steps, req.session_timeout)
        COMMANDS[(sid, cid)]["pid"] = p.pid

    return StartSessionResp(session_id=sid, status="RUNNING", instance_id=iid, message="Session started.")

@app.get("/sessions/{session_id}")
def get_session(session_id: str):
    s = SESSIONS.get(session_id)
    if not s:
        raise HTTPException(status_code=404, detail="Session not found")
    return s

@app.post("/sessions/{session_id}/commands", response_model=CommandResp)
def submit_command(session_id: str, req: CommandReq):
    s = SESSIONS.get(session_id)
    if not s or s["status"] != "RUNNING":
        raise HTTPException(status_code=409, detail="Session not RUNNING")

    # allow only one running command per session (simple & safe)
    for (sid, cid), rec in COMMANDS.items():
        if sid == session_id and rec["status"] == "RUNNING":
            raise HTTPException(status_code=409, detail=f"Another command running: {cid}")

    cid = f"cmd-{uuid.uuid4().hex[:8]}"
    COMMANDS[(session_id, cid)] = {
        "status": "RUNNING",
        "instruction": req.instruction,
        "started_at": nowiso(),
        "result_path": str(ARTIFACT_ROOT / session_id / cid / "result.json"),
    }
    p = spawn_adapter(session_id, cid, req.instruction, req.max_steps, req.session_timeout)
    COMMANDS[(session_id, cid)]["pid"] = p.pid
    SESSIONS[session_id]["last_active"] = nowiso()
    return CommandResp(session_id=session_id, command_id=cid, status="RUNNING", message="Adapter started.")

@app.get("/sessions/{session_id}/commands/{command_id}")
def command_status(session_id: str, command_id: str):
    rec = COMMANDS.get((session_id, command_id))
    if not rec:
        raise HTTPException(status_code=404, detail="Command not found")

    if rec["status"] == "RUNNING":
        rp = Path(rec["result_path"])
        if rp.exists():
            try:
                result = json.loads(rp.read_text())
                rec.update({
                    "status": result.get("status", "SUCCEEDED"),
                    "ended_at": nowiso(),
                    "summary": result.get("summary", ""),
                    "metrics": result.get("metrics", {}),
                    "artifacts": result.get("artifacts", {}),
                })
                SESSIONS[session_id]["last_active"] = nowiso()
            except Exception as e:
                rec["status"] = "FAILED"
                rec["error"] = f"result.json parse error: {e}"
    return rec

@app.post("/sessions/{session_id}/end")
def end_session(session_id: str):
    s = SESSIONS.get(session_id)
    if not s:
        raise HTTPException(status_code=404, detail="Session not found")

    # ensure no running commands
    for (sid, cid), rec in COMMANDS.items():
        if sid == session_id and rec["status"] == "RUNNING":
            raise HTTPException(status_code=409, detail=f"Command still RUNNING: {cid}")

    s["status"] = "ENDED"
    s["ended_at"] = nowiso()
    release_instance(s["instance_id"])
    return {"session_id": session_id, "status": "ENDED", "instance_id": s["instance_id"]}