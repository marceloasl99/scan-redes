<#
================================================================================
 GERADOR DE MAPA HTML 2D INTERATIVO (PT-BR / EN) - PRONTO PARA O COPILOT
================================================================================
 Le o Inventario_<PLANTA>.txt gerado pela Etapa 2 e gera MapaRede_<PLANTA>.html
 na mesma pasta do .txt (ou em -OutputDir), 100% offline, bilingue (PT-BR / EN)
 e seguro, com 10 abas interativas:

   1. Visao Geral / Overview (KPIs, topologia SVG CDP/LLDP, cards)
   2. Topologia & Caminhos / Topology & Paths (CDP/LLDP, rotas L3, STP root)
   3. VLANs (consolidado na planta + detalhado por switch)
   4. Trunks & EtherChannel (trunks, native VLAN, VLANs permitidas, LACP/PAgP)
   5. Portas / Ports (status, descricao, velocidade, duplex, err-disabled)
   6. Erros & Alertas / Errors & Alerts (contadores > 0, err-disabled, STP, HW, SSH)
   7. Logs (severidade Cisco 0-7, facility, busca em tempo real)
   8. IPs, ARP & Seguranca / IPs, ARP & Security (SVIs, ARP, SSH/port-sec/802.1X/ACL)
   9. Inventario & HW / Inventory & HW (chassi, modulos, SFPs, PID/SN)
  10. Dados Brutos (show) / Raw Output (show)

 Seguranca do HTML:
   * 100% offline (zero CDN/recursos externos)
   * Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'
   * Todos os valores escapados com HtmlEncode (protecao contra XSS)
   * JS inline usa apenas classList/hidden/dataset/textContent/placeholder (zero innerHTML)

 Uso:
  powershell -File .\Gerar-MapaHtml.ps1 -Planta "MATRIZ" -TxtPath ".\filiais\MATRIZ\Inventario_MATRIZ.txt"
  powershell -File .\Gerar-MapaHtml.ps1 -Planta "MATRIZ" -TxtPath ".\filiais\MATRIZ\Inventario_MATRIZ.txt" -Lang en
================================================================================
#>
param(
    [string]$Planta = "MATRIZ",
    [string]$TxtPath = "",
    [string]$OutputDir = "",
    [ValidateSet("pt", "en")]
    [string]$Lang = "pt"
)

$ErrorActionPreference = "Stop"

# ------------------------- Funcoes auxiliares ---------------------------------
function ConvertTo-SafeFileNameLocal([string]$Name) {
    $clean = ($Name.Trim() -replace '[^A-Za-z0-9._\-]', '_') -replace '\.{2,}', '_'
    if ([string]::IsNullOrWhiteSpace($clean)) { return 'PLANTA' }
    return $clean
}

function Html-Encode([string]$s) {
    if ($null -eq $s -or $s.Length -eq 0) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($s)
}

function Get-SecaoTexto([hashtable]$SecoesMap, [string[]]$Nomes) {
    foreach ($n in $Nomes) {
        if ($SecoesMap.ContainsKey($n) -and -not [string]::IsNullOrWhiteSpace($SecoesMap[$n])) {
            return $SecoesMap[$n]
        }
    }
    return ""
}

function Get-SeverityInfo([int]$Sev) {
    switch ($Sev) {
        0 { return @{ Label = "0-EMERG";  Group = "crit"; Css = "sev-crit" } }
        1 { return @{ Label = "1-ALERT";  Group = "crit"; Css = "sev-crit" } }
        2 { return @{ Label = "2-CRIT";   Group = "crit"; Css = "sev-crit" } }
        3 { return @{ Label = "3-ERR";    Group = "err";  Css = "sev-err"  } }
        4 { return @{ Label = "4-WARN";   Group = "warn"; Css = "sev-warn" } }
        5 { return @{ Label = "5-NOTICE"; Group = "info"; Css = "sev-info" } }
        6 { return @{ Label = "6-INFO";   Group = "info"; Css = "sev-info" } }
        default { return @{ Label = "7-DEBUG"; Group = "debug"; Css = "sev-debug" } }
    }
}

$PlantaFile = ConvertTo-SafeFileNameLocal $Planta
if (-not $TxtPath) {
    $TxtPath = Join-Path $PSScriptRoot "Inventario_$PlantaFile.txt"
}
if (-not (Test-Path -LiteralPath $TxtPath)) {
    Write-Host "ERRO: '$TxtPath' nao encontrado. Rode a Etapa 2 primeiro." -ForegroundColor Red
    exit 1
}

if (-not $OutputDir) {
    $OutputDir = Split-Path -Parent (Resolve-Path -LiteralPath $TxtPath).Path
}
if (-not (Test-Path -LiteralPath $OutputDir)) {
    throw "Diretorio de saida nao existe: '$OutputDir'"
}

$ArquivoHtml = Join-Path $OutputDir "MapaRede_$PlantaFile.html"
$txt = Get-Content -LiteralPath $TxtPath -Raw -Encoding UTF8

# ------------------------- Colecoes globais -----------------------------------
$dispositivos  = New-Object System.Collections.Generic.List[object]
$allNeighbors  = New-Object System.Collections.Generic.List[object]
$allRoutes     = New-Object System.Collections.Generic.List[object]
$allStpRoots   = New-Object System.Collections.Generic.List[object]
$allStpIncons  = New-Object System.Collections.Generic.List[object]
$allVlans      = New-Object System.Collections.Generic.List[object]
$allTrunks     = New-Object System.Collections.Generic.List[object]
$allChannels   = New-Object System.Collections.Generic.List[object]
$allPorts      = New-Object System.Collections.Generic.List[object]
$allL3Intf     = New-Object System.Collections.Generic.List[object]
$allArp        = New-Object System.Collections.Generic.List[object]
$allErrors     = New-Object System.Collections.Generic.List[object]
$allPortErrs   = New-Object System.Collections.Generic.List[object]
$allLogs       = New-Object System.Collections.Generic.List[object]
$allInventory  = New-Object System.Collections.Generic.List[object]
$allSecurity   = New-Object System.Collections.Generic.List[object]
$allRawBlocks  = New-Object System.Collections.Generic.List[object]

# ------------------------- Extracao por dispositivo ---------------------------
$blocos = [regex]::Matches($txt, "(?ms)^ DISPOSITIVO\s+\d+\s+DE\s+\d+.*?(?=^ DISPOSITIVO\s+\d+\s+DE\s+\d+|\z)")

