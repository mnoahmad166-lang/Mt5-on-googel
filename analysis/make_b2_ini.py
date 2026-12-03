"""Build the B2 strategy-tester INIs from the private login INI.

The password is read from the private login file and written into the tester
INI with mode 600; it is never printed.
"""
from __future__ import annotations

import os
import stat

PREFIX = os.path.expanduser("~/.wine-mt5")
LOGIN = os.path.join(PREFIX, "drive_c", "mt5-login.ini")
EXPERT = "HolaPrime2K_B2_H1BreakoutEA"
SYMBOLS = "XAUUSD,EURUSD,GBPUSD,USDJPY,NASUSD,U30USD"


def read_login() -> dict[str, str]:
    out: dict[str, str] = {}
    with open(LOGIN, "r", errors="ignore") as fh:
        for line in fh:
            if "=" in line and not line.strip().startswith(";"):
                k, v = line.split("=", 1)
                out[k.strip()] = v.strip()
    return out


def write_ini(name: str, frm: str, to: str, report: str, risk: float,
              fixed_lots: float, machine: bool, tag: str) -> None:
    login = read_login()
    ini = f"""\
[Common]
Login={login['Login']}
Password={login['Password']}
Server={login['Server']}
KeepPrivate=1
NewsEnable=0

[Tester]
Expert={EXPERT}
Symbol=XAUUSD
Period=M1
Optimization=0
Model=1
FromDate={frm}
ToDate={to}
ForwardMode=0
Deposit=2000
Currency=USD
ProfitInPips=0
Leverage=100
ExecutionMode=0
Visual=0
Report={report}
ReplaceReport=1
ShutdownTerminal=0

[TesterInputs]
InpSymbols={SYMBOLS}
InpRiskPct={risk}
InpRiskBaseUSD=2000.0
InpFixedLots={fixed_lots}
InpStateMachine={'true' if machine else 'false'}
InpExport=true
InpRunTag={tag}
InpMagicBase=7620201
InpVerbose=true
InpDailyProfitLockUSD=0.0
"""
    path = os.path.join(PREFIX, "drive_c", f"{name}.ini")
    with open(path, "w", newline="\r\n") as fh:
        fh.write(ini)
    os.chmod(path, stat.S_IRUSR | stat.S_IWUSR)
    print(f"wrote {path} (report={report}, {frm}..{to})")


if __name__ == "__main__":
    write_ini("mt5-b2-parity", "2025.01.01", "2025.06.01", "b2_parity",
              0.75, 0.01, False, "parity")
    write_ini("mt5-b2-oos-075", "2026.06.01", "2026.11.30", "b2_oos_075",
              0.75, 0.0, False, "oos_075")
    write_ini("mt5-b2-oos-050", "2026.06.01", "2026.11.30", "b2_oos_050",
              0.50, 0.0, False, "oos_050")
    write_ini("mt5-b2-oos-075sm", "2026.06.01", "2026.11.30", "b2_oos_075sm",
              0.75, 0.0, True, "oos_075sm")
    write_ini("mt5-b2-full", "2024.11.01", "2026.11.30", "b2_full",
              0.75, 0.0, False, "full")
