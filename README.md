# 🦙 llama-manager

Painel web (Flask) para **ligar e desligar o llama-server** (llama.cpp) pelo
navegador — inclusive do celular, na mesma rede local.

## Arquivos

| Arquivo | Função |
|---|---|
| `app.py` | Painel Flask (login, ações fixas, status, log) |
| `config.yaml.example` | Modelo de configuração de caminhos e parâmetros |
| `config.yaml` | Sua configuração local (fora do Git; copie do exemplo) |
| `.env.example` | Modelo das variáveis de ambiente (senha, api-key, sessão) |
| `.env` | Suas variáveis locais (fora do Git; copie do exemplo) |
| `templates/` | Páginas de login e do painel (pt-BR, responsivas) |
| `static/` | Estilos do painel |
| `logs/llama-server.log` | Log do llama-server (mostrado no painel; fora do Git) |

## Instalação

```powershell
pip install -r requirements.txt
Copy-Item .env.example .env
Copy-Item config.yaml.example config.yaml
python app.py
```

Depois edite:

- **`.env`**: troque `PANEL_PASSWORD` (senha do painel) e `LLAMA_API_KEY`
  (api-key usada pelo llama-server). `SECRET_KEY` é gerada sozinha na
  primeira execução se ficar vazia.
- **`config.yaml`**: caminhos do `llama-server.exe` e do modelo `.gguf`,
  porte/host, contexto e demais argumentos.

Acesse `http://localhost:5000` (ou `http://127.0.0.1:5000`).

## Configuração (`config.yaml`)

- `llama_server.exe` / `llama_server.model`: caminhos do executável e do
  arquivo `.gguf`.
- `llama_server.host` / `port`: onde o llama-server escuta (`0.0.0.0` aceita
  conexões da rede local; `127.0.0.1`, só do próprio PC).
- `llama_server.alias`: nome do modelo exibido no chat.
- `llama_server.ctx`: tamanho do contexto (`-c`). Se omitido, vale o padrão
  do modelo (ou o `-c` que estiver em `extra_args`).
- `llama_server.gpu_experts` / `device` (opcionais): para modelos MoE, coloca
  os experts das camadas `0..N-1` no device indicado e o resto na CPU,
  gerando a regra `-ot` automaticamente (ex.: `gpu_experts: 2` →
  `blk\.(0|1)\.ffn_.*_exps=Vulkan0`; `gpu_experts: 0` → experts só na CPU).
  Se `gpu_experts` for omitido, nenhuma regra `-ot` é montada.
- `llama_server.extra_args`: demais argumentos do llama-server. `-m`, `-c`,
  `--host`, `--port`, `--alias` e `--api-key` são montados pelo painel.
- `painel.host` / `port`: endereço do painel (`0.0.0.0` para acessar pelo
  celular).
- `log.file` / `log.tail_lines`: arquivo de log e quantas linhas finais o
  painel mostra.

## Como funciona

- **Ligar** só executa se não houver `llama-server.exe` rodando → nunca duas
  instâncias. Antes de iniciar, o painel confere se a api-key está no `.env`
  e se o executável e o modelo existem; se algo faltar, mostra o erro no
  painel.
- **Desligar** faz `taskkill /F /IM llama-server.exe` → funciona mesmo se o
  painel tiver sido reiniciado (o processo é sempre localizado pelo nome).
- **Status**: processo via `tasklist` + endpoint `/health` do llama-server
  → `Desligado` / `Carregando modelo…` / `Pronto`.
- **Segurança**: login por senha (sessão de 30 dias), token CSRF em todas as
  ações e o painel só aceita as ações fixas `start`/`stop` — nada de caminhos,
  comandos ou argumentos vindos do navegador. O painel não inicia login se
  `PANEL_PASSWORD` estiver vazio.

> O painel usa HTTP simples e foi feito para a rede local. Não exponha as
> portas diretamente na internet.

## Acessar pelo celular

1. No `config.yaml`, deixe `painel.host` e `llama_server.host` como `0.0.0.0`.
2. Painel: `http://<IP-DO-PC>:5000`
3. Chat llama.cpp: link no painel, usando o mesmo IP na porta do
   `llama_server.port` (ex.: `http://<IP-DO-PC>:8080/`). Se pedir api-key,
   use a do `.env`.
4. Dica: no Chrome do Android, "Adicionar à tela inicial" vira um app.

O IP do PC aparece no `ipconfig` (ou veja `Get-NetIPAddress`). Se o IP mudar,
o link do chat acompanha porque o painel usa o mesmo hostname da página.

## Firewall (requer administrador)

Abra o PowerShell **como administrador** e libere as portas configuradas
(exemplo com 5000 e 8080):

```powershell
netsh advfirewall firewall add rule name="llama-manager painel 5000" dir=in action=allow protocol=TCP localport=5000 profile=private remoteip=LocalSubnet
netsh advfirewall firewall add rule name="llama-server chat 8080" dir=in action=allow protocol=TCP localport=8080 profile=private remoteip=LocalSubnet
```

As regras valem só para o perfil **Privado** e a sub-rede local
(`remoteip=LocalSubnet`). Se a rede estiver como **Pública** (Configurações →
Rede → propriedades, ou `Get-NetConnectionProfile`), troque para Privada:

```powershell
Set-NetConnectionProfile -InterfaceAlias "Ethernet" -NetworkCategory Private
```

## Ligar / desligar o painel

O painel é um processo Python separado do llama-server: desligar o painel
**não** desliga o llama-server (ele continua rodando até você clicar em
"Desligar" no painel).

- **Ligar:** duplo clique em `start-panel.bat` (inicia com `pythonw`, sem
  janela de console) ou `python app.py` em um terminal.
- **Desligar:** duplo clique em `stop-panel.bat` ou, no PowerShell:

```powershell
Stop-Process -Id (Get-NetTCPConnection -LocalPort 5000 -State Listen).OwningProcess -Force
```

Se mudar `painel.port` no `config.yaml`, troque a porta 5000 nos comandos
acima e no `stop-panel.bat`.

## Início automático no logon (opcional)

Para iniciar o painel junto com o Windows, crie um atalho na pasta
**Inicializar** (`Win+R` → `shell:startup`) apontando para `pythonw.exe` com
o caminho completo do `app.py`, ou use o PowerShell:

```powershell
$startup = [Environment]::GetFolderPath('Startup')
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $startup 'llama-manager.lnk'))
$lnk.TargetPath = 'pythonw.exe'
$lnk.Arguments = '"' + (Resolve-Path .\app.py).Path + '"'
$lnk.WorkingDirectory = (Get-Location).Path
$lnk.Save()
```

Para desativar, apague `llama-manager.lnk` da pasta Inicializar.