$devIndex = 0
foreach ($b in $blocos) {
    $devIndex++
    $bloco = $b.Value
    $ip    = if ($bloco -match "IP\s*:\s*([\d\.]+)") { $Matches[1] } else { "?" }
    $sshOk = if ($bloco -match "SshOk\s+:\s+(\w+)") { $Matches[1] } else { "True" }

    # Mapa de secoes '### show ...'
    $secoesMap   = @{}
    $secoesOrdem = New-Object System.Collections.Generic.List[string]
    $secMatches  = [regex]::Matches($bloco, "(?ms)^###\s+([^\r\n]+)\r?\n(.*?)(?=^###\s+|^={10,}|\z)")
    foreach ($sm in $secMatches) {
        $cmdName = $sm.Groups[1].Value.Trim()
        $cmdBody = $sm.Groups[2].Value.TrimEnd()
        $secoesMap[$cmdName] = $cmdBody
        $secoesOrdem.Add($cmdName)
    }

    # --- Identidade (show version) ---
    $verTxt = Get-SecaoTexto $secoesMap @("show version")
    if (-not $verTxt) { $verTxt = $bloco }

    $hostname = ""
    if ($bloco -match "(?im)^hostname\s+([A-Za-z0-9._\-]+)") { $hostname = $Matches[1] }
    if (-not $hostname -and $verTxt -match "(?m)^([A-Za-z0-9._\-]+)\s+uptime is\b") { $hostname = $Matches[1] }
    if (-not $hostname -and $bloco -match "(?m)^([A-Za-z0-9._\-]+)\s*#") { $hostname = $Matches[1] }
    $swLabel = if ($hostname) { $hostname } else { $ip }

    $versao = ""
    if ($verTxt -match "(?i)(Cisco IOS[^\r\n]*)") { $versao = $Matches[1].Trim() }
    elseif ($verTxt -match "(?i)(Cisco Nexus[^\r\n]*)") { $versao = $Matches[1].Trim() }
    elseif ($verTxt -match '(?i)System image file is "([^"]+)"') { $versao = $Matches[1].Trim() }

    $modelo = ""
    if ($verTxt -match "(?im)^Model [Nn]umber\s*:\s*([^\r\n]+)") { $modelo = $Matches[1].Trim() }
    elseif ($verTxt -match "(?im)^cisco\s+([A-Za-z0-9\-/]+)\s+\(") { $modelo = $Matches[1].Trim() }

    $serial = ""
    if ($verTxt -match "(?im)^System serial number\s*:\s*([^\r\n]+)") { $serial = $Matches[1].Trim() }
    elseif ($verTxt -match "(?im)^Processor board ID\s+([^\r\n]+)") { $serial = $Matches[1].Trim() }

    $uptime = ""
    if ($verTxt -match "(?i)uptime is ([^\r\n]+)") { $uptime = $Matches[1].Trim() }

    # CPU & Memoria (formato neutro para PT-BR e EN)
    $cpuTxt = Get-SecaoTexto $secoesMap @("show processes cpu sorted")
    $cpuResumo = ""
    if ($cpuTxt -match "(?i)CPU utilization for five seconds:\s*([^\r\n]+)") { $cpuResumo = $Matches[1].Trim() }

    $memTxt = Get-SecaoTexto $secoesMap @("show memory statistics")
    $memResumo = ""
    if ($memTxt -match "(?im)^Processor\s+\S+\s+(\d+)\s+(\d+)\s+(\d+)") {
        $tot = [double]$Matches[1]; $used = [double]$Matches[2]
        if ($tot -gt 0) {
            $pct = [math]::Round(($used / $tot) * 100, 1)
            $memResumo = "$pct% ($([math]::Round($used/1MB,1))/$([math]::Round($tot/1MB,1)) MB)"
        }
    }

    # --- Falhas de coleta SSH ---
    if ($bloco -match "(?m)^\[ERRO\]\s*(.+)$") {
        $allErrors.Add([pscustomobject]@{
            Switch = $swLabel; Ip = $ip; CatKey = "cat_ssh"; CategoriaPt = "Coleta SSH"; CategoriaEn = "SSH Collection"
            Severidade = "CRIT"; Alvo = "SSH"; Detalhe = $Matches[1].Trim()
        })
    }
    foreach ($cmdName in $secoesOrdem) {
        $body = $secoesMap[$cmdName]
        $allRawBlocks.Add([pscustomobject]@{
            Switch = $swLabel; Ip = $ip; Comando = $cmdName; Saida = $body
            TemErro = ($body -match '\[(ERRO|BLOQUEADO)')
        })
        if ($body -match "(?m)^\[(ERRO[^\]]*|BLOQUEADO[^\]]*)\]") {
            $allErrors.Add([pscustomobject]@{
                Switch = $swLabel; Ip = $ip; CatKey = "cat_ssh"; CategoriaPt = "Coleta SSH"; CategoriaEn = "SSH Collection"
                Severidade = "WARN"; Alvo = $cmdName; Detalhe = $Matches[0]
            })
        }
    }

    # --- Descricoes de interface ---
    $descMap = @{}
    $descTxt = Get-SecaoTexto $secoesMap @("show interfaces description")
    if ($descTxt) {
        foreach ($ln in ($descTxt -split "\r?\n")) {
            if ($ln -match "^\s*([A-Za-z][A-Za-z0-9/\.\-:]+)\s+(?:up|down|admin down)\s+(?:up|down)\s*(.*)$") {
                $dVal = $Matches[2].Trim()
                if ($dVal) { $descMap[$Matches[1]] = $dVal }
            }
        }
    }

    # --- Portas (show interfaces status) ---
    $swPortsTotal = 0; $swPortsUp = 0; $swPortsErrDis = 0
    $portStatusTxt = Get-SecaoTexto $secoesMap @("show interfaces status")
    if ($portStatusTxt) {
        foreach ($ln in ($portStatusTxt -split "\r?\n")) {
            if ($ln -match "^\s*Port\s+Name\s+Status" -or $ln -match "^\s*-+") { continue }
            if ($ln -match "^\s*(\S+)\s+(.*?)\s+(connected|notconnect|disabled|err-disabled|sfpAbsent|inactive|monitoring|xcvrAbsen\S*|faulty|suspended)\s+(\S+)\s+(\S+)\s+(\S+)(?:\s+(.*))?$") {
                $pName   = $Matches[1].Trim()
                $pDesc   = $Matches[2].Trim()
                $pStat   = $Matches[3].Trim()
                $pVlan   = $Matches[4].Trim()
                $pDuplex = $Matches[5].Trim()
                $pSpeed  = $Matches[6].Trim()
                $pType   = if ($Matches[7]) { $Matches[7].Trim() } else { "" }
                if ($descMap.ContainsKey($pName) -and $descMap[$pName].Length -gt $pDesc.Length) {
                    $pDesc = $descMap[$pName]
                }
                $swPortsTotal++
                if ($pStat -eq "connected") { $swPortsUp++ }
                if ($pStat -eq "err-disabled" -or $pStat -eq "faulty") {
                    $swPortsErrDis++
                    $allErrors.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; CatKey = "cat_port_$pStat"
                        CategoriaPt = "Porta $pStat"; CategoriaEn = "Port $pStat"
                        Severidade = "CRIT"; Alvo = $pName; Detalhe = "VLAN: $pVlan | Desc: $pDesc"
                    })
                }
                $allPorts.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Porta = $pName; Descricao = $pDesc
                    Status = $pStat; Vlan = $pVlan; Duplex = $pDuplex; Speed = $pSpeed; Tipo = $pType
                })
            }
        }
    }

    # --- VLANs (show vlan brief) ---
    $swVlanCount = 0
    $vlanTxt = Get-SecaoTexto $secoesMap @("show vlan brief")
    if ($vlanTxt) {
        $curVlan = $null
        foreach ($ln in ($vlanTxt -split "\r?\n")) {
            if ($ln -match "^\s*VLAN\s+Name\s+Status" -or $ln -match "^\s*-+" -or [string]::IsNullOrWhiteSpace($ln)) { continue }
            if ($ln -match "^\s*(\d+)\s+(\S+)\s+(active|act/unsup|suspended|act/lshut)\s*(.*)$") {
                $curVlan = [pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; VlanId = [int]$Matches[1]
                    Nome = $Matches[2].Trim(); Status = $Matches[3].Trim(); Portas = $Matches[4].Trim()
                }
                $allVlans.Add($curVlan)
                $swVlanCount++
            } elseif ($null -ne $curVlan -and $ln -match "^\s{15,}([A-Za-z][A-Za-z0-9/,\.\s\-]+)$") {
                $extra = $Matches[1].Trim()
                if ($curVlan.Portas) { $curVlan.Portas += ", " + $extra } else { $curVlan.Portas = $extra }
            }
        }
    }

    # --- Trunks (show interfaces trunk - 4 subtabelas mescladas por porta) ---
    $swTrunkCount = 0
    $trunkTxt = Get-SecaoTexto $secoesMap @("show interfaces trunk")
    if ($trunkTxt) {
        $trunkMap = [ordered]@{}
        $tMode = 0
        foreach ($ln in ($trunkTxt -split "\r?\n")) {
            if ($ln -match "^\s*Port\s+Mode\s+Encapsulation") { $tMode = 1; continue }
            if ($ln -match "^\s*Port\s+Vlans allowed on trunk") { $tMode = 2; continue }
            if ($ln -match "^\s*Port\s+Vlans allowed and active") { $tMode = 3; continue }
            if ($ln -match "^\s*Port\s+Vlans in spanning tree forwarding") { $tMode = 4; continue }
            if ([string]::IsNullOrWhiteSpace($ln) -or $ln -match "^\s*-+") { continue }

            if ($tMode -eq 1 -and $ln -match "^\s*(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)") {
                $tp = $Matches[1]
                $trunkMap[$tp] = [pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Porta = $tp
                    Modo = $Matches[2]; Encap = $Matches[3]; Status = $Matches[4]; NativeVlan = $Matches[5]
                    VlansPermitidas = ""; VlansAtivas = ""; VlansForwarding = ""
                    Descricao = if ($descMap.ContainsKey($tp)) { $descMap[$tp] } else { "" }
                }
            } elseif ($tMode -ge 2 -and $ln -match "^\s*(\S+)\s+(.+)$") {
                $tp = $Matches[1]; $val = $Matches[2].Trim()
                if (-not $trunkMap.Contains($tp)) {
                    $trunkMap[$tp] = [pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; Porta = $tp
                        Modo = ""; Encap = ""; Status = ""; NativeVlan = ""
                        VlansPermitidas = ""; VlansAtivas = ""; VlansForwarding = ""
                        Descricao = if ($descMap.ContainsKey($tp)) { $descMap[$tp] } else { "" }
                    }
                }
                if ($tMode -eq 2) { $trunkMap[$tp].VlansPermitidas = $val }
                elseif ($tMode -eq 3) { $trunkMap[$tp].VlansAtivas = $val }
                elseif ($tMode -eq 4) { $trunkMap[$tp].VlansForwarding = $val }
            }
        }
        foreach ($tk in $trunkMap.Values) {
            $allTrunks.Add($tk)
            $swTrunkCount++
        }
    }

    # --- EtherChannel / Port-Channel ---
    $ecTxt = Get-SecaoTexto $secoesMap @("show etherchannel summary", "show port-channel summary")
    if ($ecTxt) {
        foreach ($ln in ($ecTxt -split "\r?\n")) {
            if ($ln -match "^\s*(\d+)\s+(Po\d+\([^\)]+\))\s+(\S+)\s*(.*)$") {
                $chGroup = $Matches[1]; $chPo = $Matches[2]; $chProto = $Matches[3]; $chPorts = $Matches[4].Trim()
                $allChannels.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Grupo = $chGroup; PortChannel = $chPo
                    Protocolo = $chProto; Portas = $chPorts
                })
                if ($chPo -match "\((SD|RD|D)\)") {
                    $allErrors.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; CatKey = "cat_ec_down"
                        CategoriaPt = "EtherChannel Down"; CategoriaEn = "EtherChannel Down"
                        Severidade = "WARN"; Alvo = $chPo; Detalhe = "Protocol: $chProto | Ports: $chPorts"
                    })
                }
            }
        }
    }

    # --- CDP Neighbors Detail ---
    $cdpTxt = Get-SecaoTexto $secoesMap @("show cdp neighbors detail")
    if ($cdpTxt) {
        $cdpBlocks = $cdpTxt -split "-{10,}"
        foreach ($cb in $cdpBlocks) {
            if ($cb -notmatch "Device ID:") { continue }
            $nDev   = if ($cb -match "(?i)Device ID:\s*([^\r\n]+)") { ($Matches[1].Trim() -replace '\..*$', '') } else { "?" }
            $nIp    = if ($cb -match "(?i)IP address:\s*(\d+\.\d+\.\d+\.\d+)") { $Matches[1] } else { "" }
            $nPlat  = if ($cb -match "(?i)Platform:\s*([^,\r\n]+)") { $Matches[1].Trim() } else { "" }
            $nLoc   = if ($cb -match "(?i)Interface:\s*([^,\r\n]+)") { $Matches[1].Trim() } else { "" }
            $nRem   = if ($cb -match "(?i)Port ID \(outgoing port\):\s*([^\r\n]+)") { $Matches[1].Trim() } else { "" }
            $nNat   = if ($cb -match "(?i)Native VLAN:\s*(\d+)") { $Matches[1] } else { "" }
            $allNeighbors.Add([pscustomobject]@{
                Switch = $swLabel; Ip = $ip; Protocolo = "CDP"; PortaLocal = $nLoc
                Vizinho = $nDev; VizinhoIp = $nIp; PortaRemota = $nRem; Plataforma = $nPlat; NativeVlan = $nNat
            })
        }
    }

    # --- LLDP Neighbors Detail ---
    $lldpTxt = Get-SecaoTexto $secoesMap @("show lldp neighbors detail")
    if ($lldpTxt) {
        $lldpBlocks = $lldpTxt -split "-{10,}"
        foreach ($lb in $lldpBlocks) {
            if ($lb -notmatch "(?i)Local Intf:|System Name:") { continue }
            $nLoc  = if ($lb -match "(?i)Local Intf:\s*([^\r\n]+)") { $Matches[1].Trim() } else { "" }
            $nRem  = if ($lb -match "(?i)Port id:\s*([^\r\n]+)") { $Matches[1].Trim() } else { "" }
            $nDev  = if ($lb -match "(?i)System Name:\s*([^\r\n]+)") { ($Matches[1].Trim() -replace '\..*$', '') } else { "" }
            if (-not $nDev -and $lb -match "(?i)Chassis id:\s*([^\r\n]+)") { $nDev = $Matches[1].Trim() }
            $nIp   = if ($lb -match "(?i)IP:\s*(\d+\.\d+\.\d+\.\d+)") { $Matches[1] } else { "" }
            $nPlat = if ($lb -match "(?is)System Description:\s*\r?\n\s*([^\r\n]+)") { $Matches[1].Trim() } else { "" }
            if ($nDev -or $nLoc) {
                $allNeighbors.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Protocolo = "LLDP"; PortaLocal = $nLoc
                    Vizinho = $nDev; VizinhoIp = $nIp; PortaRemota = $nRem; Plataforma = $nPlat; NativeVlan = ""
                })
            }
        }
    }

    # --- Rotas (show ip route) ---
    $routeTxt = Get-SecaoTexto $secoesMap @("show ip route")
    if ($routeTxt) {
        foreach ($ln in ($routeTxt -split "\r?\n")) {
            if ($ln -match "^\s*([CLSO\*DBRiaE12\s]{1,6}?)\s+(\d+\.\d+\.\d+\.\d+(?:/\d+)?)\s+(.*)$") {
                $rCode = $Matches[1].Trim(); $rPref = $Matches[2].Trim(); $rRest = $Matches[3].Trim()
                if ($rCode -and $rCode -notmatch "^(Codes|Gateway)") {
                    $allRoutes.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; Codigo = $rCode; Destino = $rPref; ProximoSalto = $rRest
                    })
                }
            }
        }
    }

    # --- Spanning Tree Root & Inconsistent Ports ---
    $stpRootTxt = Get-SecaoTexto $secoesMap @("show spanning-tree root")
    if ($stpRootTxt) {
        foreach ($ln in ($stpRootTxt -split "\r?\n")) {
            if ($ln -match "^\s*(VLAN\d+|MST\d+)\s+(\d+)\s+([0-9a-fA-F\.:\-]+)\s+(\d+)\s+\d+\s+\d+\s+\d+\s*(.*)$") {
                $allStpRoots.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Vlan = $Matches[1]; Prioridade = $Matches[2]
                    RootMac = $Matches[3]; Custo = $Matches[4]; RootPort = $Matches[5].Trim()
                })
            }
        }
    }
    $stpIncTxt = Get-SecaoTexto $secoesMap @("show spanning-tree inconsistentports")
    if ($stpIncTxt) {
        foreach ($ln in ($stpIncTxt -split "\r?\n")) {
            if ($ln -match "^\s*(VLAN\d+|MST\d+)\s+(\S+)\s+(.+)$") {
                $incV = $Matches[1]; $incP = $Matches[2]; $incM = $Matches[3].Trim()
                $allStpIncons.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Vlan = $incV; Porta = $incP; Motivo = $incM
                })
                $allErrors.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; CatKey = "cat_stp_incons"
                    CategoriaPt = "STP Inconsistente"; CategoriaEn = "STP Inconsistent"
                    Severidade = "CRIT"; Alvo = "$incP ($incV)"; Detalhe = $incM
                })
            }
        }
    }

    # --- Contadores de Erro de Interface (suporta subtabelas separadas do IOS) ---
    $errCntTxt = Get-SecaoTexto $secoesMap @("show interfaces counters errors")
    if ($errCntTxt) {
        $portErrMap = [ordered]@{}
        $cols = @()
        foreach ($ln in ($errCntTxt -split "\r?\n")) {
            if ($ln -match "^\s*Port\s+(.+)$") {
                $cols = @("Port") + @($Matches[1].Trim() -split "\s+")
                continue
            }
            if ($cols.Count -gt 1 -and $ln -match "^\s*([A-Za-z][A-Za-z0-9/\.\-:]+)\s+([\d\s]+)$") {
                $ep = $Matches[1]
                $vals = @($Matches[2].Trim() -split "\s+")
                if (-not $portErrMap.Contains($ep)) { $portErrMap[$ep] = [ordered]@{} }
                for ($ci = 1; $ci -lt $cols.Count -and ($ci - 1) -lt $vals.Count; $ci++) {
                    $num = 0L
                    if ([long]::TryParse($vals[$ci - 1], [ref]$num) -and $num -gt 0) {
                        $portErrMap[$ep][$cols[$ci]] = $num
                    }
                }
            }
        }
        foreach ($ep in $portErrMap.Keys) {
            if ($portErrMap[$ep].Count -gt 0) {
                $totalE = 0L
                $detParts = foreach ($k in $portErrMap[$ep].Keys) {
                    $totalE += $portErrMap[$ep][$k]
                    "$k=$($portErrMap[$ep][$k])"
                }
                $detStr = $detParts -join ", "
                $allPortErrs.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Porta = $ep; TotalErros = $totalE; Detalhes = $detStr
                })
                $allErrors.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; CatKey = "cat_intf_err"
                    CategoriaPt = "Erro de Interface"; CategoriaEn = "Interface Error"
                    Severidade = if ($totalE -ge 100) { "CRIT" } else { "WARN" }
                    Alvo = $ep; Detalhe = "Total=$totalE ($detStr)"
                })
            }
        }
    }

    # --- Ambiente / Hardware alertas ---
    $envTxt = (Get-SecaoTexto $secoesMap @("show environment")) + "`n" + (Get-SecaoTexto $secoesMap @("show environment temperature"))
    if (-not [string]::IsNullOrWhiteSpace($envTxt)) {
        foreach ($ln in ($envTxt -split "\r?\n")) {
            if ($ln -match "(?i)\b(FAULT|FAULTY|CRITICAL|FAILED|BAD|OVER\s*TEMP|MAJOR|MINOR|ALARM)\b" -and $ln -notmatch "(?i)not\s+applicable|no\s+fault|0\s+fault") {
                $allErrors.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; CatKey = "cat_hw_env"
                    CategoriaPt = "Hardware/Ambiente"; CategoriaEn = "Hardware/Environment"
                    Severidade = "CRIT"; Alvo = "Sensor/PSU/Fan"; Detalhe = $ln.Trim()
                })
            }
        }
    }

    # --- Interfaces L3 / SVIs (show ip interface brief) ---
    $ipIntTxt = Get-SecaoTexto $secoesMap @("show ip interface brief")
    if ($ipIntTxt) {
        foreach ($ln in ($ipIntTxt -split "\r?\n")) {
            if ($ln -match "^\s*(\S+)\s+(\d+\.\d+\.\d+\.\d+|unassigned)\s+(YES|NO)\s+(\S+)\s+(up|down|administratively down)\s+(up|down)") {
                if ($Matches[2] -ne "unassigned" -or $Matches[1] -match "^(Vlan|Loopback|Port-channel|Management)") {
                    $allL3Intf.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; Interface = $Matches[1]
                        EnderecoIp = $Matches[2]; Status = $Matches[5]; Protocolo = $Matches[6]
                    })
                }
            }
        }
    }

    # --- Tabela ARP (show ip arp) ---
    $arpTxt = Get-SecaoTexto $secoesMap @("show ip arp")
    if ($arpTxt) {
        foreach ($ln in ($arpTxt -split "\r?\n")) {
            if ($ln -match "^\s*Internet\s+(\d+\.\d+\.\d+\.\d+)\s+(\S+)\s+([0-9a-fA-F\.:\-]+|Incomplete)\s+(\S+)\s+(\S+)") {
                $allArp.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; EnderecoIp = $Matches[1]; Age = $Matches[2]
                    Mac = $Matches[3]; Interface = $Matches[5]
                })
            }
        }
    }

    # --- Inventario de Hardware (show inventory) ---
    $invTxt = Get-SecaoTexto $secoesMap @("show inventory")
    if ($invTxt) {
        $invMatches = [regex]::Matches($invTxt, '(?i)NAME:\s*"([^"]+)"\s*,\s*DESCR:\s*"([^"]+)"\s*\r?\n\s*PID:\s*([^,\r\n]*),\s*VID:\s*([^,\r\n]*),\s*SN:\s*([^\r\n]*)')
        foreach ($im in $invMatches) {
            $allInventory.Add([pscustomobject]@{
                Switch = $swLabel; Ip = $ip; Nome = $im.Groups[1].Value.Trim()
                Descricao = $im.Groups[2].Value.Trim(); Pid = $im.Groups[3].Value.Trim()
                Vid = $im.Groups[4].Value.Trim(); Serial = $im.Groups[5].Value.Trim()
            })
        }
    }

    # --- Resumo de Seguranca ---
    $sshVer = ""
    $sshTxt = Get-SecaoTexto $secoesMap @("show ip ssh")
    if ($sshTxt -match "(?i)SSH Enabled\s*-\s*version\s*([^\r\n]+)") { $sshVer = "SSH v" + $Matches[1].Trim() }
    $psSecCount = 0
    $psTxt = Get-SecaoTexto $secoesMap @("show port-security")
    if ($psTxt) { $psSecCount = ([regex]::Matches($psTxt, "(?m)^\s*[A-Za-z]+\d+/\S+\s+\d+")).Count }
    $aclCount = 0
    $aclTxt = Get-SecaoTexto $secoesMap @("show ip access-lists")
    if ($aclTxt) { $aclCount = ([regex]::Matches($aclTxt, "(?im)^(Standard|Extended)\s+IP\s+access\s+list")).Count }
    $dot1xCount = 0
    $dot1xTxt = Get-SecaoTexto $secoesMap @("show dot1x summary")
    if ($dot1xTxt) { $dot1xCount = ([regex]::Matches($dot1xTxt, "(?im)Authorized")).Count }
    $aaaCount = 0
    $aaaTxt = Get-SecaoTexto $secoesMap @("show aaa sessions")
    if ($aaaTxt) { $aaaCount = ([regex]::Matches($aaaTxt, "(?im)Session Id")).Count }
    $allSecurity.Add([pscustomobject]@{
        Switch = $swLabel; Ip = $ip; SshVersao = $sshVer; PortSecurityPortas = $psSecCount
        Acls = $aclCount; Dot1xAuth = $dot1xCount; AaaSessoes = $aaaCount
    })

    # --- Logs (show logging last 200 + show logging, deduplicados) ---
    $logSeen = New-Object 'System.Collections.Generic.HashSet[string]'
    $swAlertCount = 0
    $logSources = @(
        (Get-SecaoTexto $secoesMap @("show logging last 200")),
        (Get-SecaoTexto $secoesMap @("show logging"))
    )
    foreach ($lt in $logSources) {
        if (-not $lt) { continue }
        foreach ($ln in ($lt -split "\r?\n")) {
            $tln = $ln.Trim()
            if ($tln -match "^(.*?)%([A-Za-z0-9_]+)-(\d)-([A-Za-z0-9_]+):\s*(.*)$") {
                $ts   = $Matches[1].Trim().TrimEnd(':')
                $fac  = $Matches[2]
                $sevN = [int]$Matches[3]
                $mnem = $Matches[4]
                $msg  = $Matches[5].Trim()
                $dedupKey = "$ts|$fac|$sevN|$mnem|$msg"
                if ($logSeen.Add($dedupKey)) {
                    $sInfo = Get-SeverityInfo $sevN
                    $allLogs.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; Timestamp = $ts; Facility = $fac
                        SevNum = $sevN; SevLabel = $sInfo.Label; SevGroup = $sInfo.Group; SevCss = $sInfo.Css
                        Mnemonic = $mnem; Mensagem = $msg
                    })
                    if ($sevN -le 3) {
                        $swAlertCount++
                        $allErrors.Add([pscustomobject]@{
                            Switch = $swLabel; Ip = $ip; CatKey = "cat_log_$($sInfo.Label)"
                            CategoriaPt = "Log $($sInfo.Label)"; CategoriaEn = "Log $($sInfo.Label)"
                            Severidade = if ($sevN -le 2) { "CRIT" } else { "ERR" }
                            Alvo = "%$fac-$sevN-$mnem"; Detalhe = if ($ts) { "[$ts] $msg" } else { $msg }
                        })
                    }
                }
            }
        }
    }

    $dispositivos.Add([pscustomobject]@{
        Index        = $devIndex
        Ip           = $ip
        Hostname     = $swLabel
        Modelo       = $modelo
        Serial       = $serial
        Versao       = $versao
        Uptime       = $uptime
        Cpu          = $cpuResumo
        Memoria      = $memResumo
        Vlans        = $swVlanCount
        Trunks       = $swTrunkCount
        PortasTotal  = $swPortsTotal
        PortasUp     = $swPortsUp
        PortasErrDis = $swPortsErrDis
        AlertasCrit  = $swAlertCount
        SshOk        = $sshOk
        SecoesCount  = $secoesOrdem.Count
    })
}

