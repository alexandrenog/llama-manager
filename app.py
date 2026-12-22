"""llama-manager — painel web para ligar/desligar o llama-server (llama.cpp).

- Caminhos e parâmetros: config.yaml (copie de config.yaml.example)
- Senha do painel, api-key e chave de sessão: .env (copie de .env.example)
- Ações fixas: ligar / desligar / status / log (nada vindo do navegador).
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

BASE_DIR = Path(__file__).resolve().parent
ENV_FILE = BASE_DIR / ".env"
CONFIG_FILE = BASE_DIR / "config.yaml"
load_dotenv(ENV_FILE)

if not CONFIG_FILE.exists():
    raise SystemExit(
        "config.yaml não encontrado. Copie config.yaml.example para config.yaml e edite."
    )

with open(CONFIG_FILE, encoding="utf-8") as f:
    CONFIG = yaml.safe_load(f) or {}

LLAMA = CONFIG["llama_server"]
PAINEL = CONFIG["painel"]
LOGCFG = CONFIG.get("log", {})

EXE = str(LLAMA["exe"])
MODEL = str(LLAMA["model"])
HOST = str(LLAMA["host"])
PORT = int(LLAMA["port"])
ALIAS = str(LLAMA.get("alias", "llama-server"))
# gpu_experts e ctx são opcionais: se omitidos, o painel não monta -ot / -c.
GPU_EXPERTS_CFG = LLAMA.get("gpu_experts")
GPU_EXPERTS = int(GPU_EXPERTS_CFG) if GPU_EXPERTS_CFG is not None else None
DEVICE = str(LLAMA.get("device", "Vulkan0"))
CTX_CFG = LLAMA.get("ctx")
CTX = int(CTX_CFG) if CTX_CFG is not None else None
EXTRA_ARGS = [str(a) for a in LLAMA.get("extra_args", [])]
PROC_NAME = Path(EXE).name  # llama-server.exe

LOG_FILE = Path(LOGCFG.get("file", "logs/llama-server.log"))
if not LOG_FILE.is_absolute():
    LOG_FILE = BASE_DIR / LOG_FILE
LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
TAIL_LINES = int(LOGCFG.get("tail_lines", 60))

PANEL_PASSWORD = os.environ.get("PANEL_PASSWORD", "")
API_KEY = os.environ.get("LLAMA_API_KEY", "")

app = Flask(__name__)
app.config["SESSION_COOKIE_SAMESITE"] = "Lax"

# Chave de sessão também vem do .env; se não existir, é gerada e gravada.
_secret = os.environ.get("SECRET_KEY", "")
if not _secret:
    _secret = secrets.token_hex(32)
    ENV_FILE.touch(exist_ok=True)
    set_key(str(ENV_FILE), "SECRET_KEY", _secret)
app.secret_key = _secret
app.permanent_session_lifetime = timedelta(days=30)


# ---------------------------------------------------------------
# Controle do processo (independente do painel: sempre pelo nome
# do executável, então funciona mesmo após reiniciar o painel)
# ---------------------------------------------------------------

NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)  # evita janela de console piscando sob pythonw
_ACTION_LOCK = threading.Lock()  # impede dois "Ligar" simultâneos de subir duas instâncias


def llama_running() -> bool:
    # Sem text=True: o tasklist usa a codepage OEM do Windows (localizada)
    r = subprocess.run(
        ["tasklist", "/FI", f"IMAGENAME eq {PROC_NAME}", "/FO", "CSV", "/NH"],
        capture_output=True, creationflags=NO_WINDOW,
    )
    return PROC_NAME.encode().lower() in (r.stdout or b"").lower()


def health_ready() -> bool:
    """Consulta /health do llama-server (IPv4, IPv6 e, se configurado,
    um host específico — --host 'localhost' pode prender só no ::1)."""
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
        return "desligado"
    return "pronto" if health_ready() else "carregando"


def build_cmd() -> list[str]:
    """Monta o comando do llama-server a partir do config.yaml."""
    cmd = [EXE, "-m", MODEL]
    if GPU_EXPERTS is not None:
        # Experts das camadas 0..gpu_experts-1 no device, o resto na CPU (-ot).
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
    """Liga o llama-server se (e só se) não houver instância.
    Retorna (ok, resultado); em erro, resultado é a mensagem exibida no painel."""
    with _ACTION_LOCK:
        if llama_running():
            return True, "ja_estava_ligado"
        if not API_KEY:
            return False, "LLAMA_API_KEY não definido no .env."
        if not Path(EXE).is_file():
            return False, f"Executável não encontrado: {EXE}"
        if not Path(MODEL).is_file():
            return False, f"Arquivo do modelo não encontrado: {MODEL}"
        cmd = build_cmd()
        with open(LOG_FILE, "a", encoding="utf-8", errors="replace") as log:
            log.write(f"\n==== {datetime.now().strftime('%Y-%m-%d %H:%M:%S')} "
                      f"ligando llama-server ====\n")
            flags = subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP
            subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, creationflags=flags)
        return True, "ligando"


def stop_server() -> None:
    """Mata apenas o llama-server.exe, por nome (taskkill), e aguarda sumir."""
    with _ACTION_LOCK:
        subprocess.run(["taskkill", "/F", "/IM", PROC_NAME], capture_output=True,
                       creationflags=NO_WINDOW)
        for _ in range(25):  # espera o processo desaparecer (até ~5s)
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
# Rotas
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
                               error="PANEL_PASSWORD não definido no .env."), 503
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
        error = "Senha incorreta."
    return render_template("login.html", csrf=token, error=error)


@app.get("/logout")
def logout():
    session.clear()
    return redirect(url_for("login"))


@app.post("/api/action")
def action():
    """Só aceita as ações fixas 'start' e 'stop' (com CSRF)."""
    if not session.get("auth"):
        return jsonify(error="nao_autenticado"), 401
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
        result = "desligado"
    else:
        abort(400)  # caminho/argumento qualquer vindo do browser: ignorado
    return jsonify(result=result, status=current_status())


@app.get("/api/status")
def api_status():
    if not session.get("auth"):
        return jsonify(error="nao_autenticado"), 401
    return jsonify(status=current_status(), log=log_tail(), chat_port=PORT)


if __name__ == "__main__":
    if not PANEL_PASSWORD:
        print("AVISO: PANEL_PASSWORD não definido no .env")
    if not API_KEY:
        print("AVISO: LLAMA_API_KEY não definido no .env")
    print(f"llama-manager em http://{PAINEL['host']}:{PAINEL['port']}")
    app.run(host=str(PAINEL["host"]), port=int(PAINEL["port"]), threaded=True)
