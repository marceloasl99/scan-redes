# scan-it-ot-network — Detailed Documentation

> Complete project document: purpose, constraints, architecture, technical
> decisions, usage, security and limitations. Read before operating in
> production.

---

## 1. Project purpose

Automatically and **read-only** map and inventory the **industrial and IT (IT/OT)
networks** of a company's plants/sites, using **Cisco** switches and
**FortiGate** firewalls.

The final deliverable for each site is:

- `Inventory_<SITE>.txt` — full report with every `show` command output from
  all switches, organized per device
- `NetworkMap_<SITE>.html` — semi-finished 2D map (per-switch cards, VLANs,
  alerts, SVG topology) to be refined in Copilot
- `Switches_Alive_<SITE>.csv` — scan results (ping + SSH login per IP)

These files feed **Copilot** to generate the final 3D network diagram
(topology, VLANs, trunks, IPs, IT/OT dependencies), complemented with the
manual FortiGate data.

---

## 2. Environment constraints and requirements

Requirements gathered throughout the project — **all mandatory**:

| # | Constraint | How it was addressed |
|---|---|---|
| 1 | Cisco switch login is **user + password** | Password asked once via `Read-Host -AsSecureString`, never saved to disk |
| 2 | **Nothing can be installed** on the Windows Server (jump host) | No module/program installed; uses only native Windows binaries |
| 3 | **No third-party DLL/binary** (Defender risk) | SSH.NET/Posh-SSH removed; uses only Microsoft `ssh.exe` and `csc.exe` |
| 4 | Everything must be **read-only**, including on Windows | Strict allowlist (`exit` / `show ...`) in code; local `known_hosts` inside the project/site folder (never touches `~/.ssh`); `PubkeyAuthentication=no`; no global env vars changed |
| 5 | Collection must be **parallel** (4 switches at a time) | Runspace pool with 4 simultaneous workers |
| 6 | Scripts copied **once** to the machine, **one folder per site** | `sites\<NAME>\config.ps1` per plant; outputs and `known_hosts` inside each folder |
| 7 | A single `.bat` that asks for user/password and does everything | `Run-Collection.bat` → `Collect-Network.ps1` |
| 8 | Customizable for any network | `CONFIGURACAO` block / `config.ps1` per site |
| 9 | Pre-defined user, only type the password | Optional `$SshUserPadrao` at the top of `Collect-Network.ps1` (or `$SshUser` in the individual scripts); password always asked interactively |

---

## 3. Architecture

```
Run-Collection.bat
      |
      v
Collect-Network.ps1  (orchestrator)
  |-- reads sites\*\config.ps1  (plant, IP range, port)
  |-- asks for SSH user + password ONCE
  |-- for each site:
  |     STEP 1 - parallel scan: ping + SSH login per IP  -> Switches_Alive_<P>.csv
  |     STEP 2 - parallel collection (4 workers): ~45 'show' -> Inventory_<P>.txt
  |     STEP 3 - Generate-NetworkMap.ps1                    -> NetworkMap_<P>.html
  |
  v
SshHelper.ps1  (SSH functions)
  |-- native ssh.exe (System32\OpenSSH)
  |-- AskPass.exe compiled on 1st run by csc.exe (.NET Framework)
  |     from AskPass.cs (18 lines, open in the repo)
  |-- authentication: password via SSH_ASKPASS_REQUIRE=force
```

### Alternative flow (individual scripts)

`Scan-Switches.ps1` (Step 1) → `Collect-SwitchInfo.ps1` (Step 2) →
`Generate-NetworkMap.ps1` (automatic). Same SSH engine, sequential
execution — useful to test a single site in isolation.

---

## 4. Project files

