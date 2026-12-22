"""llama-manager — web panel to start and stop llama-server (llama.cpp).

- Paths and parameters: config.yaml (copy from config.yaml.example)
- Panel password, API key and session secret: .env (copy from .env.example)
- Fixed actions: start / stop / status / log (nothing comes from the browser).
"""
import os
import secrets
import subprocess
import threading
import time
import urllib.request
from collections import deque
from datetime import datetime, timedelta
from pathlib import Path

import yaml
from dotenv import load_dotenv, set_key
from flask import Flask, abort, jsonify, redirect, render_template, request, session, url_for

from i18n import Translator

BASE_DIR = Path(__file__).resolve().parent
ENV_FILE = BASE_DIR / ".env"
CONFIG_FILE = BASE_DIR / "config.yaml"
load_dotenv(ENV_FILE)

if not CONFIG_FILE.exists():
    raise SystemExit(
        "config.yaml not found. Copy config.yaml.example to config.yaml and edit it."
    )


def load_config(path: Path) -> dict:
    """Load config.yaml keeping every scalar as the exact text written.

    BaseLoader avoids YAML 1.1 surprises such as ``on``/``off`` becoming
    booleans or ``1.0`` becoming a float, which matters for CLI arguments.
    Numeric fields are converted with int() where needed.
    """
    with open(path, encoding="utf-8") as f:
        return yaml.load(f, Loader=yaml.BaseLoader) or {}


def parse_extra_args(raw) -> list[str]:
    """Convert extra_args from config.yaml into a flat argument list.

    Preferred format is a mapping of flag to value: ``-ngl: 999`` becomes
    ``['-ngl', '999']``. A blank value adds the flag alone (``--jinja:``),
    and a list value repeats the flag once per item. A plain list is still
    accepted unchanged for backwards compatibility.
    """
    if not raw:
        return []
    if isinstance(raw, dict):
        args: list[str] = []
        for flag, value in raw.items():
            flag = str(flag)
            if value is None or value == "":
                args.append(flag)
            elif isinstance(value, list):
                for item in value:
                    args += [flag, str(item)]
            else:
                args += [flag, str(value)]
        return args
    return [str(arg) for arg in raw]


CONFIG = load_config(CONFIG_FILE)

LANGUAGE = str(CONFIG.get("language") or "en")
t = Translator(LANGUAGE)

LLAMA = CONFIG["llama_server"]
PANEL = CONFIG["panel"]
LOGCFG = CONFIG.get("log", {})

EXE = str(LLAMA["exe"])
MODEL = str(LLAMA["model"])
HOST = str(LLAMA["host"])
PORT = int(LLAMA["port"])
ALIAS = str(LLAMA.get("alias") or "llama-server")
# gpu_experts and ctx are optional: if omitted, the panel does not add -ot / -c.
GPU_EXPERTS_CFG = LLAMA.get("gpu_experts")
GPU_EXPERTS = int(GPU_EXPERTS_CFG) if GPU_EXPERTS_CFG not in (None, "") else None
DEVICE = str(LLAMA.get("device") or "Vulkan0")
CTX_CFG = LLAMA.get("ctx")
CTX = int(CTX_CFG) if CTX_CFG not in (None, "") else None
EXTRA_ARGS = parse_extra_args(LLAMA.get("extra_args"))
PROC_NAME = Path(EXE).name  # llama-server.exe

LOG_FILE = Path(LOGCFG.get("file") or "logs/llama-server.log")
if not LOG_FILE.is_absolute():
    LOG_FILE = BASE_DIR / LOG_FILE
LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
TAIL_LINES = int(LOGCFG.get("tail_lines") or 60)

PANEL_PASSWORD = os.environ.get("PANEL_PASSWORD", "")
API_KEY = os.environ.get("LLAMA_API_KEY", "")

app = Flask(__name__)
app.config["SESSION_COOKIE_SAMESITE"] = "Lax"
app.json.ensure_ascii = False  # keep localized text readable in JSON/templates
app.jinja_env.globals["_"] = t
app.jinja_env.globals["language"] = LANGUAGE

# Session key also comes from .env; if missing, it is generated and saved.
_secret = os.environ.get("SECRET_KEY", "")
if not _secret:
    _secret = secrets.token_hex(32)
    ENV_FILE.touch(exist_ok=True)
    set_key(str(ENV_FILE), "SECRET_KEY", _secret)
app.secret_key = _secret
app.permanent_session_lifetime = timedelta(days=30)


# ---------------------------------------------------------------
# Process control (independent of the panel: always looked up by
# executable name, so it works even after restarting the panel)
# ---------------------------------------------------------------

NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)  # avoids a console window flashing under pythonw
_ACTION_LOCK = threading.Lock()  # prevents two simultaneous "Start" clicks from spawning two instances


def llama_running() -> bool:
    # No text=True: tasklist uses the OEM code page on Windows (localized output)
    r = subprocess.run(
        ["tasklist", "/FI", f"IMAGENAME eq {PROC_NAME}", "/FO", "CSV", "/NH"],
        capture_output=True, creationflags=NO_WINDOW,
    )
    return PROC_NAME.encode().lower() in (r.stdout or b"").lower()


