# MT5 + mt5-quant setup runbook

This runbook captures the tested Ubuntu 24.04 (Noble) Google Cloud Shell setup. It provisions MT5 and its MCP bridge. Keep credentials private; use placeholders below and never commit a filled login file.

## 1. Install WineHQ Staging and X display tools

Wine 9 caused MT5's false “A debugger has been found running” popup. WineHQ Staging 11.23 ran the installed MT5 build 6361 without that popup.

```bash
sudo dpkg --add-architecture i386
sudo apt-get update
sudo apt-get install -y ca-certificates curl gnupg
sudo install -d -m 755 /etc/apt/keyrings
curl -fsSL https://dl.winehq.org/wine-builds/winehq.key \
  | gpg --dearmor \
  | sudo tee /etc/apt/keyrings/winehq-archive.key >/dev/null
curl -fsSL https://dl.winehq.org/wine-builds/ubuntu/dists/noble/winehq-noble.sources \
  | sudo tee /etc/apt/sources.list.d/winehq-noble.sources >/dev/null
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --install-recommends \
  winehq-staging xvfb xdotool x11-apps imagemagick libegl1 libegl1:i386 osslsigncode
wine --version
```

Use a persistent prefix for all MT5 commands:

```bash
export WINEPREFIX="$HOME/.wine-mt5"
mkdir -p "$WINEPREFIX"
```

On first Wine launch, install Wine Mono if prompted. The tested headless setup accepted its dialog through `xdotool` in Xvfb.

## 2. Download and install the official Hola Prime terminal

Use the broker's official platform download (the MetaQuotes-branded generic installer may install a different broker terminal):

```bash
mkdir -p "$HOME/mt5-project"
curl -fL 'https://download.terminal.free/cdn/web/hola.prime.ltd/mt5/holaprime5setup.exe' \
  -o "$HOME/mt5-project/holaprime5setup.exe"
osslsigncode verify "$HOME/mt5-project/holaprime5setup.exe"
```

The checked installer was signed by MetaQuotes Ltd and verified successfully. The wrapper installer has no verified silent switch in this setup. It was run headlessly under Xvfb and advanced with `xdotool`; do not assume `/auto` works. For the observed 500x380 wizard, click Next at relative `(352,356)`, wait for installation and the Congratulations/Finish page, then click Finish at `(447,307)` (use `xdotool getwindowgeometry --shell WINDOW_ID` and adjust if the UI differs).

```bash
export WINEPREFIX="$HOME/.wine-mt5"
xvfb-run -a -s '-screen 0 1280x1024x24' wine "$HOME/mt5-project/holaprime5setup.exe"
```

The installed terminal path is:

```bash
export MT5="$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal"
```

The broker installer ships its own `Config/servers.dat` (encrypted/binary — it cannot be hand-edited). Launch the terminal once so it updates the broker server list. **Do not copy it into a generic `MetaTrader 5` install and expect that to help.**

> Verified on this host: `Program Files/MetaTrader 5/` is a *separate* 339 MB generic MetaTrader install, not a symlink to the broker terminal. Nothing needs it; the broker terminal at `Hola Prime MT5 Terminal/` (368 MB) is the only one used. It can be deleted to reclaim ~339 MB if disk pressure warrants it (it is not part of the tested pipeline).

Enforce the portable-install assumptions with these two symlinks inside the broker terminal (both are required, both are verified working):

```bash
# mt5-quant preflight reads lowercase config/common.ini
ln -sfn Config "$MT5/config"
# MetaEditor case fix for tools that look for lowercase metaeditor64.exe
[ -e "$MT5/metaeditor64.exe" ] || ln -s MetaEditor64.exe "$MT5/metaeditor64.exe"
ls -ld "$MT5/config" "$MT5/metaeditor64.exe"
```

And `Config/common.ini` (UTF-16LE, as MT5 writes it) must contain the account identity for mt5-quant, without a password:

```ini
[Common]
Login=YOUR_LOGIN
Server=HolaPrime-Server1
Environment=<keep the existing hash>
```

## 3. Install mt5-quant and connect Codex CLI

The tested checkout is `$HOME/mt5-project/mt5-quant`, with binary v1.34.3 at `$HOME/.local/bin/mt5-quant`. Install Rust/Cargo if absent, then:

```bash
mkdir -p "$HOME/mt5-project"
git clone https://github.com/masdevid/mt5-quant "$HOME/mt5-project/mt5-quant"
cd "$HOME/mt5-project/mt5-quant"
cargo install --path . --locked --root "$HOME/.local"
```