| File | Role |
|---|---|
| `Run-Collection.bat` | Double-click launcher that calls the orchestrator |
| `Collect-Network.ps1` | Orchestrator: site loop, single login (wiped in `finally`), 4-way parallelism, 1024-IP cap, timeouts, generates HTML in-process |
| `SshHelper.ps1` | Microsoft signature check (`ssh.exe`/`csc.exe`), IPv4/user/port validation, read-only allowlist, `ConvertFrom-IpRange`, `Initialize-AskPass` (with confirmation), `Invoke-SshCommand` with local `known_hosts` and `PubkeyAuthentication=no` |
| `AskPass.cs` | Password helper source (18 lines) — single function: print `SN_SSH_PASS` |
| `AskPass.exe` | **Generated** after confirmation (gitignored); local unsigned executable, compiled by Microsoft `csc.exe` |
| `Scan-Switches.ps1` | Individual Step 1: ping + SSH handshake per IP → CSV |
| `Collect-SwitchInfo.ps1` | Individual Step 2: sequential collection (read-only allowlist) → TXT + in-process HTML |
| `Generate-NetworkMap.ps1` | Parses the TXT and generates the offline interactive bilingual (**PT-BR / EN**) 2D HTML inside the site folder (`-OutputDir`, `-Lang pt\|en`): hierarchical 2D canvas **without overlap**, **6 themes** (Dark Navy, OLED Black, Graphite Dark Gray, Industrial OT Dark, Light White, Soft Light Gray), cursor-anchored scroll zoom, floating mouse-over tooltip (switch data + ports + VLANs), option to hide the right panel for fullscreen (F11), lateral drag-and-drop, VLAN highlighting, `#topo-data` JSON for Copilot, 11 filterable tabs, and optional offline CVE matching |
| `FortiGate-CLI-Commands.txt` | Read-only FortiGate CLI commands for **manual** collection (no `config`/`debug`) |
| `known_hosts` | **Generated** locally inside each site folder (gitignored); avoids touching `%USERPROFILE%\.ssh\known_hosts` |
| `sites\<NAME>\config.ps1` | Per-site config: `$Planta`, `$IpInicio`, `$IpFim`, `$SshPort`, optional `$IpsColetar`/`$Comandos` |
| `README.md` | Short documentation (quickstart) |
| `README-Detailed.md` | This document |

---

## 5. How SSH works (and why this way)

### The problem

Native `ssh.exe` **does not accept a password via stdin/argument** — it reads
the password interactively from the console. That prevents user+password
automation.

### Rejected approaches

| Approach | Reason for rejection |
|---|---|
| Posh-SSH (PowerShell module) | Requires `Install-Module` — installing is forbidden |
| SSH.NET / Renci.SshNet.dll | Third-party DLL — Defender/EDR risk |
| plink.exe (PuTTY) | Third-party binary — same issue |
| sshpass | Does not exist natively on Windows |
| SSH key | User only has user/password; cannot install a key on the switches (read-only) |

### Adopted solution: SSH_ASKPASS + compiled helper

OpenSSH supports the `SSH_ASKPASS` mechanism: when a password is needed,
`ssh.exe` **runs a helper program** that prints the password.

1. `AskPass.cs` — a 18-line C# program whose only function is to print the
   contents of the `SN_SSH_PASS` environment variable.
2. On first run, `csc.exe` (the .NET Framework compiler, a **Microsoft binary
   already present on Windows**) compiles `AskPass.cs` → `AskPass.exe`.
3. For each call, `Invoke-SshCommand` creates an `ssh.exe` process with
   environment variables set **only on that process**:
   - `SSH_ASKPASS` = path to AskPass.exe
   - `SSH_ASKPASS_REQUIRE` = `force` (forces askpass even with a TTY)
   - `DISPLAY` = `localhost:0` (dummy, required by OpenSSH)
   - `SN_SSH_PASS` = the password