if ($dispositivos.Count -eq 0) {
    Write-Host "AVISO: nenhum bloco 'DISPOSITIVO' encontrado no TXT - gerando HTML basico." -ForegroundColor Yellow
}

# ------------------------- Agregacao de VLANs ---------------------------------
$vlanResumoMap = [ordered]@{}
foreach ($v in ($allVlans | Sort-Object VlanId, Switch)) {
    $vk = [string]$v.VlanId
    if (-not $vlanResumoMap.Contains($vk)) {
        $vlanResumoMap[$vk] = [pscustomobject]@{
            VlanId = $v.VlanId; Nomes = New-Object 'System.Collections.Generic.HashSet[string]'
            Switches = New-Object 'System.Collections.Generic.HashSet[string]'
        }
    }
    [void]$vlanResumoMap[$vk].Nomes.Add($v.Nome)
    [void]$vlanResumoMap[$vk].Switches.Add($v.Switch)
}

# ------------------------- SVG de Topologia 2D --------------------------------
$svgSb = New-Object System.Text.StringBuilder
$nodeCoords = @{}
$extNodes   = [ordered]@{}
$knownNames = @{}
foreach ($d in $dispositivos) {
    $knownNames[$d.Hostname.ToUpperInvariant()] = $d.Hostname
    $knownNames[$d.Ip] = $d.Hostname
}

$uniqueEdges = [ordered]@{}
foreach ($n in $allNeighbors) {
    $src = $n.Switch
    $dstKey = ""
    if ($n.Vizinho -and $knownNames.ContainsKey($n.Vizinho.ToUpperInvariant())) {
        $dstKey = $knownNames[$n.Vizinho.ToUpperInvariant()]
    } elseif ($n.VizinhoIp -and $knownNames.ContainsKey($n.VizinhoIp)) {
        $dstKey = $knownNames[$n.VizinhoIp]
    } elseif ($n.Vizinho) {
        $dstKey = "EXT:" + $n.Vizinho
        if (-not $extNodes.Contains($dstKey)) {
            $extNodes[$dstKey] = [pscustomobject]@{ Label = $n.Vizinho; Ip = $n.VizinhoIp; Plat = $n.Plataforma }
        }
    }
    if ($dstKey -and $dstKey -ne $src) {
        $pair = (@($src, $dstKey) | Sort-Object) -join "<->"
        $edgeLbl = "$($n.PortaLocal) - $($n.PortaRemota)".Trim(" -")
        if (-not $uniqueEdges.Contains($pair)) {
            $uniqueEdges[$pair] = [pscustomobject]@{ A = $src; B = $dstKey; Label = $edgeLbl; Proto = $n.Protocolo }
        }
    }
}

$totalNodes = $dispositivos.Count + $extNodes.Count
$svgW = 900; $svgH = 440; $cx = 450; $cy = 220
if ($totalNodes -gt 0) {
    $raioSw  = if ($extNodes.Count -gt 0) { 125 } else { 155 }
    $raioExt = 185

    for ($i = 0; $i -lt $dispositivos.Count; $i++) {
        $d = $dispositivos[$i]
        if ($dispositivos.Count -eq 1 -and $extNodes.Count -gt 0) {
            $x = $cx; $y = $cy
        } else {
            $ang = 2 * [Math]::PI * $i / [Math]::Max(1, $dispositivos.Count) - [Math]::PI / 2
            $x = $cx + $raioSw * [Math]::Cos($ang)
            $y = $cy + $raioSw * [Math]::Sin($ang)
        }
        $nodeCoords[$d.Hostname] = @{ X = [math]::Round($x,1); Y = [math]::Round($y,1) }
    }

    $ei = 0
    foreach ($ek in $extNodes.Keys) {
        $ang = 2 * [Math]::PI * $ei / [Math]::Max(1, $extNodes.Count) - [Math]::PI / 4
        $x = $cx + ($raioExt * 1.45) * [Math]::Cos($ang)
        $y = $cy + $raioExt * [Math]::Sin($ang)
        $nodeCoords[$ek] = @{ X = [math]::Round($x,1); Y = [math]::Round($y,1) }
        $ei++
    }

    foreach ($e in $uniqueEdges.Values) {
        if ($nodeCoords.ContainsKey($e.A) -and $nodeCoords.ContainsKey($e.B)) {
            $pA = $nodeCoords[$e.A]; $pB = $nodeCoords[$e.B]
            $mx = [math]::Round(($pA.X + $pB.X) / 2, 1)
            $my = [math]::Round(($pA.Y + $pB.Y) / 2, 1)
            $stroke = if ($e.B.StartsWith("EXT:") -or $e.A.StartsWith("EXT:")) { "#e67e22" } else { "#5dade2" }
            [void]$svgSb.Append("<line x1='$($pA.X)' y1='$($pA.Y)' x2='$($pB.X)' y2='$($pB.Y)' stroke='$stroke' stroke-width='2' opacity='0.85'/>")
            if ($e.Label) {
                [void]$svgSb.Append("<text x='$mx' y='$($my - 4)' fill='#d5dbdb' font-size='9' text-anchor='middle'>$(Html-Encode $e.Label)</text>")
            }
        }
    }

    if ($uniqueEdges.Count -eq 0 -and $dispositivos.Count -gt 1) {
        [void]$svgSb.Append("<circle cx='$cx' cy='$cy' r='36' fill='#2c3e50' stroke='#7f8c8d' stroke-dasharray='4'/>")
        [void]$svgSb.Append("<text x='$cx' y='$($cy+4)' fill='#bdc3c7' font-size='10' text-anchor='middle' data-i18n='svg_no_cdp'>Sem CDP/LLDP</text>")
        foreach ($d in $dispositivos) {
            $pt = $nodeCoords[$d.Hostname]
            [void]$svgSb.Append("<line x1='$cx' y1='$cy' x2='$($pt.X)' y2='$($pt.Y)' stroke='#5d6d7e' stroke-dasharray='4'/>")
        }
    }

    foreach ($ek in $extNodes.Keys) {
        $en = $extNodes[$ek]; $pt = $nodeCoords[$ek]
        [void]$svgSb.Append("<rect x='$($pt.X - 52)' y='$($pt.Y - 18)' width='104' height='36' rx='6' fill='#5b2c6f' stroke='#d2b4de'/>")
        [void]$svgSb.Append("<text x='$($pt.X)' y='$($pt.Y - 2)' fill='white' font-size='10' font-weight='bold' text-anchor='middle'>$(Html-Encode $en.Label)</text>")
        if ($en.Ip) {
            [void]$svgSb.Append("<text x='$($pt.X)' y='$($pt.Y + 11)' fill='#e8daef' font-size='8' text-anchor='middle'>$(Html-Encode $en.Ip)</text>")
        } else {
            [void]$svgSb.Append("<text x='$($pt.X)' y='$($pt.Y + 11)' fill='#e8daef' font-size='8' text-anchor='middle' data-i18n='svg_ext_node'>Vizinho externo</text>")
        }
    }

    foreach ($d in $dispositivos) {
        $pt = $nodeCoords[$d.Hostname]
        $fill   = if ($d.PortasErrDis -gt 0 -or $d.AlertasCrit -gt 0) { "#78281f" } else { "#1a5276" }
        $stroke = if ($d.PortasErrDis -gt 0 -or $d.AlertasCrit -gt 0) { "#f1948a" } else { "#85c1e9" }
        [void]$svgSb.Append("<circle cx='$($pt.X)' cy='$($pt.Y)' r='38' fill='$fill' stroke='$stroke' stroke-width='2'/>")
        [void]$svgSb.Append("<text x='$($pt.X)' y='$($pt.Y - 2)' fill='white' font-size='10' font-weight='bold' text-anchor='middle'>$(Html-Encode $d.Hostname)</text>")
        [void]$svgSb.Append("<text x='$($pt.X)' y='$($pt.Y + 11)' fill='#d6eaf8' font-size='9' text-anchor='middle'>$(Html-Encode $d.Ip)</text>")
        [void]$svgSb.Append("<text x='$($pt.X)' y='$($pt.Y + 23)' fill='#aed6f1' font-size='8' text-anchor='middle'>$($d.PortasUp)/$($d.PortasTotal) up</text>")
    }
}