def health_ready() -> bool:
    """Query the llama-server /health endpoint (IPv4, IPv6 and, if configured,
    a specific host — --host 'localhost' may bind only to ::1)."""
    hosts = ["127.0.0.1", "[::1]"]
    if HOST not in ("0.0.0.0", "::", "127.0.0.1", "localhost"):
        hosts.append(HOST)
    headers = {"Authorization": f"Bearer {API_KEY}"} if API_KEY else {}
    for h in hosts:
        req = urllib.request.Request(f"http://{h}:{PORT}/health", headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=2) as resp:
                if resp.status == 200:
                    return True
        except OSError:
            continue
    return False


def current_status() -> str:
    if not llama_running():
        return "stopped"
    return "ready" if health_ready() else "loading"


def build_cmd() -> list[str]:
    """Build the llama-server command line from config.yaml."""
    cmd = [EXE, "-m", MODEL]
    if GPU_EXPERTS is not None:
        # Experts from layers 0..gpu_experts-1 on the device, the rest on CPU (-ot).
        rules = ["per_layer_token_embd=CPU"]
        if GPU_EXPERTS > 0:
            layers = "|".join(str(i) for i in range(GPU_EXPERTS))
            rules.append(f"blk\\.({layers})\\.ffn_.*_exps={DEVICE}")
        rules.append("ffn_.*_exps=CPU")
        cmd += ["-ot", ",".join(rules)]
    if CTX is not None:
        cmd += ["-c", str(CTX)]
    cmd += [
        "--host", HOST, "--port", str(PORT),
        "--alias", ALIAS, "--api-key", API_KEY,
        *EXTRA_ARGS,
    ]
    return cmd


def start_server() -> tuple[bool, str]:
    """Start llama-server if (and only if) no instance is running.
    Returns (ok, result); on error, result is the message shown in the panel."""
    with _ACTION_LOCK:
        if llama_running():
            return True, "already_running"
        if not API_KEY:
            return False, t("error.api_key_missing")
        if not Path(EXE).is_file():
            return False, t("error.executable_not_found", path=EXE)
        if not Path(MODEL).is_file():
            return False, t("error.model_not_found", path=MODEL)
        cmd = build_cmd()
        with open(LOG_FILE, "a", encoding="utf-8", errors="replace") as log:
            stamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
            log.write(f"\n{t('log.starting_server', time=stamp)}\n")
            flags = subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP
            subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, creationflags=flags)
        return True, "starting"


def stop_server() -> None:
    """Kill only llama-server.exe by name (taskkill) and wait until it exits."""
    with _ACTION_LOCK:
        subprocess.run(["taskkill", "/F", "/IM", PROC_NAME], capture_output=True,
                       creationflags=NO_WINDOW)
        for _ in range(25):  # wait for the process to disappear (up to ~5s)
            if not llama_running():
                break
            time.sleep(0.2)


def log_tail() -> str:
    try:
        with open(LOG_FILE, encoding="utf-8", errors="replace") as f:
            return "".join(deque(f, maxlen=TAIL_LINES))
    except OSError:
        return ""


# ---------------------------------------------------------------
# Routes
# ---------------------------------------------------------------

def _csrf() -> str:
    if "csrf" not in session:
        session["csrf"] = secrets.token_hex(16)
    return session["csrf"]


@app.get("/")
def index():
    if not session.get("auth"):
        return redirect(url_for("login"))
    return render_template("index.html", csrf=_csrf(), chat_port=PORT)


@app.route("/login", methods=["GET", "POST"])
def login():
    token = _csrf()
    error = None
    if not PANEL_PASSWORD:
        return render_template("login.html", csrf=token,
                               error=t("login.missing_panel_password")), 503
    if request.method == "POST":
        if not secrets.compare_digest(request.form.get("csrf", "").encode(),
                                      token.encode()):
            abort(400)
        if secrets.compare_digest(request.form.get("password", "").encode(),
                                  PANEL_PASSWORD.encode()):
            session.clear()
            session["auth"] = True
            session.permanent = True
            return redirect(url_for("index"))
        error = t("login.incorrect_password")
    return render_template("login.html", csrf=token, error=error)


@app.get("/logout")
def logout():
    session.clear()
    return redirect(url_for("login"))


@app.post("/api/action")
def action():
    """Only accepts the fixed actions 'start' and 'stop' (with CSRF)."""
    if not session.get("auth"):
        return jsonify(error=t("error.not_authenticated")), 401
    if not secrets.compare_digest(request.headers.get("X-CSRF-Token", "").encode(),
                                  _csrf().encode()):
        abort(400)
    act = (request.get_json(silent=True) or {}).get("action")
    if act == "start":
        ok, result = start_server()
        if not ok:
            return jsonify(error=result, status=current_status()), 409
    elif act == "stop":
        stop_server()
        result = "stopped"
    else:
        abort(400)  # any path/argument coming from the browser: ignored
    return jsonify(result=result, status=current_status())


@app.get("/api/status")
def api_status():
    if not session.get("auth"):
        return jsonify(error=t("error.not_authenticated")), 401
    return jsonify(status=current_status(), log=log_tail(), chat_port=PORT)


if __name__ == "__main__":
    if not PANEL_PASSWORD:
        print(t("console.warning_panel_password"))
    if not API_KEY:
        print(t("console.warning_api_key"))
    print(t("console.panel_url", host=PANEL["host"], port=PANEL["port"]))
    app.run(host=str(PANEL["host"]), port=int(PANEL["port"]), threaded=True)