4. Flags used: `-T`, `StrictHostKeyChecking=accept-new`, `UserKnownHostsFile=<site_folder>\known_hosts`, `GlobalKnownHostsFile=NUL`, `PubkeyAuthentication=no`, `NumberOfPasswordPrompts=1`, `ConnectTimeout=10`, `ServerAliveInterval=15`, `ServerAliveCountMax=2`, `LogLevel=ERROR`, and `--` before `user@ip`.
5. **Validations before executing:** `Test-MicrosoftSigned` on `ssh.exe` and `csc.exe`; `Test-ValidIpv4` on the IP; `Test-ValidSshUser` on the user (blocks flag injection); port in `1..65535`; `Test-ReadOnlyCommand` on the command (only `exit` or `show ...` without metacharacters).
6. **Confirmation before compiling:** if `AskPass.exe` does not exist, the script asks for explicit confirmation (`Y/N`) before running `csc.exe` and shows the SHA-256 after compilation (or when reusing an existing `AskPass.exe`).

**Result:** 100% automated user/password authentication, no typing, nothing
installed, no third-party DLLs. `AskPass.exe` is auditable — its source code
is in the repository.

### Known limitation

Each `show` command opens a **new SSH session** (~45 connections per switch).
Reasons: simplicity and robustness (no persistent session to leak or hang).
Drawbacks: slower and generates more login records on the switches
(`show ip ssh`, AAA logs). If AAA rate-limits logins or collection feels
slow, options are:

- Reduce the `$Comandos` list
- Increase `$Paralelismo` (up to the AAA session limit)
- Implement multiplexing (`ControlMaster`/`ControlPath` — OpenSSH 10.x on
  Windows supports it, but it was not implemented due to complexity)

---

## 6. Parallelism

`Invoke-EmParalelo` uses the PowerShell **runspace pool**:

- `$Paralelismo = 4` at the top of `Collect-Network.ps1` → 4 simultaneous
  switches (both in scan and collection)
- Each runspace is a lightweight PowerShell process inside the same process —
  not `Start-Job` (which would be heavier)
- Results come back **in submission order** (traceable by IP)
- **Per-item timeout**: `$MaxSegundosPorItem` — if a switch hangs,
  `$pipe.Stop()` interrupts it and collection continues
- Inside each runspace, the scriptblock runs `. SshHelper.ps1` to access the
  functions (runspaces do not inherit functions from the parent script)

---

## 7. Collected commands (read-only)

47 `show` commands per switch, grouped:

- **Version/identity:** `show version`, `show inventory`, `show boot`,
  `show license all`, `show redundancy`
- **VLANs/IPs:** `show vlan brief`, `show vlan`, `show interfaces status`,
  `show ip interface brief`, `show ip route`, `show ip arp`,
  `show spanning-tree root`
- **Ports/trunks/EtherChannel:** `show interfaces description`,
  `show interfaces trunk`, `show interfaces switchport`,
  `show etherchannel summary`, `show lacp neighbor`,
  `show port-channel summary`
- **Spanning Tree:** `show spanning-tree summary`, `show spanning-tree detail`,
  `show spanning-tree inconsistentports`, `show spanning-tree mst configuration`
- **Topology:** `show cdp neighbors detail`, `show cdp traffic`,
  `show lldp neighbors detail`, `show lldp traffic`
- **Health/alarms:** `show logging`, `show logging last 200`, `show environment`,
  `show environment temperature`, `show memory statistics`,
  `show processes cpu sorted`, `show processes memory sorted`,
  `show interfaces counters errors`, `show interfaces counters protocol`,
  `show platform`, `show diagnostic result`
- **Security:** `show ip access-lists`, `show port-security`,
  `show dot1x summary`, `show aaa sessions`, `show ip ssh`,
  `show crypto pki certificates`
- **QoS:** `show mls qos interface`, `show policy-map interface`,
  `show class-map`, `show policy-map`

Commands invalid for a specific IOS produce `[ERRO ao executar: ...]` in the
TXT **without interrupting** the collection.

---

## 8. FortiGate (manual collection)

No automation — the user runs `FortiGate-CLI-Commands.txt` in the FortiGate
CLI (SSH or console) and exports the outputs manually. The file covers:

- Identity/status, HA, hardware
- Interfaces, IPs, VLANs, ARP
- Routes, BGP, OSPF
- DHCP, DNS, NTP
- Policy objects (addresses, services, groups, VIPs)
- Firewall policies and NAT
- IPsec/SSL VPN
- Users/admins, authentication
- Logs, alarms, SNMP
- Read-only `diagnose` (no `diagnose debug` or `diagnose test`)
- Wireless, DNS/web filter, AV, SSL inspection (if licensed)
- Optional backup section (not basic read-only): recommends the GUI instead
  of a CLI password

---

## 9. Security and visibility — honest statement

**What this project does NOT do:**

- Does not install anything on Windows or on the switches
- Does not use third-party DLL/exe (only signature-validated Microsoft
  binaries + open `AskPass.cs`)
- Does not run any configuration command — the strict allowlist blocks
  anything that is not `exit` or `show ...` without metacharacters
- Does not touch `%USERPROFILE%\.ssh\known_hosts` (uses a local `known_hosts`
  inside the site folder) and does not read private keys
  (`PubkeyAuthentication=no`)
- Does not change global/user/machine environment variables on Windows
- Does not save the password to disk or logs; wipes it from memory in a
  `finally` block
- The generated HTML is 100% offline, includes a Content-Security-Policy
  with no network (`default-src 'none'; style-src 'unsafe-inline';
  script-src 'unsafe-inline';`), `HtmlEncode` on every field and local JS
  with no `innerHTML` (only tab switching and filters)
- Does not hide: no obfuscation, packing or evasion techniques

**What this project DOES (and is visible):**

- Opens SSH sessions on the switches — visible in `show ip ssh`,
  `show logging`, and in the environment's AAA/RADIUS systems
- Pings IP ranges (default cap of 1024 IPs) — visible in NetFlow/IDS if present
- Writes `.txt`/`.csv`/`.html`/`known_hosts` files inside the site folders
- If `AskPass.exe` does not exist yet (and you confirm `Y`), it calls
  `csc.exe` to compile a local **unsigned** executable (`AskPass.exe`) inside
  the project folder
- `Run-Collection.bat` uses `powershell -ExecutionPolicy Bypass` only for the
  current process

**Practical implication:** if there is monitoring (SIEM, EDR, NetFlow), the
activity **will be logged**. For authorized work, the correct approach is to
align with the security team/SOC — invisibility is neither possible nor
desirable.

**About antivirus/EDR (Windows Defender and corporate ones):** **no script
can guarantee zero alerts** in every EDR environment. In particular, calling
`csc.exe` via PowerShell to generate an unsigned `.exe` (even from 18
auditable lines) is a classic EDR heuristic (MITRE T1027.004), just like IP
scanning followed by SSH authentication. That is why the project requires
confirmation before compiling, shows the `AskPass.exe` SHA-256 (for
audit/allowlisting with the SOC) and recommends testing on a small range
first.

---

## 10. Step-by-step usage

### One-time setup (on the VM/jump host)

```powershell
# 1. Copy the scan-it-ot-network\ folder to the machine (once)
# 2. Create one folder per site inside .\sites\
#    E.g.: sites\SITE_SP\config.ps1  (copy from sites\EXAMPLE_A\)
# 3. Edit each config.ps1:
#      $Planta    = "SITE_SP"
#      $IpInicio  = "192.168.10.1"
#      $IpFim     = "192.168.10.50"
#      $SshPort   = 22
#      (optional) $IpsColetar = @("192.168.10.2","192.168.10.5")
#      (optional) $Comandos   = @("show version", ...)
```

### Execution

```
Double-click Run-Collection.bat
  -> asks for SSH User
  -> asks for SSH Password (once, valid for all sites)
  -> processes each site: scan -> collection (4 parallel) -> txt + html
```

### Outputs per site (inside `sites\<NAME>\`)

- `Switches_Alive_<SITE>.csv`
- `Inventory_<SITE>.txt`
- `NetworkMap_<SITE>.html`

### Optional CVE report