# ------------------------- Opcoes de filtro -----------------------------------
$swOptionsSb = New-Object System.Text.StringBuilder
[void]$swOptionsSb.Append('<option value="" data-i18n="opt_all_sw">Todos os switches</option>')
foreach ($d in $dispositivos) {
    $swEnc = Html-Encode $d.Hostname
    [void]$swOptionsSb.Append("<option value=`"$swEnc`">$swEnc ($(Html-Encode $d.Ip))</option>")
}
$swOptionsHtml = $swOptionsSb.ToString()

$facOptionsSb = New-Object System.Text.StringBuilder
[void]$facOptionsSb.Append('<option value="" data-i18n="opt_all_fac">Todas as facilities</option>')
foreach ($f in ($allLogs | ForEach-Object { $_.Facility } | Sort-Object -Unique)) {
    $fEnc = Html-Encode $f
    [void]$facOptionsSb.Append("<option value=`"$fEnc`">$fEnc</option>")
}
$facOptionsHtml = $facOptionsSb.ToString()

$errCatMap = [ordered]@{}
foreach ($er in $allErrors) {
    if (-not $errCatMap.Contains($er.CatKey)) {
        $errCatMap[$er.CatKey] = @{ Pt = $er.CategoriaPt; En = $er.CategoriaEn }
    }
}
$errCatOptionsSb = New-Object System.Text.StringBuilder
[void]$errCatOptionsSb.Append('<option value="" data-i18n="opt_all_cat">Todas as categorias</option>')
foreach ($ck in ($errCatMap.Keys | Sort-Object)) {
    $ckEnc = Html-Encode $ck
    $ptEnc = Html-Encode $errCatMap[$ck].Pt
    $enEnc = Html-Encode $errCatMap[$ck].En
    [void]$errCatOptionsSb.Append("<option value=`"$ckEnc`" data-pt=`"$ptEnc`" data-en=`"$enEnc`">$ptEnc</option>")
}
$errCatOptionsHtml = $errCatOptionsSb.ToString()

$cmdOptionsSb = New-Object System.Text.StringBuilder
[void]$cmdOptionsSb.Append('<option value="" data-i18n="opt_all_cmd">Todos os comandos</option>')
foreach ($cm in ($allRawBlocks | ForEach-Object { $_.Comando } | Sort-Object -Unique)) {
    $cmEnc = Html-Encode $cm
    [void]$cmdOptionsSb.Append("<option value=`"$cmEnc`">$cmEnc</option>")
}
$cmdOptionsHtml = $cmdOptionsSb.ToString()

# ------------------------- Construcao das secoes HTML -------------------------
# 1. Cards de dispositivos
$cardsSb = New-Object System.Text.StringBuilder
foreach ($d in $dispositivos) {
    $alertTot = $d.AlertasCrit + $d.PortasErrDis
    $alertBadge = if ($alertTot -gt 0) {
        "<span class='badge badge-crit'><span data-i18n='badge_alerts'>Alertas</span>: $alertTot</span>"
    } else {
        "<span class='badge badge-ok' data-i18n='badge_healthy'>Saudavel</span>"
    }
    [void]$cardsSb.Append(@"
    <div class="card" data-switch="$(Html-Encode $d.Hostname)">
      <div class="card-header">
        <div><span class="hostname">$(Html-Encode $d.Hostname)</span> $alertBadge</div>
        <span class="ip">$(Html-Encode $d.Ip)</span>
      </div>
      <div class="card-body">
        <p><strong data-i18n="lbl_model_serial">Modelo / Serial:</strong> $(Html-Encode $(if ($d.Modelo) { $d.Modelo } else { '-' })) / $(Html-Encode $(if ($d.Serial) { $d.Serial } else { '-' }))</p>
        <p><strong data-i18n="lbl_version">Versao:</strong> $(Html-Encode $(if ($d.Versao) { $d.Versao } else { '-' }))</p>
        <p><strong data-i18n="lbl_uptime">Uptime:</strong> $(Html-Encode $(if ($d.Uptime) { $d.Uptime } else { '-' }))</p>
        <p><strong data-i18n="lbl_cpu_mem">CPU / Memoria:</strong> $(Html-Encode $(if ($d.Cpu) { $d.Cpu } else { '-' })) | $(Html-Encode $(if ($d.Memoria) { $d.Memoria } else { '-' }))</p>
        <div class="mini-stats">
          <span><span data-i18n="lbl_ports">Portas</span>: <strong>$($d.PortasUp)/$($d.PortasTotal)</strong> up</span>
          <span>Err-Dis: <strong>$($d.PortasErrDis)</strong></span>
          <span>VLANs: <strong>$($d.Vlans)</strong></span>
          <span>Trunks: <strong>$($d.Trunks)</strong></span>
          <span>Shows: <strong>$($d.SecoesCount)</strong></span>
        </div>
      </div>
    </div>
"@)
}

# 2. Topologia: Vizinhos, Rotas, STP
$neighSb = New-Object System.Text.StringBuilder
foreach ($n in $allNeighbors) {
    [void]$neighSb.Append("<tr data-switch=`"$(Html-Encode $n.Switch)`" data-proto=`"$(Html-Encode $n.Protocolo)`">")
    [void]$neighSb.Append("<td>$(Html-Encode $n.Switch)</td><td><code>$(Html-Encode $n.PortaLocal)</code></td>")
    [void]$neighSb.Append("<td><span class='badge badge-info'>$(Html-Encode $n.Protocolo)</span></td>")
    [void]$neighSb.Append("<td><strong>$(Html-Encode $n.Vizinho)</strong></td><td><code>$(Html-Encode $n.VizinhoIp)</code></td>")
    [void]$neighSb.Append("<td><code>$(Html-Encode $n.PortaRemota)</code></td><td>$(Html-Encode $n.Plataforma)</td><td>$(Html-Encode $n.NativeVlan)</td></tr>`n")
}

$routeSb = New-Object System.Text.StringBuilder
foreach ($r in $allRoutes) {
    [void]$routeSb.Append("<tr data-switch=`"$(Html-Encode $r.Switch)`">")
    [void]$routeSb.Append("<td>$(Html-Encode $r.Switch)</td><td><span class='badge badge-muted'>$(Html-Encode $r.Codigo)</span></td>")
    [void]$routeSb.Append("<td><code>$(Html-Encode $r.Destino)</code></td><td>$(Html-Encode $r.ProximoSalto)</td></tr>`n")
}

$stpSb = New-Object System.Text.StringBuilder
foreach ($s in $allStpRoots) {
    [void]$stpSb.Append("<tr data-switch=`"$(Html-Encode $s.Switch)`">")
    [void]$stpSb.Append("<td>$(Html-Encode $s.Switch)</td><td><code>$(Html-Encode $s.Vlan)</code></td>")
    [void]$stpSb.Append("<td>$(Html-Encode $s.Prioridade)</td><td><code>$(Html-Encode $s.RootMac)</code></td>")
    [void]$stpSb.Append("<td>$(Html-Encode $s.Custo)</td><td><code>$(Html-Encode $(if ($s.RootPort) { $s.RootPort } else { 'ROOT BRIDGE' }))</code></td></tr>`n")
}

# 3. VLANs
$vlanResumoSb = New-Object System.Text.StringBuilder
foreach ($vr in $vlanResumoMap.Values) {
    $nomesStr = ($vr.Nomes | Sort-Object) -join ", "
    $swsStr   = ($vr.Switches | Sort-Object) -join ", "
    [void]$vlanResumoSb.Append("<tr><td><strong>$($vr.VlanId)</strong></td><td>$(Html-Encode $nomesStr)</td><td>$($vr.Switches.Count)</td><td>$(Html-Encode $swsStr)</td></tr>`n")
}
$vlanDetSb = New-Object System.Text.StringBuilder
foreach ($v in ($allVlans | Sort-Object VlanId, Switch)) {
    $vCss = if ($v.Status -eq "active") { "badge-ok" } else { "badge-warn" }
    [void]$vlanDetSb.Append("<tr data-switch=`"$(Html-Encode $v.Switch)`" data-status=`"$(Html-Encode $v.Status)`">")
    [void]$vlanDetSb.Append("<td>$(Html-Encode $v.Switch)</td><td><strong>$($v.VlanId)</strong></td><td>$(Html-Encode $v.Nome)</td>")
    [void]$vlanDetSb.Append("<td><span class='badge $vCss'>$(Html-Encode $v.Status)</span></td><td class='wrap'><code>$(Html-Encode $v.Portas)</code></td></tr>`n")
}

# 4. Trunks & EtherChannel
$trunkSb = New-Object System.Text.StringBuilder
foreach ($t in $allTrunks) {
    [void]$trunkSb.Append("<tr data-switch=`"$(Html-Encode $t.Switch)`">")
    [void]$trunkSb.Append("<td>$(Html-Encode $t.Switch)</td><td><code>$(Html-Encode $t.Porta)</code></td><td>$(Html-Encode $t.Descricao)</td>")
    [void]$trunkSb.Append("<td>$(Html-Encode $t.Modo)</td><td>$(Html-Encode $t.Encap)</td><td><span class='badge badge-info'>$(Html-Encode $t.Status)</span></td>")
    [void]$trunkSb.Append("<td><strong>$(Html-Encode $t.NativeVlan)</strong></td><td class='wrap'><code>$(Html-Encode $t.VlansPermitidas)</code></td>")
    [void]$trunkSb.Append("<td class='wrap'><code>$(Html-Encode $t.VlansAtivas)</code></td><td class='wrap'><code>$(Html-Encode $t.VlansForwarding)</code></td></tr>`n")
}
$ecSb = New-Object System.Text.StringBuilder
foreach ($c in $allChannels) {
    $cCss = if ($c.PortChannel -match "\((SD|RD|D)\)") { "badge-crit" } else { "badge-ok" }
    [void]$ecSb.Append("<tr data-switch=`"$(Html-Encode $c.Switch)`">")
    [void]$ecSb.Append("<td>$(Html-Encode $c.Switch)</td><td>$(Html-Encode $c.Grupo)</td><td><span class='badge $cCss'>$(Html-Encode $c.PortChannel)</span></td>")
    [void]$ecSb.Append("<td>$(Html-Encode $c.Protocolo)</td><td class='wrap'><code>$(Html-Encode $c.Portas)</code></td></tr>`n")
}

# 5. Portas
$portsSb = New-Object System.Text.StringBuilder
foreach ($p in $allPorts) {
    $pCss = switch ($p.Status) {
        "connected"    { "badge-ok" }
        "err-disabled" { "badge-crit" }
        "faulty"       { "badge-crit" }
        "disabled"     { "badge-warn" }
        default        { "badge-muted" }
    }
    [void]$portsSb.Append("<tr data-switch=`"$(Html-Encode $p.Switch)`" data-status=`"$(Html-Encode $p.Status)`" data-vlan=`"$(Html-Encode $p.Vlan)`">")
    [void]$portsSb.Append("<td>$(Html-Encode $p.Switch)</td><td><code>$(Html-Encode $p.Porta)</code></td><td>$(Html-Encode $p.Descricao)</td>")
    [void]$portsSb.Append("<td><span class='badge $pCss'>$(Html-Encode $p.Status)</span></td><td><code>$(Html-Encode $p.Vlan)</code></td>")
    [void]$portsSb.Append("<td>$(Html-Encode $p.Duplex)</td><td>$(Html-Encode $p.Speed)</td><td>$(Html-Encode $p.Tipo)</td></tr>`n")
}

# 6. Erros & Alertas
$errSb = New-Object System.Text.StringBuilder
foreach ($er in $allErrors) {
    $eCss = switch ($er.Severidade) {
        "CRIT" { "badge-crit" }
        "ERR"  { "badge-err" }
        default { "badge-warn" }
    }
    [void]$errSb.Append("<tr data-switch=`"$(Html-Encode $er.Switch)`" data-cat=`"$(Html-Encode $er.CatKey)`" data-sev=`"$(Html-Encode $er.Severidade)`">")
    [void]$errSb.Append("<td><span class='badge $eCss'>$(Html-Encode $er.Severidade)</span></td>")
    [void]$errSb.Append("<td>$(Html-Encode $er.Switch)</td>")
    [void]$errSb.Append("<td data-pt=`"$(Html-Encode $er.CategoriaPt)`" data-en=`"$(Html-Encode $er.CategoriaEn)`">$(Html-Encode $er.CategoriaPt)</td>")
    [void]$errSb.Append("<td><code>$(Html-Encode $er.Alvo)</code></td><td class='wrap'>$(Html-Encode $er.Detalhe)</td></tr>`n")
}

# 7. Logs
$logsSb = New-Object System.Text.StringBuilder
foreach ($lg in $allLogs) {
    [void]$logsSb.Append("<tr data-switch=`"$(Html-Encode $lg.Switch)`" data-sev=`"$(Html-Encode $lg.SevGroup)`" data-fac=`"$(Html-Encode $lg.Facility)`">")
    [void]$logsSb.Append("<td>$(Html-Encode $lg.Switch)</td><td><span class='badge $($lg.SevCss)'>$(Html-Encode $lg.SevLabel)</span></td>")
    [void]$logsSb.Append("<td><code>$(Html-Encode $lg.Timestamp)</code></td><td><code>$(Html-Encode $lg.Facility)</code></td>")
    [void]$logsSb.Append("<td><code>$(Html-Encode $lg.Mnemonic)</code></td><td class='wrap'>$(Html-Encode $lg.Mensagem)</td></tr>`n")
}

# 8. IPs, ARP & Seguranca
$l3Sb = New-Object System.Text.StringBuilder
foreach ($l3 in $allL3Intf) {
    $l3Css = if ($l3.Status -eq "up" -and $l3.Protocolo -eq "up") { "badge-ok" } else { "badge-muted" }
    [void]$l3Sb.Append("<tr data-switch=`"$(Html-Encode $l3.Switch)`">")
    [void]$l3Sb.Append("<td>$(Html-Encode $l3.Switch)</td><td><code>$(Html-Encode $l3.Interface)</code></td>")
    [void]$l3Sb.Append("<td><code>$(Html-Encode $l3.EnderecoIp)</code></td><td><span class='badge $l3Css'>$(Html-Encode $l3.Status)/$(Html-Encode $l3.Protocolo)</span></td></tr>`n")
}
$arpSb = New-Object System.Text.StringBuilder
foreach ($a in $allArp) {
    [void]$arpSb.Append("<tr data-switch=`"$(Html-Encode $a.Switch)`">")
    [void]$arpSb.Append("<td>$(Html-Encode $a.Switch)</td><td><code>$(Html-Encode $a.EnderecoIp)</code></td>")
    [void]$arpSb.Append("<td><code>$(Html-Encode $a.Mac)</code></td><td>$(Html-Encode $a.Age)</td><td><code>$(Html-Encode $a.Interface)</code></td></tr>`n")
}
$secSb = New-Object System.Text.StringBuilder
foreach ($sc in $allSecurity) {
    [void]$secSb.Append("<tr data-switch=`"$(Html-Encode $sc.Switch)`">")
    [void]$secSb.Append("<td>$(Html-Encode $sc.Switch)</td><td><code>$(Html-Encode $sc.Ip)</code></td>")
    [void]$secSb.Append("<td>$(Html-Encode $(if ($sc.SshVersao) { $sc.SshVersao } else { '-' }))</td>")
    [void]$secSb.Append("<td>$($sc.PortSecurityPortas)</td><td>$($sc.Acls)</td><td>$($sc.Dot1xAuth)</td><td>$($sc.AaaSessoes)</td></tr>`n")
}

# 9. Inventario & Hardware
$invSb = New-Object System.Text.StringBuilder
foreach ($iv in $allInventory) {
    [void]$invSb.Append("<tr data-switch=`"$(Html-Encode $iv.Switch)`">")
    [void]$invSb.Append("<td>$(Html-Encode $iv.Switch)</td><td>$(Html-Encode $iv.Nome)</td><td>$(Html-Encode $iv.Descricao)</td>")
    [void]$invSb.Append("<td><code>$(Html-Encode $iv.Pid)</code></td><td>$(Html-Encode $iv.Vid)</td><td><code>$(Html-Encode $iv.Serial)</code></td></tr>`n")
}

# 10. Dados Brutos (show)
$rawSb = New-Object System.Text.StringBuilder
foreach ($rb in $allRawBlocks) {
    $errFlag = if ($rb.TemErro) { "1" } else { "0" }
    $errTag  = if ($rb.TemErro) { "<span class='badge badge-warn' data-i18n='badge_err_to'>erro/timeout</span>" } else { "" }
    [void]$rawSb.Append(@"
<details class="raw-item" data-switch="$(Html-Encode $rb.Switch)" data-cmd="$(Html-Encode $rb.Comando)" data-err="$errFlag">
  <summary><strong>$(Html-Encode $rb.Switch)</strong> &middot; <code>$(Html-Encode $rb.Comando)</code> $errTag</summary>
  <pre>$(Html-Encode $rb.Saida)</pre>
</details>
"@)
}

# ------------------------- KPIs globais ---------------------------------------
$totalPortsUp  = ($dispositivos | Measure-Object -Property PortasUp -Sum).Sum
$totalPortsAll = ($dispositivos | Measure-Object -Property PortasTotal -Sum).Sum
$totalErrDis   = ($dispositivos | Measure-Object -Property PortasErrDis -Sum).Sum
if ($null -eq $totalPortsUp)  { $totalPortsUp = 0 }
if ($null -eq $totalPortsAll) { $totalPortsAll = 0 }
if ($null -eq $totalErrDis)   { $totalErrDis = 0 }

$plantaHtml  = Html-Encode $Planta
$txtNomeHtml = Html-Encode (Split-Path -Leaf $TxtPath)
$genDateIso  = Get-Date -Format "yyyy-MM-dd HH:mm"
$errTabClass = if ($allErrors.Count -gt 0) { "tab-btn tab-alert" } else { "tab-btn" }
$htmlLangAttr = if ($Lang -eq "en") { "en" } else { "pt-BR" }

# ------------------------- Monta documento HTML final -------------------------
$html = @"
<!DOCTYPE html>
<html lang="$htmlLangAttr" data-default-lang="$Lang" data-planta="$plantaHtml">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline';">
<title>Mapa de Rede - $plantaHtml</title>
<style>
  :root {
    --bg: #0d1117; --panel: #161b22; --panel2: #1c2430; --border: #2c3746;
    --text: #e6edf3; --muted: #8b949e; --accent: #58a6ff; --accent2: #1f6feb;
    --ok: #2ea043; --warn: #d29922; --err: #f85149; --crit: #da3633; --info: #388bfd;
  }
  * { box-sizing: border-box; }
  body { font-family: 'Segoe UI', system-ui, Arial, sans-serif; background: var(--bg); color: var(--text); margin: 0; padding: 18px 22px 48px; }
  header { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 12px; border-bottom: 2px solid var(--border); padding-bottom: 10px; margin-bottom: 14px; }
  .head-right { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; }
  h1 { color: #a5d6ff; margin: 0; font-size: 22px; }
  h2 { color: #79c0ff; margin: 20px 0 10px; font-size: 16px; }
  h3 { color: #a5d6ff; margin: 16px 0 8px; font-size: 14px; }
  .meta { color: var(--muted); font-size: 13px; }
  .nota { background: var(--panel2); border-left: 4px solid var(--warn); padding: 10px 14px; margin-bottom: 14px; border-radius: 4px; font-size: 13px; color: #d0d7de; }
  code { background: #0b0f14; padding: 1px 5px; border-radius: 3px; font-family: Consolas, monospace; font-size: 12px; color: #a5d6ff; }

  /* Seletor de idioma PT-BR / EN */
  .lang-switch { display: inline-flex; border: 1px solid var(--border); border-radius: 6px; overflow: hidden; background: var(--panel); }
  .lang-btn { background: transparent; color: var(--muted); border: 0; padding: 5px 10px; font-size: 12px; font-weight: 600; cursor: pointer; }
  .lang-btn:hover { color: var(--text); background: var(--panel2); }
  .lang-btn.active { background: var(--accent2); color: #fff; }

  /* Abas */
  .tabs { display: flex; flex-wrap: wrap; gap: 6px; border-bottom: 1px solid var(--border); padding-bottom: 10px; margin-bottom: 16px; position: sticky; top: 0; background: var(--bg); z-index: 10; padding-top: 6px; }
  .tab-btn { background: var(--panel); color: var(--text); border: 1px solid var(--border); border-radius: 6px; padding: 7px 12px; cursor: pointer; font-size: 13px; display: inline-flex; align-items: center; gap: 6px; transition: background .15s, border-color .15s; }
  .tab-btn:hover { border-color: var(--accent); background: var(--panel2); }
  .tab-btn.active { background: var(--accent2); border-color: var(--accent); color: #fff; font-weight: 600; }
  .tab-btn.tab-alert { border-color: var(--err); }
  .tab-count { background: rgba(255,255,255,0.12); padding: 1px 6px; border-radius: 10px; font-size: 11px; }
  .tab-alert .tab-count { background: var(--crit); color: #fff; }
  .tab-pane { display: none; }
  .tab-pane.active { display: block; }

  /* KPIs */
  .kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 10px; margin-bottom: 16px; }
  .kpi { background: var(--panel); border: 1px solid var(--border); border-radius: 8px; padding: 12px 14px; }
  .kpi-val { font-size: 24px; font-weight: 700; color: #a5d6ff; }
  .kpi-lbl { font-size: 12px; color: var(--muted); margin-top: 2px; }
  .kpi.kpi-err .kpi-val { color: #ff7b72; }

  /* Filtros */
  .filters { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; background: var(--panel); border: 1px solid var(--border); border-radius: 8px; padding: 10px 12px; margin-bottom: 12px; }
  .filters select, .filters input[type="search"] { background: var(--bg); color: var(--text); border: 1px solid var(--border); border-radius: 5px; padding: 6px 9px; font-size: 13px; }
  .filters input[type="search"] { min-width: 220px; flex: 1; }
  .filters button { background: var(--panel2); color: var(--text); border: 1px solid var(--border); border-radius: 5px; padding: 6px 10px; cursor: pointer; font-size: 12px; }
  .filters button:hover { border-color: var(--accent); }
  .filter-info { color: var(--muted); font-size: 12px; margin-left: auto; }

  /* Cards */
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(360px, 1fr)); gap: 12px; margin-top: 12px; }
  .card { background: var(--panel); border: 1px solid var(--border); border-radius: 8px; overflow: hidden; }
  .card-header { background: #1a3a5c; padding: 9px 13px; display: flex; justify-content: space-between; align-items: center; gap: 8px; }
  .hostname { font-weight: 700; font-size: 15px; }
  .ip { font-family: Consolas, monospace; color: #d6eaf8; font-size: 13px; }
  .card-body { padding: 11px 13px; font-size: 13px; }
  .card-body p { margin: 4px 0; }
  .mini-stats { display: flex; flex-wrap: wrap; gap: 10px; margin-top: 8px; padding-top: 8px; border-top: 1px solid var(--border); font-size: 12px; color: var(--muted); }
  .mini-stats strong { color: var(--text); }

  /* Tabelas */
  .tbl-wrap { overflow-x: auto; border: 1px solid var(--border); border-radius: 8px; background: var(--panel); margin-bottom: 16px; }
  table { width: 100%; border-collapse: collapse; font-size: 13px; }
  th { background: var(--panel2); color: #a5d6ff; text-align: left; padding: 8px 10px; border-bottom: 1px solid var(--border); position: sticky; top: 0; white-space: nowrap; }
  td { padding: 7px 10px; border-bottom: 1px solid #21262d; vertical-align: top; }
  tr:hover td { background: rgba(88,166,255,0.06); }
  td.wrap { max-width: 440px; word-break: break-word; }
  .empty { color: var(--muted); font-style: italic; padding: 14px; text-align: center; }

  /* Badges */
  .badge { display: inline-block; padding: 2px 7px; border-radius: 10px; font-size: 11px; font-weight: 600; white-space: nowrap; }
  .badge-ok { background: rgba(46,160,67,0.2); color: #56d364; border: 1px solid rgba(46,160,67,0.45); }
  .badge-warn, .sev-warn { background: rgba(210,153,34,0.2); color: #e3b341; border: 1px solid rgba(210,153,34,0.45); }
  .badge-err, .sev-err { background: rgba(248,81,73,0.2); color: #ff7b72; border: 1px solid rgba(248,81,73,0.45); }
  .badge-crit, .sev-crit { background: rgba(218,54,51,0.3); color: #ffa198; border: 1px solid rgba(248,81,73,0.7); }
  .badge-info, .sev-info { background: rgba(56,139,253,0.2); color: #79c0ff; border: 1px solid rgba(56,139,253,0.45); }
  .badge-muted, .sev-debug { background: rgba(139,148,158,0.18); color: #b1bac4; border: 1px solid rgba(139,148,158,0.35); }

  /* SVG */
  .svg-box { background: var(--panel); border: 1px solid var(--border); border-radius: 8px; padding: 10px; overflow-x: auto; }
  svg.topologia { width: 100%; max-width: 900px; height: auto; display: block; margin: 0 auto; }
  .legend { display: flex; flex-wrap: wrap; gap: 14px; font-size: 12px; color: var(--muted); justify-content: center; margin-top: 6px; }
  .dot { display: inline-block; width: 10px; height: 10px; border-radius: 50%; margin-right: 5px; vertical-align: middle; }

  /* Raw blocks */
  details.raw-item { background: var(--panel); border: 1px solid var(--border); border-radius: 6px; margin-bottom: 8px; }
  details.raw-item summary { padding: 8px 12px; cursor: pointer; font-size: 13px; }
  details.raw-item pre { margin: 0; padding: 10px 12px; border-top: 1px solid var(--border); background: #0b0f14; overflow-x: auto; font-family: Consolas, monospace; font-size: 12px; line-height: 1.4; color: #c9d1d9; white-space: pre-wrap; }
  [hidden] { display: none !important; }
</style>
</head>
<body>

<header>
  <h1><span data-i18n="title_prefix">Mapa de Rede</span> &mdash; $plantaHtml</h1>
  <div class="head-right">
    <div class="meta">
      <span data-i18n="meta_generated">Gerado em</span> $genDateIso &middot;
      <span data-i18n="meta_source">Fonte</span>: <code>$txtNomeHtml</code> &middot; 100% offline
    </div>
    <div class="lang-switch" role="group" aria-label="Language">
      <button type="button" class="lang-btn active" data-set-lang="pt">PT-BR</button>
      <button type="button" class="lang-btn" data-set-lang="en">EN</button>
    </div>
  </div>
</header>

<div class="nota">
  <strong data-i18n="note_title">Para o Copilot:</strong>
  <span data-i18n="note_p1">envie este HTML +</span> <code>$txtNomeHtml</code>
  <span data-i18n="note_p2">+ saidas do FortiGate para refinar o diagrama 3D completo (topologia IT/OT, VLANs, trunks, rotas e dependencias).</span>
</div>

<nav class="tabs" role="tablist">
  <button class="tab-btn active" data-tab="tab-overview"><span data-i18n="tab_overview">Visao Geral</span> <span class="tab-count">$($dispositivos.Count)</span></button>
  <button class="tab-btn" data-tab="tab-topo"><span data-i18n="tab_topo">Topologia &amp; Caminhos</span> <span class="tab-count">$($allNeighbors.Count + $allRoutes.Count)</span></button>
  <button class="tab-btn" data-tab="tab-vlans"><span data-i18n="tab_vlans">VLANs</span> <span class="tab-count">$($vlanResumoMap.Count)</span></button>
  <button class="tab-btn" data-tab="tab-trunks"><span data-i18n="tab_trunks">Trunks &amp; EtherChannel</span> <span class="tab-count">$($allTrunks.Count + $allChannels.Count)</span></button>
  <button class="tab-btn" data-tab="tab-ports"><span data-i18n="tab_ports">Portas</span> <span class="tab-count">$($allPorts.Count)</span></button>
  <button class="$errTabClass" data-tab="tab-errors"><span data-i18n="tab_errors">Erros &amp; Alertas</span> <span class="tab-count">$($allErrors.Count)</span></button>
  <button class="tab-btn" data-tab="tab-logs"><span data-i18n="tab_logs">Logs</span> <span class="tab-count">$($allLogs.Count)</span></button>
  <button class="tab-btn" data-tab="tab-net"><span data-i18n="tab_net">IPs, ARP &amp; Seguranca</span> <span class="tab-count">$($allL3Intf.Count + $allArp.Count)</span></button>
  <button class="tab-btn" data-tab="tab-hw"><span data-i18n="tab_hw">Inventario &amp; HW</span> <span class="tab-count">$($allInventory.Count)</span></button>
  <button class="tab-btn" data-tab="tab-raw"><span data-i18n="tab_raw">Dados Brutos (show)</span> <span class="tab-count">$($allRawBlocks.Count)</span></button>
</nav>

<!-- ===================== ABA 1: VISAO GERAL ===================== -->
<section id="tab-overview" class="tab-pane active">
  <div class="kpis">
    <div class="kpi"><div class="kpi-val">$($dispositivos.Count)</div><div class="kpi-lbl" data-i18n="kpi_switches">Switches coletados</div></div>
    <div class="kpi"><div class="kpi-val">$totalPortsUp / $totalPortsAll</div><div class="kpi-lbl" data-i18n="kpi_ports">Portas conectadas</div></div>
    <div class="kpi"><div class="kpi-val">$($vlanResumoMap.Count)</div><div class="kpi-lbl" data-i18n="kpi_vlans">VLANs unicas</div></div>
    <div class="kpi"><div class="kpi-val">$($allTrunks.Count)</div><div class="kpi-lbl" data-i18n="kpi_trunks">Portas Trunk</div></div>
    <div class="kpi"><div class="kpi-val">$($uniqueEdges.Count)</div><div class="kpi-lbl" data-i18n="kpi_links">Links CDP/LLDP</div></div>
    <div class="kpi"><div class="kpi-val">$($allRoutes.Count)</div><div class="kpi-lbl" data-i18n="kpi_routes">Rotas L3</div></div>
    <div class="kpi $(if ($allErrors.Count -gt 0 -or $totalErrDis -gt 0) { 'kpi-err' })"><div class="kpi-val">$($allErrors.Count)</div><div class="kpi-lbl"><span data-i18n="kpi_errors">Erros / Alertas</span> ($totalErrDis err-dis)</div></div>
    <div class="kpi"><div class="kpi-val">$($allLogs.Count)</div><div class="kpi-lbl" data-i18n="kpi_logs">Entradas de Log</div></div>
  </div>

  <h2 data-i18n="h2_topo">Topologia 2D (CDP / LLDP)</h2>
  <div class="svg-box">
    <svg class="topologia" viewBox="0 0 $svgW $svgH" xmlns="http://www.w3.org/2000/svg">
      <rect width="$svgW" height="$svgH" fill="#161b22" rx="8"/>
      $($svgSb.ToString())
    </svg>
    <div class="legend">
      <span><i class="dot" style="background:#1a5276;border:1px solid #85c1e9"></i><span data-i18n="leg_sw_ok">Switch coletado (OK)</span></span>
      <span><i class="dot" style="background:#78281f;border:1px solid #f1948a"></i><span data-i18n="leg_sw_alert">Switch com alertas/err-disabled</span></span>
      <span><i class="dot" style="background:#5b2c6f;border:1px solid #d2b4de"></i><span data-i18n="leg_ext">Vizinho externo (Firewall/AP/Switch nao coletado)</span></span>
    </div>
  </div>

  <h2 data-i18n="h2_devices">Dispositivos</h2>
  <div class="grid">
    $($cardsSb.ToString())
  </div>
</section>

<!-- ===================== ABA 2: TOPOLOGIA & CAMINHOS ===================== -->
<section id="tab-topo" class="tab-pane">
  <div class="filters" data-scope="tab-topo">
    <select data-filter="switch">$swOptionsHtml</select>
    <select data-filter="proto">
      <option value="">CDP + LLDP</option>
      <option value="CDP" data-i18n="opt_cdp_only">Somente CDP</option>
      <option value="LLDP" data-i18n="opt_lldp_only">Somente LLDP</option>
    </select>
    <input type="search" data-filter="text" data-i18n-ph="ph_topo" placeholder="Filtrar vizinho, porta, IP, rota, MAC STP...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <h3 data-i18n="h3_neighbors">Vizinhos Descobertos (CDP / LLDP)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_local_port">Porta Local</th>
        <th data-i18n="th_proto">Proto</th>
        <th data-i18n="th_neighbor">Vizinho</th>
        <th data-i18n="th_neighbor_ip">IP Vizinho</th>
        <th data-i18n="th_remote_port">Porta Remota</th>
        <th data-i18n="th_platform">Plataforma</th>
        <th>Native VLAN</th>
      </tr></thead>
      <tbody>$(if ($allNeighbors.Count -gt 0) { $neighSb.ToString() } else { '<tr><td colspan="8" class="empty" data-i18n="empty_neighbors">Nenhum vizinho CDP/LLDP parseado.</td></tr>' })</tbody>
    </table>
  </div>

  <h3 data-i18n="h3_routes">Caminhos / Tabela de Rotas (show ip route)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_code">Codigo</th>
        <th data-i18n="th_dest">Destino / Prefixo</th>
        <th data-i18n="th_nexthop">Proximo Salto / Interface</th>
      </tr></thead>
      <tbody>$(if ($allRoutes.Count -gt 0) { $routeSb.ToString() } else { '<tr><td colspan="4" class="empty" data-i18n="empty_routes">Nenhuma rota parseada.</td></tr>' })</tbody>
    </table>
  </div>

  <h3 data-i18n="h3_stp">Spanning Tree Root (show spanning-tree root)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th>VLAN / MST</th>
        <th data-i18n="th_priority">Prioridade</th>
        <th>Root MAC</th>
        <th data-i18n="th_cost">Custo</th>
        <th>Root Port</th>
      </tr></thead>
      <tbody>$(if ($allStpRoots.Count -gt 0) { $stpSb.ToString() } else { '<tr><td colspan="6" class="empty" data-i18n="empty_stp">Nenhuma entrada de spanning-tree root parseada.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 3: VLANS ===================== -->
<section id="tab-vlans" class="tab-pane">
  <div class="filters" data-scope="tab-vlans">
    <select data-filter="switch">$swOptionsHtml</select>
    <select data-filter="status">
      <option value="" data-i18n="opt_all_status">Todos os status</option>
      <option value="active">active</option>
      <option value="suspended">suspended</option>
      <option value="act/unsup">act/unsup</option>
    </select>
    <input type="search" data-filter="text" data-i18n-ph="ph_vlans" placeholder="Filtrar ID VLAN, nome, porta...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <h3 data-i18n="h3_vlan_map">Mapa Consolidado de VLANs na Planta</h3>
  <div class="tbl-wrap">
    <table>
      <thead><tr>
        <th>VLAN ID</th>
        <th data-i18n="th_names">Nome(s)</th>
        <th data-i18n="th_sw_count">Qtd Switches</th>
        <th>Switches</th>
      </tr></thead>
      <tbody>$(if ($vlanResumoMap.Count -gt 0) { $vlanResumoSb.ToString() } else { '<tr><td colspan="4" class="empty" data-i18n="empty_vlans">Nenhuma VLAN parseada.</td></tr>' })</tbody>
    </table>
  </div>

  <h3 data-i18n="h3_vlan_sw">VLANs por Switch (show vlan brief)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th>VLAN</th>
        <th data-i18n="th_name">Nome</th>
        <th>Status</th>
        <th data-i18n="th_ports">Portas</th>
      </tr></thead>
      <tbody>$(if ($allVlans.Count -gt 0) { $vlanDetSb.ToString() } else { '<tr><td colspan="5" class="empty" data-i18n="empty_vlans_det">Nenhuma VLAN detalhada parseada.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 4: TRUNKS & ETHERCHANNEL ===================== -->
<section id="tab-trunks" class="tab-pane">
  <div class="filters" data-scope="tab-trunks">
    <select data-filter="switch">$swOptionsHtml</select>
    <input type="search" data-filter="text" data-i18n-ph="ph_trunks" placeholder="Filtrar porta, native VLAN, VLAN permitida, Port-Channel...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <h3 data-i18n="h3_trunks">Portas Trunk (show interfaces trunk)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_port">Porta</th>
        <th data-i18n="th_desc">Descricao</th>
        <th data-i18n="th_mode">Modo</th>
        <th>Encap</th>
        <th>Status</th>
        <th>Native</th>
        <th data-i18n="th_allowed">Permitidas</th>
        <th data-i18n="th_active">Ativas</th>
        <th>STP Forwarding</th>
      </tr></thead>
      <tbody>$(if ($allTrunks.Count -gt 0) { $trunkSb.ToString() } else { '<tr><td colspan="10" class="empty" data-i18n="empty_trunks">Nenhum trunk parseado.</td></tr>' })</tbody>
    </table>
  </div>

  <h3>EtherChannel / Port-Channel (show etherchannel summary)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_group">Grupo</th>
        <th>Port-Channel</th>
        <th data-i18n="th_protocol">Protocolo</th>
        <th data-i18n="th_members">Portas Membros</th>
      </tr></thead>
      <tbody>$(if ($allChannels.Count -gt 0) { $ecSb.ToString() } else { '<tr><td colspan="5" class="empty" data-i18n="empty_ec">Nenhum EtherChannel parseado.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 5: PORTAS ===================== -->
<section id="tab-ports" class="tab-pane">
  <div class="filters" data-scope="tab-ports">
    <select data-filter="switch">$swOptionsHtml</select>
    <select data-filter="status">
      <option value="" data-i18n="opt_all_status">Todos os status</option>
      <option value="connected">connected</option>
      <option value="notconnect">notconnect</option>
      <option value="err-disabled">err-disabled</option>
      <option value="disabled">disabled</option>
      <option value="sfpAbsent">sfpAbsent</option>
    </select>
    <input type="search" data-filter="text" data-i18n-ph="ph_ports" placeholder="Filtrar porta, descricao, VLAN, trunk, velocidade, SFP...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_port">Porta</th>
        <th data-i18n="th_desc">Descricao</th>
        <th>Status</th>
        <th>VLAN</th>
        <th>Duplex</th>
        <th data-i18n="th_speed">Velocidade</th>
        <th data-i18n="th_media">Tipo / Midia</th>
      </tr></thead>
      <tbody>$(if ($allPorts.Count -gt 0) { $portsSb.ToString() } else { '<tr><td colspan="8" class="empty" data-i18n="empty_ports">Nenhuma porta parseada.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 6: ERROS & ALERTAS ===================== -->
<section id="tab-errors" class="tab-pane">
  <div class="filters" data-scope="tab-errors">
    <select data-filter="switch">$swOptionsHtml</select>
    <select data-filter="sev">
      <option value="" data-i18n="opt_all_sev">Todas severidades</option>
      <option value="CRIT">CRIT</option>
      <option value="ERR">ERR</option>
      <option value="WARN">WARN</option>
    </select>
    <select data-filter="cat">$errCatOptionsHtml</select>
    <input type="search" data-filter="text" data-i18n-ph="ph_errors" placeholder="Filtrar porta, erro CRC/FCS, STP, hardware, mensagem...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Sev</th>
        <th>Switch</th>
        <th data-i18n="th_category">Categoria</th>
        <th data-i18n="th_target">Alvo / Porta</th>
        <th data-i18n="th_detail">Detalhe</th>
      </tr></thead>
      <tbody>$(if ($allErrors.Count -gt 0) { $errSb.ToString() } else { '<tr><td colspan="5" class="empty" data-i18n="empty_errors">Nenhum erro ou alerta critico detectado.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 7: LOGS ===================== -->
<section id="tab-logs" class="tab-pane">
  <div class="filters" data-scope="tab-logs">
    <select data-filter="switch">$swOptionsHtml</select>
    <select data-filter="sev">
      <option value="" data-i18n="opt_all_sev_07">Todas severidades (0-7)</option>
      <option value="crit" data-i18n="opt_sev_crit">Critico (0-2)</option>
      <option value="err" data-i18n="opt_sev_err">Erro (3)</option>
      <option value="warn" data-i18n="opt_sev_warn">Aviso (4)</option>
      <option value="info" data-i18n="opt_sev_info">Notice / Info (5-6)</option>
      <option value="debug">Debug (7)</option>
    </select>
    <select data-filter="fac">$facOptionsHtml</select>
    <input type="search" data-filter="text" data-i18n-ph="ph_logs" placeholder="Buscar texto no log (ex: UPDOWN, DUPLEX, FLAP, AUTH)...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_severity">Severidade</th>
        <th>Timestamp</th>
        <th>Facility</th>
        <th>Mnemonic</th>
        <th data-i18n="th_message">Mensagem</th>
      </tr></thead>
      <tbody>$(if ($allLogs.Count -gt 0) { $logsSb.ToString() } else { '<tr><td colspan="6" class="empty" data-i18n="empty_logs">Nenhuma linha de log Cisco (%FACILITY-SEV-MNEMONIC) parseada.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 8: IPS, ARP & SEGURANCA ===================== -->
<section id="tab-net" class="tab-pane">
  <div class="filters" data-scope="tab-net">
    <select data-filter="switch">$swOptionsHtml</select>
    <input type="search" data-filter="text" data-i18n-ph="ph_net" placeholder="Filtrar IP, MAC, SVI, interface...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <h3 data-i18n="h3_l3">Interfaces L3 / SVIs (show ip interface brief)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th>Interface</th>
        <th>IP</th>
        <th>Status / Proto</th>
      </tr></thead>
      <tbody>$(if ($allL3Intf.Count -gt 0) { $l3Sb.ToString() } else { '<tr><td colspan="4" class="empty" data-i18n="empty_l3">Nenhuma interface L3 parseada.</td></tr>' })</tbody>
    </table>
  </div>

  <h3 data-i18n="h3_arp">Tabela ARP (show ip arp)</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_ip_addr">Endereco IP</th>
        <th>MAC</th>
        <th data-i18n="th_age">Idade (Age)</th>
        <th>Interface</th>
      </tr></thead>
      <tbody>$(if ($allArp.Count -gt 0) { $arpSb.ToString() } else { '<tr><td colspan="5" class="empty" data-i18n="empty_arp">Nenhuma entrada ARP parseada.</td></tr>' })</tbody>
    </table>
  </div>

  <h3 data-i18n="h3_sec">Resumo de Seguranca</h3>
  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th>IP</th>
        <th>SSH</th>
        <th>Port-Security</th>
        <th data-i18n="th_acls">ACLs IP</th>
        <th>802.1X Auth</th>
        <th data-i18n="th_aaa">Sessoes AAA</th>
      </tr></thead>
      <tbody>$(if ($allSecurity.Count -gt 0) { $secSb.ToString() } else { '<tr><td colspan="7" class="empty" data-i18n="empty_sec">Sem dados de seguranca.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 9: INVENTARIO & HARDWARE ===================== -->
<section id="tab-hw" class="tab-pane">
  <div class="filters" data-scope="tab-hw">
    <select data-filter="switch">$swOptionsHtml</select>
    <input type="search" data-filter="text" data-i18n-ph="ph_hw" placeholder="Filtrar chassi, SFP, transceiver, PID, serial...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>

  <div class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th>Switch</th>
        <th data-i18n="th_component">Componente</th>
        <th data-i18n="th_desc">Descricao</th>
        <th>PID</th>
        <th>VID</th>
        <th>Serial (SN)</th>
      </tr></thead>
      <tbody>$(if ($allInventory.Count -gt 0) { $invSb.ToString() } else { '<tr><td colspan="6" class="empty" data-i18n="empty_inv">Nenhum item de show inventory parseado.</td></tr>' })</tbody>
    </table>
  </div>
</section>

<!-- ===================== ABA 10: DADOS BRUTOS (SHOW) ===================== -->
<section id="tab-raw" class="tab-pane">
  <div class="filters" data-scope="tab-raw">
    <select data-filter="switch">$swOptionsHtml</select>
    <select data-filter="cmd">$cmdOptionsHtml</select>
    <select data-filter="err">
      <option value="" data-i18n="opt_all_blocks">Todos os blocos</option>
      <option value="1" data-i18n="opt_err_only">Somente com erro/timeout</option>
    </select>
    <input type="search" data-filter="text" data-i18n-ph="ph_raw" placeholder="Buscar qualquer palavra na saida bruta dos comandos 'show'...">
    <button type="button" id="btn-expand-raw" data-i18n="btn_expand">Expandir visiveis</button>
    <button type="button" id="btn-collapse-raw" data-i18n="btn_collapse">Recolher</button>
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>
  <div id="raw-list">
    $($rawSb.ToString())
  </div>
</section>

<script>
(function () {
  var I18N = {
    pt: {
      title_prefix: "Mapa de Rede",
      meta_generated: "Gerado em",
      meta_source: "Fonte",
      note_title: "Para o Copilot:",
      note_p1: "envie este HTML +",
      note_p2: "+ saidas do FortiGate para refinar o diagrama 3D completo (topologia IT/OT, VLANs, trunks, rotas e dependencias).",
      tab_overview: "Visao Geral",
      tab_topo: "Topologia & Caminhos",
      tab_vlans: "VLANs",
      tab_trunks: "Trunks & EtherChannel",
      tab_ports: "Portas",
      tab_errors: "Erros & Alertas",
      tab_logs: "Logs",
      tab_net: "IPs, ARP & Seguranca",
      tab_hw: "Inventario & HW",
      tab_raw: "Dados Brutos (show)",
      kpi_switches: "Switches coletados",
      kpi_ports: "Portas conectadas",
      kpi_vlans: "VLANs unicas",
      kpi_trunks: "Portas Trunk",
      kpi_links: "Links CDP/LLDP",
      kpi_routes: "Rotas L3",
      kpi_errors: "Erros / Alertas",
      kpi_logs: "Entradas de Log",
      h2_topo: "Topologia 2D (CDP / LLDP)",
      h2_devices: "Dispositivos",
      leg_sw_ok: "Switch coletado (OK)",
      leg_sw_alert: "Switch com alertas/err-disabled",
      leg_ext: "Vizinho externo (Firewall/AP/Switch nao coletado)",
      svg_no_cdp: "Sem CDP/LLDP",
      svg_ext_node: "Vizinho externo",
      badge_alerts: "Alertas",
      badge_healthy: "Saudavel",
      badge_err_to: "erro/timeout",
      lbl_model_serial: "Modelo / Serial:",
      lbl_version: "Versao:",
      lbl_uptime: "Uptime:",
      lbl_cpu_mem: "CPU / Memoria:",
      lbl_ports: "Portas",
      opt_all_sw: "Todos os switches",
      opt_all_fac: "Todas as facilities",
      opt_all_cat: "Todas as categorias",
      opt_all_cmd: "Todos os comandos",
      opt_cdp_only: "Somente CDP",
      opt_lldp_only: "Somente LLDP",
      opt_all_status: "Todos os status",
      opt_all_sev: "Todas severidades",
      opt_all_sev_07: "Todas severidades (0-7)",
      opt_sev_crit: "Critico (0-2)",
      opt_sev_err: "Erro (3)",
      opt_sev_warn: "Aviso (4)",
      opt_sev_info: "Notice / Info (5-6)",
      opt_all_blocks: "Todos os blocos",
      opt_err_only: "Somente com erro/timeout",
      btn_clear: "Limpar",
      btn_expand: "Expandir visiveis",
      btn_collapse: "Recolher",
      h3_neighbors: "Vizinhos Descobertos (CDP / LLDP)",
      h3_routes: "Caminhos / Tabela de Rotas (show ip route)",
      h3_stp: "Spanning Tree Root (show spanning-tree root)",
      h3_vlan_map: "Mapa Consolidado de VLANs na Planta",
      h3_vlan_sw: "VLANs por Switch (show vlan brief)",
      h3_trunks: "Portas Trunk (show interfaces trunk)",
      h3_l3: "Interfaces L3 / SVIs (show ip interface brief)",
      h3_arp: "Tabela ARP (show ip arp)",
      h3_sec: "Resumo de Seguranca",
      th_local_port: "Porta Local",
      th_proto: "Proto",
      th_neighbor: "Vizinho",
      th_neighbor_ip: "IP Vizinho",
      th_remote_port: "Porta Remota",
      th_platform: "Plataforma",
      th_code: "Codigo",
      th_dest: "Destino / Prefixo",
      th_nexthop: "Proximo Salto / Interface",
      th_priority: "Prioridade",
      th_cost: "Custo",
      th_names: "Nome(s)",
      th_sw_count: "Qtd Switches",
      th_name: "Nome",
      th_ports: "Portas",
      th_port: "Porta",
      th_desc: "Descricao",
      th_mode: "Modo",
      th_allowed: "Permitidas",
      th_active: "Ativas",
      th_group: "Grupo",
      th_protocol: "Protocolo",
      th_members: "Portas Membros",
      th_speed: "Velocidade",
      th_media: "Tipo / Midia",
      th_category: "Categoria",
      th_target: "Alvo / Porta",
      th_detail: "Detalhe",
      th_severity: "Severidade",
      th_message: "Mensagem",
      th_ip_addr: "Endereco IP",
      th_age: "Idade (Age)",
      th_acls: "ACLs IP",
      th_aaa: "Sessoes AAA",
      th_component: "Componente",
      empty_neighbors: "Nenhum vizinho CDP/LLDP parseado.",
      empty_routes: "Nenhuma rota parseada.",
      empty_stp: "Nenhuma entrada de spanning-tree root parseada.",
      empty_vlans: "Nenhuma VLAN parseada.",
      empty_vlans_det: "Nenhuma VLAN detalhada parseada.",
      empty_trunks: "Nenhum trunk parseado.",
      empty_ec: "Nenhum EtherChannel parseado.",
      empty_ports: "Nenhuma porta parseada.",
      empty_errors: "Nenhum erro ou alerta critico detectado.",
      empty_logs: "Nenhuma linha de log Cisco (%FACILITY-SEV-MNEMONIC) parseada.",
      empty_l3: "Nenhuma interface L3 parseada.",
      empty_arp: "Nenhuma entrada ARP parseada.",
      empty_sec: "Sem dados de seguranca.",
      empty_inv: "Nenhum item de show inventory parseado.",
      ph_topo: "Filtrar vizinho, porta, IP, rota, MAC STP...",
      ph_vlans: "Filtrar ID VLAN, nome, porta...",
      ph_trunks: "Filtrar porta, native VLAN, VLAN permitida, Port-Channel...",
      ph_ports: "Filtrar porta, descricao, VLAN, trunk, velocidade, SFP...",
      ph_errors: "Filtrar porta, erro CRC/FCS, STP, hardware, mensagem...",
      ph_logs: "Buscar texto no log (ex: UPDOWN, DUPLEX, FLAP, AUTH)...",
      ph_net: "Filtrar IP, MAC, SVI, interface...",
      ph_hw: "Filtrar chassi, SFP, transceiver, PID, serial...",
      ph_raw: "Buscar qualquer palavra na saida bruta dos comandos 'show'...",
      count_fmt: function (s, t) { return "Exibindo " + s + " de " + t + " item(ns)"; }
    },
    en: {
      title_prefix: "Network Map",
      meta_generated: "Generated on",
      meta_source: "Source",
      note_title: "For Copilot:",
      note_p1: "upload this HTML +",
      note_p2: "+ FortiGate outputs to refine the complete 3D diagram (IT/OT topology, VLANs, trunks, routes, and dependencies).",
      tab_overview: "Overview",
      tab_topo: "Topology & Paths",
      tab_vlans: "VLANs",
      tab_trunks: "Trunks & EtherChannel",
      tab_ports: "Ports",
      tab_errors: "Errors & Alerts",
      tab_logs: "Logs",
      tab_net: "IPs, ARP & Security",
      tab_hw: "Inventory & HW",
      tab_raw: "Raw Output (show)",
      kpi_switches: "Collected switches",
      kpi_ports: "Connected ports",
      kpi_vlans: "Unique VLANs",
      kpi_trunks: "Trunk ports",
      kpi_links: "CDP/LLDP links",
      kpi_routes: "L3 routes",
      kpi_errors: "Errors / Alerts",
      kpi_logs: "Log entries",
      h2_topo: "2D Topology (CDP / LLDP)",
      h2_devices: "Devices",
      leg_sw_ok: "Collected switch (OK)",
      leg_sw_alert: "Switch with alerts/err-disabled",
      leg_ext: "External neighbor (Firewall/AP/Uncollected switch)",
      svg_no_cdp: "No CDP/LLDP",
      svg_ext_node: "External neighbor",
      badge_alerts: "Alerts",
      badge_healthy: "Healthy",
      badge_err_to: "error/timeout",
      lbl_model_serial: "Model / Serial:",
      lbl_version: "Version:",
      lbl_uptime: "Uptime:",
      lbl_cpu_mem: "CPU / Memory:",
      lbl_ports: "Ports",
      opt_all_sw: "All switches",
      opt_all_fac: "All facilities",
      opt_all_cat: "All categories",
      opt_all_cmd: "All commands",
      opt_cdp_only: "CDP only",
      opt_lldp_only: "LLDP only",
      opt_all_status: "All statuses",
      opt_all_sev: "All severities",
      opt_all_sev_07: "All severities (0-7)",
      opt_sev_crit: "Critical (0-2)",
      opt_sev_err: "Error (3)",
      opt_sev_warn: "Warning (4)",
      opt_sev_info: "Notice / Info (5-6)",
      opt_all_blocks: "All blocks",
      opt_err_only: "Errors/timeouts only",
      btn_clear: "Clear",
      btn_expand: "Expand visible",
      btn_collapse: "Collapse",
      h3_neighbors: "Discovered Neighbors (CDP / LLDP)",
      h3_routes: "Paths / Routing Table (show ip route)",
      h3_stp: "Spanning Tree Root (show spanning-tree root)",
      h3_vlan_map: "Consolidated Plant VLAN Map",
      h3_vlan_sw: "VLANs by Switch (show vlan brief)",
      h3_trunks: "Trunk Ports (show interfaces trunk)",
      h3_l3: "L3 Interfaces / SVIs (show ip interface brief)",
      h3_arp: "ARP Table (show ip arp)",
      h3_sec: "Security Summary",
      th_local_port: "Local Port",
      th_proto: "Proto",
      th_neighbor: "Neighbor",
      th_neighbor_ip: "Neighbor IP",
      th_remote_port: "Remote Port",
      th_platform: "Platform",
      th_code: "Code",
      th_dest: "Destination / Prefix",
      th_nexthop: "Next Hop / Interface",
      th_priority: "Priority",
      th_cost: "Cost",
      th_names: "Name(s)",
      th_sw_count: "Switch Count",
      th_name: "Name",
      th_ports: "Ports",
      th_port: "Port",
      th_desc: "Description",
      th_mode: "Mode",
      th_allowed: "Allowed",
      th_active: "Active",
      th_group: "Group",
      th_protocol: "Protocol",
      th_members: "Member Ports",
      th_speed: "Speed",
      th_media: "Type / Media",
      th_category: "Category",
      th_target: "Target / Port",
      th_detail: "Detail",
      th_severity: "Severity",
      th_message: "Message",
      th_ip_addr: "IP Address",
      th_age: "Age",
      th_acls: "IP ACLs",
      th_aaa: "AAA Sessions",
      th_component: "Component",
      empty_neighbors: "No CDP/LLDP neighbors parsed.",
      empty_routes: "No routes parsed.",
      empty_stp: "No spanning-tree root entries parsed.",
      empty_vlans: "No VLANs parsed.",
      empty_vlans_det: "No detailed VLANs parsed.",
      empty_trunks: "No trunks parsed.",
      empty_ec: "No EtherChannels parsed.",
      empty_ports: "No ports parsed.",
      empty_errors: "No critical errors or alerts detected.",
      empty_logs: "No Cisco log lines (%FACILITY-SEV-MNEMONIC) parsed.",
      empty_l3: "No L3 interfaces parsed.",
      empty_arp: "No ARP entries parsed.",
      empty_sec: "No security data.",
      empty_inv: "No show inventory items parsed.",
      ph_topo: "Filter neighbor, port, IP, route, STP MAC...",
      ph_vlans: "Filter VLAN ID, name, port...",
      ph_trunks: "Filter port, native VLAN, allowed VLAN, Port-Channel...",
      ph_ports: "Filter port, description, VLAN, trunk, speed, SFP...",
      ph_errors: "Filter port, CRC/FCS error, STP, hardware, message...",
      ph_logs: "Search log text (e.g., UPDOWN, DUPLEX, FLAP, AUTH)...",
      ph_net: "Filter IP, MAC, SVI, interface...",
      ph_hw: "Filter chassis, SFP, transceiver, PID, serial...",
      ph_raw: "Search any keyword in raw 'show' command outputs...",
      count_fmt: function (s, t) { return "Showing " + s + " of " + t + " item(s)"; }
    }
  };

  var currentLang = document.documentElement.getAttribute('data-default-lang') || 'pt';
  if (!I18N[currentLang]) currentLang = 'pt';
  var plantaName = document.documentElement.getAttribute('data-planta') || '';

  function applyLang(lang) {
    if (!I18N[lang]) return;
    currentLang = lang;
    var dict = I18N[lang];
    document.documentElement.lang = (lang === 'en') ? 'en' : 'pt-BR';
    document.title = dict.title_prefix + ' - ' + plantaName;

    document.querySelectorAll('[data-i18n]').forEach(function (el) {
      var k = el.getAttribute('data-i18n');
      if (dict[k]) el.textContent = dict[k];
    });
    document.querySelectorAll('[data-i18n-ph]').forEach(function (el) {
      var k = el.getAttribute('data-i18n-ph');
      if (dict[k]) el.placeholder = dict[k];
    });
    document.querySelectorAll('[data-pt][data-en]').forEach(function (el) {
      el.textContent = el.getAttribute('data-' + lang) || el.textContent;
    });
    document.querySelectorAll('[data-set-lang]').forEach(function (btn) {
      btn.classList.toggle('active', btn.getAttribute('data-set-lang') === lang);
    });
    document.querySelectorAll('.filters').forEach(function (bar) { applyFilter(bar); });
  }

  document.querySelectorAll('[data-set-lang]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      applyLang(btn.getAttribute('data-set-lang'));
    });
  });

  // Troca de abas (DOM seguro, zero recursos externos)
  var tabBtns = document.querySelectorAll('.tab-btn');
  var tabPanes = document.querySelectorAll('.tab-pane');
  tabBtns.forEach(function (btn) {
    btn.addEventListener('click', function () {
      var target = btn.getAttribute('data-tab');
      tabBtns.forEach(function (b) { b.classList.toggle('active', b === btn); });
      tabPanes.forEach(function (p) { p.classList.toggle('active', p.id === target); });
    });
  });

  // Filtros genericos por aba
  function applyFilter(bar) {
    var scopeId = bar.getAttribute('data-scope');
    var scope = document.getElementById(scopeId);
    if (!scope) return;

    var filters = {};
    var textQuery = '';
    bar.querySelectorAll('[data-filter]').forEach(function (el) {
      var k = el.getAttribute('data-filter');
      var v = (el.value || '').trim();
      if (k === 'text') { textQuery = v.toLowerCase(); }
      else if (v) { filters[k] = v; }
    });

    var items = scope.querySelectorAll('table.filterable tbody tr[data-switch], details.raw-item');
    var shown = 0, total = items.length;
    items.forEach(function (item) {
      var ok = true;
      for (var fk in filters) {
        if (item.getAttribute('data-' + fk) !== filters[fk]) { ok = false; break; }
      }
      if (ok && textQuery) {
        if ((item.textContent || '').toLowerCase().indexOf(textQuery) === -1) { ok = false; }
      }
      item.hidden = !ok;
      if (ok) shown++;
    });

    var info = bar.querySelector('.filter-info');
    if (info) {
      info.textContent = I18N[currentLang].count_fmt(shown, total);
    }
  }

  document.querySelectorAll('.filters').forEach(function (bar) {
    bar.querySelectorAll('[data-filter]').forEach(function (el) {
      el.addEventListener('input', function () { applyFilter(bar); });
      el.addEventListener('change', function () { applyFilter(bar); });
    });
    var clearBtn = bar.querySelector('.btn-clear');
    if (clearBtn) {
      clearBtn.addEventListener('click', function () {
        bar.querySelectorAll('[data-filter]').forEach(function (el) { el.value = ''; });
        applyFilter(bar);
      });
    }
  });

  var btnExp = document.getElementById('btn-expand-raw');
  var btnCol = document.getElementById('btn-collapse-raw');
  if (btnExp) {
    btnExp.addEventListener('click', function () {
      document.querySelectorAll('#raw-list details.raw-item').forEach(function (d) { if (!d.hidden) d.open = true; });
    });
  }
  if (btnCol) {
    btnCol.addEventListener('click', function () {
      document.querySelectorAll('#raw-list details.raw-item').forEach(function (d) { d.open = false; });
    });
  }

  applyLang(currentLang);
})();
</script>
</body>
</html>
"@

Set-Content -LiteralPath $ArquivoHtml -Value $html -Encoding UTF8

Write-Host "HTML gerado: $ArquivoHtml" -ForegroundColor Green
Write-Host ("Resumo: {0} switch(es) | {1} porta(s) | {2} VLAN(s) | {3} trunk(s) | {4} vizinho(s) | {5} erro(s)/alerta(s) | {6} log(s)" -f `
    $dispositivos.Count, $allPorts.Count, $vlanResumoMap.Count, $allTrunks.Count, $allNeighbors.Count, $allErrors.Count, $allLogs.Count)