If that revision uses a setup wizard, run its documented setup command, then inspect the generated config: the tested Rust server expects flat YAML fields, and the wizard's nested YAML needed manual correction. Set its terminal path to `$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal/terminal64.exe` and its Wine prefix to `$HOME/.wine-mt5`. Check the repository README/config schema for the exact field names at the pinned revision.

Add the server to `~/.codex/config.toml` (adjust absolute paths for a different account):

```toml
[mcp_servers.mt5-quant]
command = "/home/USERNAME/.local/bin/mt5-quant"
args = ["--stdio"]
env = { MT5_MCP_HOME = "/home/USERNAME/mt5-project/mt5-quant", WINEPREFIX = "/home/USERNAME/.wine-mt5" }
```

Restart Codex CLI after editing the MCP config and confirm `mt5-quant` is listed among its MCP servers.

## 4. Login template and headless startup

Create `$HOME/.wine-mt5/drive_c/mt5-login.ini` with real values locally (replace placeholders; do not put secrets in this guide or source control):

```ini
[Common]
Login=YOUR_LOGIN
Server=YOUR_SERVER
Password=YOUR_PASSWORD
KeepPrivate=1
NewsEnable=0

[Charts]
MaxBars=1000

[Experts]
AllowLiveTrading=0
Enabled=0

[Tester]
```

Restrict access and launch in a virtual display:

```bash
chmod 600 "$HOME/.wine-mt5/drive_c/mt5-login.ini"
export WINEPREFIX="$HOME/.wine-mt5"
export MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
setsid xvfb-run -a wine "$MT5/terminal64.exe" '/config:C:\\mt5-login.ini' \
  >"$HOME/mt5-project/mt5.stdout.log" 2>&1 < /dev/null &
echo "launcher pid=$!"
```

Use the broker server name exactly as supplied by the server itself: **`HolaPrime-Server1`** (capital `P`; earlier notes/configs wrote `Holaprime-Server1`). The config argument is a Windows path. This config disables Expert Advisors and live trading.

> Important: `/config:` on a cold prefix loads settings but opens **no network socket**. Log in once interactively (`File -> Open an Account -> Hola Prime Ltd -> HolaPrime-Server1 -> Connect with an existing trade account`); MT5 then persists the credentials and later `/config:` starts authorize automatically.

## 5. Check terminal logs and connection

Logs are under `$MT5/logs/` with date-based names. MT5 logs may be UTF-16LE; decode before searching:

```bash
latest=$(find "$MT5/logs" -maxdepth 1 -type f -name '*.log' -printf '%T@ %p\n' \
  | sort -nr | head -1 | cut -d' ' -f2-)
printf 'Log: %s\n' "$latest"
iconv -f UTF-16LE -t UTF-8 "$latest" > "$HOME/mt5-project/terminal.log"
rg -i 'authorized|authorization|connected|connection|login|error|failed' \
  "$HOME/mt5-project/terminal.log"
```

Treat a successful connection as verified only when the decoded log contains an explicit successful authorization/connection entry for the expected login and server. A terminal window title or “initialized from start config” line only proves startup/config loading.

Verified working evidence (build 6361, account 71034):

```
'71034': authorized on HolaPrime-Server1 through Access Point 3
terminal synchronized with Hola Prime Ltd: 0 positions, 0 orders, 88 symbols
trading has been disabled - investor mode
```

The account is a demo in investor (read-only) mode, so live order entry is disabled by the broker; Strategy Tester runs still work. With 88 symbols synchronized, `XAUUSD` becomes available in Market Watch.

## 6. Backtest (downloads history)

A backtest requires market history and therefore downloads data. Do not run it during provisioning.

**The full verified workflow is in [`BACKTEST_PLAYBOOK.md`](BACKTEST_PLAYBOOK.md).** Short version:

```bash
# Requires an authorized session (section 5) and a staged EA in MQL5/Experts/.
./run_backtest.sh --ea ScutaZScoreEA --symbol XAUUSD --tf M5 \
  --from 2026.01.01 --to 2026.11.29
```

This builds a private tester INI from your `mt5-login.ini`, runs the Strategy Tester headlessly, archives `reports/<slug>.htm` + `reports/<slug>_equity.png`, and prints the metrics. Key facts:

