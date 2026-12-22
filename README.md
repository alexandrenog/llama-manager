# 🦙 llama-manager

Web panel (Flask) to **start and stop llama-server** (llama.cpp) from a
browser — including from a phone on the same local network.

## 🤖 Install with an LLM agent

Copy the prompt below and paste it into an LLM agent that has access to your
Windows machine (terminal and file access). It will clone the repository,
install the dependencies, configure `.env` and `config.yaml`, and optionally
set up the firewall and auto-start.

```text
You are an AI agent with access to my Windows machine. Clone, install and configure the llama-manager project for me.

Repository: https://github.com/alexandrenog/llama-manager

Use the repository's README.md as the reference and follow these steps:

1. Check that git, Python 3.10+ and pip are available. If anything is missing, tell me how to install it (or install it with winget if I approve).
2. Ask me where to clone the project, then clone the repository there.
3. From the project folder, install the Python dependencies:
   pip install -r requirements.txt
4. Copy .env.example to .env. Ask me for PANEL_PASSWORD (panel login) and LLAMA_API_KEY (llama-server API key) and fill them in. Leave SECRET_KEY empty so the app generates it on first run. Never put secrets in config.yaml and never commit .env.
5. Copy config.yaml.example to config.yaml. Ask me for:
   - the full path to llama-server.exe (llama.cpp)
   - the full path to my .gguf model file
   - the model alias, context size (ctx) and interface language (en or pt-BR)
   - whether to use MoE expert offload (gpu_experts / device) and any extra llama-server arguments
   Then fill config.yaml with my answers. Keep panel.host and llama_server.host as 0.0.0.0 only if I want to access from other devices on my network; otherwise use 127.0.0.1.
6. Do NOT try to change Windows Firewall yourself (it requires an elevated Administrator console). At the end, if I want to access the panel/chat from other devices, give me the exact firewall commands from the README for me to run myself in an Administrator PowerShell, using the panel and chat ports configured in config.yaml. If I ask for auto-start, create a Startup shortcut to start the panel with pythonw, following the README.
7. Start the panel (start-panel.bat or python app.py), verify that http://localhost:5000/login loads, and tell me the panel URL and chat URL.
8. Do not modify tracked source files unless needed to fix an installation error; if you do, show me the diff first. Never commit .env or config.yaml.

Ask before guessing any path or credential. When finished, summarize what you installed, what you configured, and any manual steps left.
```

## Files

| File | Purpose |
|---|---|
| `app.py` | Flask panel (login, fixed actions, status, log) |
| `i18n.py` | Small translation loader used by the app |
| `locales/` | Translation files (`en.json`, `pt-BR.json`) |
| `config.yaml.example` | Template for paths and parameters |
| `config.yaml` | Your local configuration (not tracked by Git; copy from the example) |
| `.env.example` | Template for environment variables (password, API key, session) |
| `.env` | Your local environment variables (not tracked by Git; copy from the example) |
| `templates/` | Login and panel pages (responsive) |
| `static/` | Panel styles |
| `logs/llama-server.log` | llama-server log (shown in the panel; not tracked by Git) |

## Installation

```powershell
pip install -r requirements.txt
Copy-Item .env.example .env
Copy-Item config.yaml.example config.yaml
python app.py
```

Then edit:

- **`.env`**: change `PANEL_PASSWORD` (panel password) and `LLAMA_API_KEY`
  (API key used by llama-server). `SECRET_KEY` is generated automatically on
  first run if left empty.
- **`config.yaml`**: paths to `llama-server.exe` and the `.gguf` model file,
  host/port, context size, language and extra arguments.

Open `http://localhost:5000` (or `http://127.0.0.1:5000`).

## Configuration (`config.yaml`)

- `language`: language for the web interface and for console/log messages.
  Shipped options: `en` (default) and `pt-BR`.
- `llama_server.exe` / `llama_server.model`: paths to the executable and the
  `.gguf` file.
- `llama_server.host` / `port`: address llama-server listens on (`0.0.0.0`
  accepts connections from the local network; `127.0.0.1` only from this PC).
- `llama_server.alias`: model name displayed in the chat.
- `llama_server.ctx`: context size (`-c`). If omitted, the model default
  applies (or the `-c` given in `extra_args`).
- `llama_server.gpu_experts` / `device` (optional): for MoE models, places
  experts from layers `0..N-1` on the given device and the rest on the CPU,
  building the `-ot` rule automatically (e.g. `gpu_experts: 2` →
  `blk\.(0|1)\.ffn_.*_exps=Vulkan0`; `gpu_experts: 0` → all experts on CPU).
  If `gpu_experts` is omitted, no `-ot` rule is added.