Run `Update-CveDatabase.ps1` once, or periodically, to download NVD keyword-search results, CISA KEV and FIRST EPSS data into the local, gitignored `cve-db\` directory. The generated HTML then adds a `Known Vulnerabilities (CVEs)` tab with firmware/CPE matches, CVSS, known-exploitation status and EPSS scores. Report generation uses this local data and does not query devices.

These are potential matches, not confirmation that an exact hardware model, enabled feature or configuration is affected. NVD keyword searches are not guaranteed exhaustive, and Cisco PSIRT/FortiGuard advisories are not queried directly. Review vendor advisories before remediation.

### Next step (outside the script)

Send to Copilot: `Inventory_<SITE>.txt` + `NetworkMap_<SITE>.html` +
FortiGate outputs → ask for a refined 3D diagram with IPs/VLANs/topology.

---

## 11. Troubleshooting

| Symptom | Likely cause / action |
|---|---|
| `SshOk = False` on all | Invalid user/password; `ip ssh` disabled; ACL/firewall on port 22; check `show ip ssh` on the switch |
| Ping OK but SSH fails | AAA/RADIUS denying auth; user without read privilege |
| `AskPass.exe does not compile` | `csc.exe` missing — unlikely on Server 2025; check `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` |
| `ssh.exe not found` | OpenSSH Client missing — built into Server 2025; check `C:\Windows\System32\OpenSSH\ssh.exe` |
| Switch partially collected | Commands invalid on that IOS — adjust `$Comandos` in `config.ps1` |
| Switch "hangs" | Automatic timeout (`$MaxMinPorSwitch`, default 20 min) interrupts and continues |
| Slow collection | ~45 SSH sessions per switch; reduce `$Comandos` or increase `$Paralelismo` (up to AAA limit) |
| `Runspace failed for 'x.x.x.x'` | Internal worker failure — see the message; usually the SSH session dropped |
| Password asked twice (individual flow) | Normal: once in Step 1, once in Step 2 |
| In the collector, password asked once | Correct — valid for all sites |

---

## 12. Customization

- **New site:** copy `sites\EXAMPLE_A\` → rename → edit `config.ps1`
- **New range:** `$IpInicio`/`$IpFim` in `config.ps1`
- **Subset:** `$IpsColetar = @("ip1","ip2")` in `config.ps1`
- **Custom commands:** `$Comandos = @(...)` in `config.ps1` (overrides the default)
- **Parallelism:** `$Paralelismo = 4` at the top of `Collect-Network.ps1`
- **Timeouts:** `$TimeoutCmd` (30s/command), `$TimeoutConexao` (10s),
  `$MaxMinPorSwitch` (20 min/device)
- **CIDR range** (`10.0.0.0/24`): not natively supported — expand beforehand
  or adapt `ConvertFrom-IpRange`

---

## 13. Known limitations

1. **No real Cisco testing yet** — the logic was validated (parsing,
   runspaces, askpass, HTML generation), but first contact with a real
   switch may require adjustments (e.g., very old IOS with legacy SSH
   algorithms, large banners/MOTD, AAA with login rate-limiting).
2. **One SSH session per command** — ~45 logins per switch; can be slow on
   switches with strict AAA.
3. **No connection multiplexing** — `ControlMaster` exists in OpenSSH but
   was not implemented (complexity vs. benefit).
4. **Range only start-IP/end-IP** — no CIDR notation.
5. **Manual FortiGate** — no automation (user decision).
6. **2D HTML is semi-finished** — refinement to 3D is done in Copilot.
7. **`AskPass.exe` is not digitally signed** — depends on the .NET Framework
   `csc.exe` for first compilation (after user confirmation). Being an
   unsigned `.exe`, it may require an exception/approval from the security
   team in environments with AppLocker, WDAC or restrictive EDR.

---

## 14. Roadmap / future ideas

- CIDR range support (`10.0.0.0/24`)
- SSH multiplexing (`ControlMaster`/`ControlPath`) for 1 login per switch
- Export data to structured JSON/YAML
- Automatic 3D diagram generation (Three.js/mermaid)
- NX-OS / IOS-XR support (`show interface status`, `show vlan brief`, etc.)
- SSH connectivity test before full collection (dry-run)
- Diff report between collections (what changed since last time)