- Gold symbol is **`XAUUSD`** (`GOLD` does not exist on this server).
- Report HTML is **UTF-16LE**; decode with `iconv -f UTF-16LE -t UTF-8` before parsing.
- MT5 writes `<Report>.htm` and `<Report>.png` into the **terminal install folder** (portable install), not into the repo.
- mt5-quant's `get_latest_report` reads its own DB and reports “No reports found” for terminal-launched runs; parse the HTML instead (the script does this).

## 6b. Disk-saving structure (verified: 4.8 GB home volume)

The home volume is small. What is protected and what is safe to clear:

- **Protected (never delete to save space):** `$HOME/.wine-mt5` (prefix, terminal, private INIs — ~2.9 GB), `$HOME/mt5-project/mt5-quant`, `ScutaZScoreEA.*`.
- **Safe to clear:** `~/.cache/uv`, `~/.cache/wine/*`, `~/.cache/cloud-code/*`, installer `.exe` files, stale editor temp data.
- **Reclaimable but optional:** the duplicate generic `Program Files/MetaTrader 5` tree (~339 MB, unused by the tested pipeline) and the 339 MB installer if still present.
- **Created by backtests:** `$MT5/Tester/bases/<server>/history/<symbol>` (M1 history, ~90 MB for XAUUSD M5 2026) and generated `$MT5/<Report>.htm`/`.png` (the 2026 report is ~1.8 MB). Archive reports to `reports/` and prune stale `$MT5/*.htm` if space is tight.

Verified state after the Checkpoint #4 cleanup: 91% used / ~457 MB free. Reaching <85% requires deleting the prefix or installed toolchains, which the guardrails forbid.

## 7. Restore packages after a Cloud Shell container reset

Save as `$HOME/mt5-project/restore_env.sh`. It restores system packages and the WineHQ source; user files in `$HOME` (prefix, terminal, repository, configs) must also have persisted or be restored separately.

```bash
cat > "$HOME/mt5-project/restore_env.sh" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
source /etc/os-release
if [[ "$ID" != ubuntu || "$VERSION_CODENAME" != noble ]]; then
  echo "This recovery script targets Ubuntu 24.04 (noble)." >&2
  exit 1
fi
sudo dpkg --add-architecture i386
sudo apt-get update
sudo apt-get install -y ca-certificates curl gnupg
sudo install -d -m 755 /etc/apt/keyrings
curl -fsSL https://dl.winehq.org/wine-builds/winehq.key \
  | gpg --dearmor \
  | sudo tee /etc/apt/keyrings/winehq-archive.key >/dev/null
curl -fsSL https://dl.winehq.org/wine-builds/ubuntu/dists/noble/winehq-noble.sources \
  | sudo tee /etc/apt/sources.list.d/winehq-noble.sources >/dev/null
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  winehq-staging xvfb xdotool x11-apps imagemagick libegl1 libegl1:i386 osslsigncode
SCRIPT
chmod 700 "$HOME/mt5-project/restore_env.sh"
```


## 8. Graphify and durable project memory

Graphify's official PyPI distribution is `graphifyy`; the CLI is `graphify`. Install it (Python 3.11.5+ and `uv`):

```bash
uv tool install graphifyy
export PATH="$HOME/.local/bin:$PATH"
cd "$HOME/mt5-project"
graphify install --project --platform codex
graphify extract . --code-only --cargo --no-gitignore
graphify cluster-only . --no-label
```

The project integration and graph are saved in `.codex/skills/graphify/`, `.codex/hooks.json`, and `graphify-out/`. The local code-only build uses no model/API and outputs `graph.json`, `GRAPH_REPORT.md`, and (unless `--no-viz` is selected) `graph.html`. For later refreshes, repeat the two `extract` and `cluster-only` commands. `AGENTS.md` is the project-level Codex memory; `CHECKPOINTS.md` is the dated state history. They are available to sessions working from this project directory and persist only as long as the project files persist or are copied/shared.

## 9. Recovery and launch

After system packages are reset, run:

```bash
"$HOME/mt5-project/restore_env.sh"
```

It re-adds the WineHQ Noble repository and installs WineHQ Staging, Xvfb, xdotool, and supporting packages. It starts MT5 under a fresh Xvfb display only if the terminal and private `$HOME/.wine-mt5/drive_c/mt5-login.ini` exist and no terminal process is detected. It never creates or prints credentials. If Cloud Shell also removed user files, restore the Wine prefix, installer, terminal, and MCP binary/config separately before expecting MT5 to start. Starting MT5 does not itself prove broker authorization; use the UTF-16LE log procedure in section 5.