- `llama_server.extra_args`: extra llama-server arguments, written as a
  mapping of `flag: value` pairs:

  ```yaml
  extra_args:
    -ngl: 999
    --temp: 1.0
    --jinja:          # blank value = flag with no argument
    --lora: [a.gguf, b.gguf]   # list = repeat the flag for each item
  ```

  Values are passed exactly as written (so `on`/`off` stay text instead of
  becoming booleans). The old flat list format (`- '-ngl'`, `- '999'`) is
  still accepted. `-m`, `-c`, `--host`, `--port`, `--alias` and `--api-key`
  are built by the panel, and `-ot` is built when `gpu_experts` is set.
- `panel.host` / `port`: panel address (`0.0.0.0` to access from a phone).
- `log.file` / `log.tail_lines`: log file and how many trailing lines the
  panel displays.

## Localization (i18n)

The active language is set by `language` in `config.yaml` and applies to the
login page, the panel, API error messages, startup console messages and the
"starting llama-server" line written to the log. Dates/times in the panel
follow the same language.

To add a language, create `locales/<code>.json` with the same keys as
`locales/en.json`, then set `language: '<code>'` in `config.yaml`. Missing
keys fall back to English.

## How it works

- **Start** only runs if no `llama-server.exe` is running → never two
  instances. Before starting, the panel checks that the API key is set in
  `.env` and that the executable and model file exist; if anything is
  missing, the error is shown in the panel.
- **Stop** runs `taskkill /F /IM llama-server.exe` → works even after the
  panel is restarted (the process is always found by name).
- **Status**: process via `tasklist` + llama-server `/health` endpoint
  → `Stopped` / `Loading model…` / `Ready`.
- **Security**: password login (30-day session), CSRF token on every action,
  and the panel only accepts the fixed actions `start`/`stop` — no paths,
  commands or arguments come from the browser. Login is disabled while
  `PANEL_PASSWORD` is empty.

> The panel uses plain HTTP and is intended for the local network. Do not
> expose its ports directly to the internet.

## Access from a phone

1. In `config.yaml`, keep `panel.host` and `llama_server.host` set to `0.0.0.0`.
2. Panel: `http://<PC-IP>:5000`
3. llama.cpp chat: the link in the panel, using the same IP and the
   `llama_server.port` (e.g. `http://<PC-IP>:8080/`). If it asks for an API
   key, use the one from `.env`.
4. Tip: in Chrome on Android, "Add to Home screen" turns it into an app.

The PC IP shows up in `ipconfig` (or `Get-NetIPAddress`). If the IP changes,
the chat link follows because the panel uses the same hostname as the page.

## Firewall (requires administrator)

Open PowerShell **as administrator** and allow the configured ports
(example with 5000 and 8080):

```powershell
netsh advfirewall firewall add rule name="llama-manager panel 5000" dir=in action=allow protocol=TCP localport=5000 profile=private remoteip=LocalSubnet
netsh advfirewall firewall add rule name="llama-server chat 8080" dir=in action=allow protocol=TCP localport=8080 profile=private remoteip=LocalSubnet
```

The rules apply only to the **Private** profile and the local subnet
(`remoteip=LocalSubnet`). If the network is set to **Public** (Settings →
Network → properties, or `Get-NetConnectionProfile`), switch it to Private:

```powershell
Set-NetConnectionProfile -InterfaceAlias "Ethernet" -NetworkCategory Private
```

## Starting / stopping the panel

The panel is a separate Python process from llama-server: stopping the panel
does **not** stop llama-server (it keeps running until you click "Stop" in
the panel).

- **Start / restart:** double-click `start-panel.bat` — it stops any panel
  instance already running for this project and starts a fresh one with
  `pythonw` (no console window). Use it after updating the code. You can
  also run `python app.py` in a terminal (stop any running panel first to
  avoid duplicate instances).
- **Stop:** double-click `stop-panel.bat` (stops all panel instances for
  this project) or, in PowerShell:

```powershell
Stop-Process -Id (Get-NetTCPConnection -LocalPort 5000 -State Listen).OwningProcess -Force
```

If you change `panel.port` in `config.yaml`, use the new port in the
PowerShell command above; the batch files find the panel by its script path.

## Automatic start on sign-in (optional)

To start the panel together with Windows, create a shortcut in the
**Startup** folder (`Win+R` → `shell:startup`) that runs `pythonw.exe` with
the full path to `app.py`, or use PowerShell (from the project folder):

```powershell
$startup = [Environment]::GetFolderPath('Startup')
$shortcutPath = Join-Path $startup 'llama-manager.lnk'
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcutPath)
$lnk.TargetPath = 'pythonw.exe'
$lnk.Arguments = '"' + (Resolve-Path .\app.py).Path + '"'
$lnk.WorkingDirectory = (Get-Location).Path
$lnk.Save()
```

To disable it, delete `llama-manager.lnk` from the Startup folder.
