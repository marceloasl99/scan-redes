<#
================================================================================
 GERADOR DE MAPA HTML 2D INTERATIVO (PT-BR / EN) - PRONTO PARA O COPILOT
================================================================================
 Le o Inventario_<PLANTA>.txt gerado pela Etapa 2 e gera MapaRede_<PLANTA>.html
 na mesma pasta do .txt (ou em -OutputDir), 100% offline, bilingue (PT-BR / EN)
 e seguro.

 Destaques da Visao 2D da Rede:
   * Layout hierarquico automatico (Firewall/Gateway -> Core -> Distribuicao ->
     Acesso IT / Acesso OT -> Endpoints/APs -> Isolados) com alocacao de largura
     por subarvore + resolvedor geometrico anti-sobreposicao (NUNCA sobrepoe
     switches ou firewalls).
   * Cada link mostra: Switch A (Porta Local + Port-Channel) <-> Switch/FW B
     (Porta Remota), Modo (Trunk/Access/Routed), Native VLAN e VLANs na porta.
   * Interatividade 2D completa:
       - Arrastar e soltar qualquer equipamento para os lados (com anti-colisao)
       - Controles para abrir/espacar mais para o lado (Espacamento X e Y)
       - Pan (arrastar fundo), Zoom (- / + / Ajustar / Tela Cheia) e scroll
       - Destacar caminho de uma VLAN especifica em toda a topologia 2D
       - Filtrar por Zona (Todos / Core+FW / IT / OT)
       - Painel lateral de inspecao ao clicar em qualquer switch ou link
       - JSON estruturado (#topo-data) embutido para facilitar o refino 3D no Copilot

 Abas do relatorio (10 abas com filtros em tempo real):
   1. Mapa 2D & Interligacoes (Canvas 2D + Inspetor + Matriz Porta-a-Porta + Cards)
   2. Caminhos, Rotas & STP (show ip route, spanning-tree root, inconsistent)
   3. VLANs (consolidado na planta + detalhado por switch)
   4. Trunks & EtherChannel (4 subtabelas de trunk mescladas + LACP/PAgP)
   5. Portas & Status (show interfaces status + show interfaces description)
   6. Erros & Alertas (err-disabled, contadores > 0, STP, PSU/Temp, logs 0-3, SSH)
   7. Logs (severidade Cisco 0-7, facility, busca)
   8. IPs, ARP & Seguranca (SVIs/L3, ARP, SSH/port-security/802.1X/ACL/AAA)
   9. Inventario & HW (chassi, modulos, SFPs, PID/VID/SN)
  10. Dados Brutos (show) (todos os blocos 'show' coletados)

 Seguranca:
   * 100% offline (zero CDN/recursos externos)
   * Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'
   * HtmlEncode em todo HTML + escape seguro (\u003c/\u003e/\u0026) no JSON
   * JS usa apenas createElement/createElementNS/textContent/dataset (zero innerHTML)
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

function ConvertTo-SafeJson([object]$Obj) {
    $raw = $Obj | ConvertTo-Json -Depth 8 -Compress
    # Impede breakout de </script> ou interpretacao HTML
    return $raw.Replace('&', '\u0026').Replace('<', '\u003c').Replace('>', '\u003e')
}

function Normalize-IntfName([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name)) { return "" }
    $n = $Name.Trim()
    $n = $n -replace '(?i)^TenGigabitEthernet', 'Te'
    $n = $n -replace '(?i)^TwentyFiveGigE', 'Twe'
    $n = $n -replace '(?i)^FortyGigabitEthernet', 'Fo'
    $n = $n -replace '(?i)^HundredGigE', 'Hu'
    $n = $n -replace '(?i)^TwoGigabitEthernet', 'Tw'
    $n = $n -replace '(?i)^FiveGigabitEthernet', 'Fi'
    $n = $n -replace '(?i)^AppGigabitEthernet', 'Ap'
    $n = $n -replace '(?i)^GigabitEthernet', 'Gi'
    $n = $n -replace '(?i)^FastEthernet', 'Fa'
    $n = $n -replace '(?i)^Ethernet', 'Eth'
    $n = $n -replace '(?i)^Port-channel', 'Po'
    $n = $n -replace '(?i)^Management', 'Mgmt'
    $n = $n -replace '(?i)^Loopback', 'Lo'
    return $n
}

function Expand-VlanList([string]$VlanExpr) {
    $result = New-Object 'System.Collections.Generic.HashSet[int]'
    if ([string]::IsNullOrWhiteSpace($VlanExpr)) { return [int[]]@() }
    if ($VlanExpr -match '(?i)^(ALL|1-4094|1-4093)$') { return [int[]]@() }
    foreach ($part in ($VlanExpr -split ',')) {
        $p = $part.Trim()
        if ($p -match '^(\d+)-(\d+)$') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]
            if ($b -ge $a -and ($b - $a) -le 512) {
                for ($v = $a; $v -le $b; $v++) { [void]$result.Add($v) }
            }
        } elseif ($p -match '^\d+$') {
            [void]$result.Add([int]$p)
        }
    }
    $arr = New-Object int[] $result.Count
    $result.CopyTo($arr)
    [array]::Sort($arr)
    return ,$arr
}

function Format-CompactVlans([string]$VlanExpr) {
    if ([string]::IsNullOrWhiteSpace($VlanExpr)) { return "" }
    $v = $VlanExpr.Trim()
    if ($v.Length -le 22) { return $v }
    $parts = @($v -split ',')
    if ($parts.Count -le 4) { return $v.Substring(0, 20) + ".." }
    return (($parts[0..3] -join ',') + ",+" + ($parts.Count - 4))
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

# Indice por switch para cruzar CDP/LLDP <-> Status <-> EtherChannel <-> Trunk
$swPortMeta    = @{}   # "$sw|$normPort" -> @{ Status; Vlan; Speed; Duplex; Desc }
$swTrunkMeta   = @{}   # "$sw|$normPort" -> @{ Native; Allowed; Active; Status; Mode }
$swMemberToPo  = @{}   # "$sw|$normPort" -> "Po1"
$swPortErrMeta = @{}   # "$sw|$normPort" -> "Total=140 (...)"
$swVlanIdsMap  = @{}   # "$sw" -> int[]

# ------------------------- Extracao por dispositivo ---------------------------
$blocos = [regex]::Matches($txt, "(?ms)^ DISPOSITIVO\s+\d+\s+DE\s+\d+.*?(?=^ DISPOSITIVO\s+\d+\s+DE\s+\d+|\z)")

$devIndex = 0
foreach ($b in $blocos) {
    $devIndex++
    $bloco = $b.Value
    $ip    = if ($bloco -match "IP\s*:\s*([\d\.]+)") { $Matches[1] } else { "?" }
    $sshOk = if ($bloco -match "SshOk\s+:\s+(\w+)") { $Matches[1] } else { "True" }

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
    $hostname = ($hostname -replace '\..*$', '')
    $swLabel  = if ($hostname) { $hostname } else { $ip }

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
                $nInt = Normalize-IntfName $Matches[1]
                if ($dVal -and $nInt) { $descMap[$nInt] = $dVal }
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
                $pRaw    = $Matches[1].Trim()
                $pNorm   = Normalize-IntfName $pRaw
                $pDesc   = $Matches[2].Trim()
                $pStat   = $Matches[3].Trim()
                $pVlan   = $Matches[4].Trim()
                $pDuplex = $Matches[5].Trim()
                $pSpeed  = $Matches[6].Trim()
                $pType   = if ($Matches[7]) { $Matches[7].Trim() } else { "" }
                if ($descMap.ContainsKey($pNorm) -and $descMap[$pNorm].Length -gt $pDesc.Length) {
                    $pDesc = $descMap[$pNorm]
                }
                $swPortsTotal++
                if ($pStat -eq "connected") { $swPortsUp++ }
                if ($pStat -eq "err-disabled" -or $pStat -eq "faulty") {
                    $swPortsErrDis++
                    $allErrors.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; CatKey = "cat_port_$pStat"
                        CategoriaPt = "Porta $pStat"; CategoriaEn = "Port $pStat"
                        Severidade = "CRIT"; Alvo = $pNorm; Detalhe = "VLAN: $pVlan | Desc: $pDesc"
                    })
                }
                $swPortMeta["$swLabel|$pNorm"] = @{
                    Status = $pStat; Vlan = $pVlan; Speed = $pSpeed; Duplex = $pDuplex; Desc = $pDesc
                }
                $allPorts.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Porta = $pNorm; Descricao = $pDesc
                    Status = $pStat; Vlan = $pVlan; Duplex = $pDuplex; Speed = $pSpeed; Tipo = $pType
                })
            }
        }
    }

    # --- VLANs (show vlan brief) ---
    $swVlanCount = 0
    $swVlanList  = New-Object System.Collections.Generic.List[int]
    $swHasOtVlan = $false
    $vlanTxt = Get-SecaoTexto $secoesMap @("show vlan brief")
    if ($vlanTxt) {
        $curVlan = $null
        foreach ($ln in ($vlanTxt -split "\r?\n")) {
            if ($ln -match "^\s*VLAN\s+Name\s+Status" -or $ln -match "^\s*-+" -or [string]::IsNullOrWhiteSpace($ln)) { continue }
            if ($ln -match "^\s*(\d+)\s+(\S+)\s+(active|act/unsup|suspended|act/lshut)\s*(.*)$") {
                $vid = [int]$Matches[1]
                $vnm = $Matches[2].Trim()
                $curVlan = [pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; VlanId = $vid
                    Nome = $vnm; Status = $Matches[3].Trim(); Portas = $Matches[4].Trim()
                }
                $allVlans.Add($curVlan)
                $swVlanList.Add($vid)
                if ($vnm -match '(?i)(^OT_|_OT_|PLC|SCADA|IHM|DCS|AUTOMA|INDUS|ROBOT|ENVASE|FORNO|CALDEIRA)') {
                    $swHasOtVlan = $true
                }
                $swVlanCount++
            } elseif ($null -ne $curVlan -and $ln -match "^\s{15,}([A-Za-z][A-Za-z0-9/,\.\s\-]+)$") {
                $extra = $Matches[1].Trim()
                if ($curVlan.Portas) { $curVlan.Portas += ", " + $extra } else { $curVlan.Portas = $extra }
            }
        }
    }
    $swVlanIdsMap[$swLabel] = $swVlanList.ToArray()

    # --- EtherChannel / Port-Channel (antes de Trunk para mapear membros -> PoX) ---
    $ecTxt = Get-SecaoTexto $secoesMap @("show etherchannel summary", "show port-channel summary")
    if ($ecTxt) {
        foreach ($ln in ($ecTxt -split "\r?\n")) {
            if ($ln -match "^\s*(\d+)\s+(Po\d+)(\([^\)]+\))?\s+(\S+)\s*(.*)$") {
                $chGroup = $Matches[1]
                $poBase  = Normalize-IntfName $Matches[2]
                $poFlags = if ($Matches[3]) { $Matches[3] } else { "" }
                $chPo    = "$poBase$poFlags"
                $chProto = $Matches[4]
                $chPorts = $Matches[5].Trim()
                foreach ($tok in ($chPorts -split '\s+')) {
                    if ($tok -match '^([A-Za-z]+\d+[A-Za-z0-9/\.\-]*)') {
                        $memNorm = Normalize-IntfName $Matches[1]
                        $swMemberToPo["$swLabel|$memNorm"] = $poBase
                    }
                }
                $allChannels.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Grupo = $chGroup; PortChannel = $chPo
                    Protocolo = $chProto; Portas = $chPorts
                })
                if ($poFlags -match "\((SD|RD|D)\)") {
                    $allErrors.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; CatKey = "cat_ec_down"
                        CategoriaPt = "EtherChannel Down"; CategoriaEn = "EtherChannel Down"
                        Severidade = "WARN"; Alvo = $chPo; Detalhe = "Protocol: $chProto | Ports: $chPorts"
                    })
                }
            }
        }
    }

    # --- Trunks (show interfaces trunk - 4 subtabelas mescladas) ---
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
                $tp = Normalize-IntfName $Matches[1]
                $trunkMap[$tp] = [pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Porta = $tp
                    Modo = $Matches[2]; Encap = $Matches[3]; Status = $Matches[4]; NativeVlan = $Matches[5]
                    VlansPermitidas = ""; VlansAtivas = ""; VlansForwarding = ""
                    Descricao = if ($descMap.ContainsKey($tp)) { $descMap[$tp] } else { "" }
                }
            } elseif ($tMode -ge 2 -and $ln -match "^\s*(\S+)\s+(.+)$") {
                $tp = Normalize-IntfName $Matches[1]; $val = $Matches[2].Trim()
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
            $swTrunkMeta["$swLabel|$($tk.Porta)"] = @{
                Native = $tk.NativeVlan
                Allowed = $tk.VlansPermitidas
                Active = $tk.VlansAtivas
                Forwarding = $tk.VlansForwarding
                Mode = $tk.Modo
                Encap = $tk.Encap
            }
            $swTrunkCount++
        }
    }

    # --- CDP Neighbors Detail ---
    $cdpTxt = Get-SecaoTexto $secoesMap @("show cdp neighbors detail")
    if ($cdpTxt) {
        $cdpBlocks = $cdpTxt -split "-{10,}"
        foreach ($cb in $cdpBlocks) {
            if ($cb -notmatch "Device ID:") { continue }
            $nDev  = if ($cb -match "(?i)Device ID:\s*([^\r\n]+)") { ($Matches[1].Trim() -replace '\..*$', '') } else { "?" }
            $nIp   = if ($cb -match "(?i)IP address:\s*(\d+\.\d+\.\d+\.\d+)") { $Matches[1] } else { "" }
            $nPlat = if ($cb -match "(?i)Platform:\s*([^,\r\n]+)") { $Matches[1].Trim() } else { "" }
            $nCap  = if ($cb -match "(?i)Capabilities:\s*([^\r\n]+)") { $Matches[1].Trim() } else { "" }
            $nLoc  = if ($cb -match "(?i)Interface:\s*([^,\r\n]+)") { Normalize-IntfName $Matches[1] } else { "" }
            $nRem  = if ($cb -match "(?i)Port ID \(outgoing port\):\s*([^\r\n]+)") { Normalize-IntfName $Matches[1] } else { "" }
            $nNat  = if ($cb -match "(?i)Native VLAN:\s*(\d+)") { $Matches[1] } else { "" }
            $allNeighbors.Add([pscustomobject]@{
                Switch = $swLabel; Ip = $ip; Protocolo = "CDP"; PortaLocal = $nLoc
                Vizinho = $nDev; VizinhoIp = $nIp; PortaRemota = $nRem
                Plataforma = $nPlat; Capabilities = $nCap; NativeVlan = $nNat
            })
        }
    }

    # --- LLDP Neighbors Detail ---
    $lldpTxt = Get-SecaoTexto $secoesMap @("show lldp neighbors detail")
    if ($lldpTxt) {
        $lldpBlocks = $lldpTxt -split "-{10,}"
        foreach ($lb in $lldpBlocks) {
            if ($lb -notmatch "(?i)Local Intf:|System Name:") { continue }
            $nLoc  = if ($lb -match "(?i)Local Intf:\s*([^\r\n]+)") { Normalize-IntfName $Matches[1] } else { "" }
            $nRem  = if ($lb -match "(?i)Port id:\s*([^\r\n]+)") { Normalize-IntfName $Matches[1] } else { "" }
            $nDev  = if ($lb -match "(?i)System Name:\s*([^\r\n]+)") { ($Matches[1].Trim() -replace '\..*$', '') } else { "" }
            if (-not $nDev -and $lb -match "(?i)Chassis id:\s*([^\r\n]+)") { $nDev = $Matches[1].Trim() }
            $nIp   = if ($lb -match "(?i)IP:\s*(\d+\.\d+\.\d+\.\d+)") { $Matches[1] } else { "" }
            $nPlat = if ($lb -match "(?is)System Description:\s*\r?\n\s*([^\r\n]+)") { $Matches[1].Trim() } else { "" }
            if ($nDev -or $nLoc) {
                $allNeighbors.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Protocolo = "LLDP"; PortaLocal = $nLoc
                    Vizinho = $nDev; VizinhoIp = $nIp; PortaRemota = $nRem
                    Plataforma = $nPlat; Capabilities = ""; NativeVlan = ""
                })
            }
        }
    }

    # --- Rotas (show ip route) ---
    $swRouteCount = 0
    $routeTxt = Get-SecaoTexto $secoesMap @("show ip route")
    if ($routeTxt) {
        foreach ($ln in ($routeTxt -split "\r?\n")) {
            if ($ln -match "^\s*([CLSO\*DBRiaE12\s]{1,6}?)\s+(\d+\.\d+\.\d+\.\d+(?:/\d+)?)\s+(.*)$") {
                $rCode = $Matches[1].Trim(); $rPref = $Matches[2].Trim(); $rRest = $Matches[3].Trim()
                if ($rCode -and $rCode -notmatch "^(Codes|Gateway)") {
                    $allRoutes.Add([pscustomobject]@{
                        Switch = $swLabel; Ip = $ip; Codigo = $rCode; Destino = $rPref; ProximoSalto = $rRest
                    })
                    $swRouteCount++
                }
            }
        }
    }

    # --- Spanning Tree Root & Inconsistent Ports ---
    $isStpRootCount = 0
    $stpRootTxt = Get-SecaoTexto $secoesMap @("show spanning-tree root")
    if ($stpRootTxt) {
        foreach ($ln in ($stpRootTxt -split "\r?\n")) {
            if ($ln -match "^\s*(VLAN\d+|MST\d+)\s+(\d+)\s+([0-9a-fA-F\.:\-]+)\s+(\d+)\s+\d+\s+\d+\s+\d+\s*(.*)$") {
                $rp = Normalize-IntfName $Matches[5]
                if (-not $rp -and [int]$Matches[4] -eq 0) { $isStpRootCount++ }
                $allStpRoots.Add([pscustomobject]@{
                    Switch = $swLabel; Ip = $ip; Vlan = $Matches[1]; Prioridade = $Matches[2]
                    RootMac = $Matches[3]; Custo = $Matches[4]; RootPort = $rp
                })
            }
        }
    }
    $stpIncTxt = Get-SecaoTexto $secoesMap @("show spanning-tree inconsistentports")
    if ($stpIncTxt) {
        foreach ($ln in ($stpIncTxt -split "\r?\n")) {
            if ($ln -match "^\s*(VLAN\d+|MST\d+)\s+(\S+)\s+(.+)$") {
                $incV = $Matches[1]; $incP = Normalize-IntfName $Matches[2]; $incM = $Matches[3].Trim()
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

    # --- Contadores de Erro de Interface ---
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
                $ep = Normalize-IntfName $Matches[1]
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
                $swPortErrMeta["$swLabel|$ep"] = "Total=$totalE ($detStr)"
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

    # --- Interfaces L3 / SVIs ---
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

    # --- Tabela ARP ---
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

    # --- Inventario de Hardware ---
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

    # --- Logs ---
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

    # Classifica Zona IT vs OT automaticamente pelo modelo Industrial Ethernet, hostname ou VLANs OT
    $isOtDevice = ($modelo -match '(?i)^IE[\-\d]') -or ($swLabel -match '(?i)(^OT[\-_]|[\-_]OT[\-_]|[\-_]OT$|PLC|SCADA|ENVASE|PALET|EMBAL|ROBOT|SOLDA|FORNO|PINTURA|CALDEIRA|ETA|ETE|SUBEST)') -or ($swHasOtVlan -and $swLabel -notmatch '(?i)(CORE|[\-_]IT[\-_])')
    $zone = if ($swLabel -match '(?i)CORE') { "CORE" } elseif ($isOtDevice) { "OT" } else { "IT" }

    # Amostra resumida de portas locais (priorizando err-disabled/erros + portas conectadas) para o mouse-over
    $swPortsThis = @($allPorts | Where-Object { $_.Switch -eq $swLabel })
    $notablePorts = New-Object System.Collections.Generic.List[object]
    foreach ($sp in $swPortsThis) {
        $pErr = if ($swPortErrMeta.ContainsKey("$swLabel|$($sp.Porta)")) { $swPortErrMeta["$swLabel|$($sp.Porta)"] } else { "" }
        if ($sp.Status -eq "err-disabled" -or $sp.Status -eq "faulty" -or $pErr) {
            $pItem = [ordered]@{}
            $pItem['port'] = $sp.Porta; $pItem['status'] = $sp.Status; $pItem['vlan'] = $sp.Vlan
            $pItem['desc'] = $sp.Descricao; $pItem['speed'] = $sp.Speed; $pItem['err'] = $pErr
            $notablePorts.Add([pscustomobject]$pItem)
        }
    }
    foreach ($sp in $swPortsThis) {
        if ($notablePorts.Count -ge 10) { break }
        if ($sp.Status -eq "connected" -and $sp.Vlan -ne "trunk") {
            $pItem = [ordered]@{}
            $pItem['port'] = $sp.Porta; $pItem['status'] = $sp.Status; $pItem['vlan'] = $sp.Vlan
            $pItem['desc'] = $sp.Descricao; $pItem['speed'] = $sp.Speed; $pItem['err'] = ""
            $notablePorts.Add([pscustomobject]$pItem)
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
        Routes       = $swRouteCount
        StpRootCount = $isStpRootCount
        Zone         = $zone
        PortasTotal  = $swPortsTotal
        PortasUp     = $swPortsUp
        PortasErrDis = $swPortsErrDis
        AlertasCrit  = $swAlertCount
        SshOk        = $sshOk
        SecoesCount  = $secoesOrdem.Count
        PortSample   = $notablePorts.ToArray()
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

# ==============================================================================
# CONSTRUCAO DO GRAFO 2D (NOS + INTERLIGACOES PORTA-A-PORTA + VLANS NA PORTA)
# ==============================================================================

function Resolve-PortVlanInfo([string]$SwName, [string]$NormPort, [string]$CdpNative) {
    $po = ""
    if ($NormPort -and $swMemberToPo.ContainsKey("$SwName|$NormPort")) {
        $po = $swMemberToPo["$SwName|$NormPort"]
    }
    $tk = $null
    if ($NormPort -and $swTrunkMeta.ContainsKey("$SwName|$NormPort")) {
        $tk = $swTrunkMeta["$SwName|$NormPort"]
    } elseif ($po -and $swTrunkMeta.ContainsKey("$SwName|$po")) {
        $tk = $swTrunkMeta["$SwName|$po"]
    }
    $pm = if ($NormPort -and $swPortMeta.ContainsKey("$SwName|$NormPort")) { $swPortMeta["$SwName|$NormPort"] } else { $null }
    $errInfo = if ($NormPort -and $swPortErrMeta.ContainsKey("$SwName|$NormPort")) { $swPortErrMeta["$SwName|$NormPort"] } else { "" }

    $mode = ""; $native = $CdpNative; $vlansStr = ""; $speed = if ($pm) { $pm.Speed } else { "" }
    if ($null -ne $tk) {
        $mode = "TRUNK"
        if ($tk.Native) { $native = $tk.Native }
        $vlansStr = if ($tk.Active) { $tk.Active } elseif ($tk.Allowed) { $tk.Allowed } else { "ALL" }
    } elseif ($null -ne $pm) {
        if ($pm.Vlan -eq "trunk") {
            $mode = "TRUNK"
            $vlansStr = "ALL"
        } elseif ($pm.Vlan -eq "routed") {
            $mode = "ROUTED"
            $vlansStr = "L3"
        } elseif ($pm.Vlan -match '^\d+$') {
            $mode = "ACCESS"
            $vlansStr = $pm.Vlan
        }
    }
    return @{
        Po = $po; Mode = $mode; Native = $native; Vlans = $vlansStr
        Speed = $speed; Err = $errInfo
    }
}

$knownByUpper = @{}
$knownByIp    = @{}
$nodesMap     = [ordered]@{}

foreach ($d in $dispositivos) {
    $knownByUpper[$d.Hostname.ToUpperInvariant()] = $d.Hostname
    if ($d.Ip -and $d.Ip -ne "?") { $knownByIp[$d.Ip] = $d.Hostname }
    $nodesMap[$d.Hostname] = @{
        id       = $d.Hostname
        label    = $d.Hostname
        ip       = $d.Ip
        model    = $d.Modelo
        serial   = $d.Serial
        version  = $d.Versao
        uptime   = $d.Uptime
        cpu      = $d.Cpu
        mem      = $d.Memoria
        role     = "SWITCH"
        zone     = $d.Zone
        external = $false
        portsUp  = $d.PortasUp
        portsTot = $d.PortasTotal
        errDis   = $d.PortasErrDis
        alerts   = ($d.AlertasCrit + $d.PortasErrDis)
        vlansCnt = $d.Vlans
        trunksCnt= $d.Trunks
        routesCnt= $d.Routes
        stpRoots = $d.StpRootCount
        vlanIds  = @($swVlanIdsMap[$d.Hostname])
        ports    = $d.PortSample
        tier     = -1
    }
}

# Consolida todos os links fisicos (deduplicando A:pA <-> B:pB visto dos dois lados)
$physLinksMap = [ordered]@{}
foreach ($n in $allNeighbors) {
    $srcId = $n.Switch
    $dstId = ""
    if ($n.Vizinho -and $knownByUpper.ContainsKey($n.Vizinho.ToUpperInvariant())) {
        $dstId = $knownByUpper[$n.Vizinho.ToUpperInvariant()]
    } elseif ($n.VizinhoIp -and $knownByIp.ContainsKey($n.VizinhoIp)) {
        $dstId = $knownByIp[$n.VizinhoIp]
    } elseif ($n.Vizinho) {
        $dstId = $n.Vizinho
        if (-not $nodesMap.Contains($dstId)) {
            $isFw = ($dstId -match '(?i)^(FGT|FW|FORTIGATE|FIREWALL|PFSENSE|PA\-|SONICWALL|checkpoint)') -or ($n.Plataforma -match '(?i)(FortiGate|Firewall|Palo Alto|Check Point|ASA|Firepower)')
            $isRtr = (-not $isFw) -and (($dstId -match '(?i)^(RTR|ROUTER|ISR|ASR|GW)') -or ($n.Capabilities -match '(?i)\bRouter\b' -and $n.Capabilities -notmatch '(?i)\bSwitch\b'))
            $isAp  = ($dstId -match '(?i)^(AP[\-_]|WIFI|WLC)') -or ($n.Plataforma -match '(?i)(Aironet|Catalyst 91|Access Point|Meraki MR|Aruba AP)')
            $extRole = if ($isFw) { "FIREWALL" } elseif ($isRtr) { "ROUTER" } elseif ($isAp) { "AP" } else { "EXTERNAL" }
            $extZone = if ($isFw -or $isRtr) { "CORE" } else { "EXT" }
            $nodesMap[$dstId] = @{
                id = $dstId; label = $dstId; ip = $n.VizinhoIp; model = $n.Plataforma
                serial = ""; version = ""; uptime = ""; cpu = ""; mem = ""
                role = $extRole; zone = $extZone; external = $true
                portsUp = 0; portsTot = 0; errDis = 0; alerts = 0
                vlansCnt = 0; trunksCnt = 0; routesCnt = 0; stpRoots = 0
                vlanIds = @(); ports = @(); tier = -1
            }
            $knownByUpper[$dstId.ToUpperInvariant()] = $dstId
        }
    }
    if (-not $dstId -or $dstId -eq $srcId) { continue }

    $pSrc = if ($n.PortaLocal) { $n.PortaLocal } else { "?" }
    $pDst = if ($n.PortaRemota) { $n.PortaRemota } else { "?" }

    # Chave canonica ordenada para deduplicar A(pA)->B(pB) e B(pB)->A(pA)
    $end1 = "$srcId|$pSrc"
    $end2 = "$dstId|$pDst"
    if ([string]::Compare($end1, $end2, $true) -le 0) {
        $canonKey = "$end1<->$end2"
        $aId = $srcId; $aPort = $pSrc; $bId = $dstId; $bPort = $pDst
    } else {
        $canonKey = "$end2<->$end1"
        $aId = $dstId; $aPort = $pDst; $bId = $srcId; $bPort = $pSrc
    }

    $infoA = Resolve-PortVlanInfo -SwName $aId -NormPort $aPort -CdpNative $n.NativeVlan
    $infoB = Resolve-PortVlanInfo -SwName $bId -NormPort $bPort -CdpNative $n.NativeVlan

    $mode   = if ($infoA.Mode) { $infoA.Mode } elseif ($infoB.Mode) { $infoB.Mode } else { "LINK" }
    $native = if ($infoA.Native) { $infoA.Native } elseif ($infoB.Native) { $infoB.Native } else { $n.NativeVlan }
    $vlans  = if ($infoA.Vlans) { $infoA.Vlans } elseif ($infoB.Vlans) { $infoB.Vlans } else { "" }
    $speed  = if ($infoA.Speed) { $infoA.Speed } elseif ($infoB.Speed) { $infoB.Speed } else { "" }
    $errTxt = (@($infoA.Err, $infoB.Err) | Where-Object { $_ }) -join " | "

    if (-not $physLinksMap.Contains($canonKey)) {
        $vSet = New-Object 'System.Collections.Generic.HashSet[int]'
        foreach ($vx in (Expand-VlanList $vlans)) { [void]$vSet.Add([int]$vx) }
        if ($native -match '^\d+$') { [void]$vSet.Add([int]$native) }
        $vArr = New-Object int[] $vSet.Count; $vSet.CopyTo($vArr); [array]::Sort($vArr)
        $physLinksMap[$canonKey] = [pscustomobject]@{
            NodeA      = $aId
            PortA      = $aPort
            PoA        = $infoA.Po
            NodeB      = $bId
            PortB      = $bPort
            PoB        = $infoB.Po
            Protocolo  = $n.Protocolo
            Modo       = $mode
            NativeVlan = $native
            Vlans      = $vlans
            VlanIds    = $vArr
            Speed      = $speed
            Erros      = $errTxt
        }
    } else {
        $existing = $physLinksMap[$canonKey]
        if ($existing.Protocolo -notmatch $n.Protocolo) {
            $existing.Protocolo = "$($existing.Protocolo)+$($n.Protocolo)"
        }
        if (-not $existing.Vlans -and $vlans) {
            $existing.Vlans = $vlans
            $vSet = New-Object 'System.Collections.Generic.HashSet[int]'
            foreach ($vx in (Expand-VlanList $vlans)) { [void]$vSet.Add([int]$vx) }
            if ($native -match '^\d+$') { [void]$vSet.Add([int]$native) }
            $vArr = New-Object int[] $vSet.Count; $vSet.CopyTo($vArr); [array]::Sort($vArr)
            $existing.VlanIds = $vArr
        }
        if (-not $existing.NativeVlan -and $native) { $existing.NativeVlan = $native }
    }
}

# Agrupa links paralelos entre o mesmo par de equipamentos para o desenho 2D nao sobrepor linhas
$visualEdgesMap = [ordered]@{}
$adjMap = @{}
foreach ($nid in $nodesMap.Keys) { $adjMap[$nid] = New-Object 'System.Collections.Generic.HashSet[string]' }

foreach ($pl in $physLinksMap.Values) {
    [void]$adjMap[$pl.NodeA].Add($pl.NodeB)
    [void]$adjMap[$pl.NodeB].Add($pl.NodeA)

    # Propaga VLANs conhecidas para nos externos conectados (ex: FortiGate)
    if ($nodesMap[$pl.NodeA].external -and $pl.VlanIds.Count -gt 0) {
        $merged = New-Object 'System.Collections.Generic.HashSet[int]'
        foreach ($x in $nodesMap[$pl.NodeA].vlanIds) { [void]$merged.Add([int]$x) }
        foreach ($x in $pl.VlanIds) { [void]$merged.Add([int]$x) }
        $mArr = New-Object int[] $merged.Count; $merged.CopyTo($mArr); [array]::Sort($mArr)
        $nodesMap[$pl.NodeA].vlanIds = $mArr
    }
    if ($nodesMap[$pl.NodeB].external -and $pl.VlanIds.Count -gt 0) {
        $merged = New-Object 'System.Collections.Generic.HashSet[int]'
        foreach ($x in $nodesMap[$pl.NodeB].vlanIds) { [void]$merged.Add([int]$x) }
        foreach ($x in $pl.VlanIds) { [void]$merged.Add([int]$x) }
        $mArr = New-Object int[] $merged.Count; $merged.CopyTo($mArr); [array]::Sort($mArr)
        $nodesMap[$pl.NodeB].vlanIds = $mArr
    }

    $pairKey = if ([string]::Compare($pl.NodeA, $pl.NodeB, $true) -le 0) { "$($pl.NodeA)<->$($pl.NodeB)" } else { "$($pl.NodeB)<->$($pl.NodeA)" }
    if (-not $visualEdgesMap.Contains($pairKey)) {
        $visualEdgesMap[$pairKey] = @{
            id       = "edge_" + ($visualEdgesMap.Count + 1)
            from     = $pl.NodeA
            to       = $pl.NodeB
            portsA   = New-Object System.Collections.Generic.List[string]
            portsB   = New-Object System.Collections.Generic.List[string]
            poA      = $pl.PoA
            poB      = $pl.PoB
            mode     = $pl.Modo
            native   = $pl.NativeVlan
            vlans    = $pl.Vlans
            vlanIds  = New-Object 'System.Collections.Generic.HashSet[int]'
            proto    = $pl.Protocolo
            speed    = $pl.Speed
            hasError = (-not [string]::IsNullOrWhiteSpace($pl.Erros))
            linkList = New-Object System.Collections.Generic.List[object]
        }
    }
    $ve = $visualEdgesMap[$pairKey]
    if ($pl.NodeA -eq $ve.from) {
        if (-not $ve.portsA.Contains($pl.PortA)) { $ve.portsA.Add($pl.PortA) }
        if (-not $ve.portsB.Contains($pl.PortB)) { $ve.portsB.Add($pl.PortB) }
    } else {
        if (-not $ve.portsA.Contains($pl.PortB)) { $ve.portsA.Add($pl.PortB) }
        if (-not $ve.portsB.Contains($pl.PortA)) { $ve.portsB.Add($pl.PortA) }
    }
    foreach ($vid in $pl.VlanIds) { [void]$ve.vlanIds.Add([int]$vid) }
    if (-not $ve.vlans -and $pl.Vlans) { $ve.vlans = $pl.Vlans }
    if (-not $ve.native -and $pl.NativeVlan) { $ve.native = $pl.NativeVlan }
    if ($pl.Erros) { $ve.hasError = $true }
    $dItem = [ordered]@{}
    $dItem['from']     = $pl.NodeA; $dItem['fromPort'] = $pl.PortA; $dItem['fromPo'] = $pl.PoA
    $dItem['to']       = $pl.NodeB; $dItem['toPort']   = $pl.PortB; $dItem['toPo']   = $pl.PoB
    $dItem['mode']     = $pl.Modo;  $dItem['native']   = $pl.NativeVlan; $dItem['vlans'] = $pl.Vlans
    $dItem['proto']    = $pl.Protocolo; $dItem['speed'] = $pl.Speed; $dItem['errors'] = $pl.Erros
    $ve['linkList'].Add([pscustomobject]$dItem)
}

# ------------------------- Classificacao de Camadas (Tiers 0..5) --------------
# Tier 0: Firewalls / Routers
# Tier 1: Core Switches
# Tier 2: Distribution / Aggregation Switches
# Tier 3: Access Switches (IT a esquerda, OT a direita)
# Tier 4: Leaf Endpoints / APs externos
# Tier 5: Switches isolados (sem CDP/LLDP)

$fwNodes = @($nodesMap.Values | Where-Object { $_.role -in @("FIREWALL", "ROUTER") })
foreach ($fn in $fwNodes) { $fn.tier = 0 }

# Identifica Cores: nome CORE, ou conectado direto a FW/Router, ou STP Root / maior grau
$coreCandidates = New-Object System.Collections.Generic.List[object]
foreach ($nd in $nodesMap.Values) {
    if ($nd.tier -ge 0 -or $nd.external) { continue }
    $connectsToFw = $false
    foreach ($nb in $adjMap[$nd.id]) {
        if ($nodesMap[$nb].tier -eq 0) { $connectsToFw = $true; break }
    }
    if ($nd.label -match '(?i)CORE' -or $connectsToFw) {
        $coreCandidates.Add($nd)
    }
}
if ($coreCandidates.Count -eq 0) {
    # Fallback puramente topologico: switches com STP root ou maior grau de conexoes
    $best = @($nodesMap.Values | Where-Object { -not $_.external -and $adjMap[$_.id].Count -gt 0 } |
        Sort-Object @{Expression={ $_.stpRoots }; Descending=$true}, @{Expression={ $adjMap[$_.id].Count }; Descending=$true}, @{Expression={ $_.routesCnt }; Descending=$true} |
        Select-Object -First 2)
    foreach ($bNode in $best) { $coreCandidates.Add($bNode) }
}
foreach ($cn in $coreCandidates) {
    $cn.tier = 1
    $cn.role = "CORE"
    $cn.zone = "CORE"
}

# BFS a partir dos Cores para descobrir distancia hierarquica
$bfsDist = @{}
$parentOf = @{}
$queue = New-Object 'System.Collections.Generic.Queue[string]'
foreach ($cn in $coreCandidates) {
    $bfsDist[$cn.id] = 0
    $queue.Enqueue($cn.id)
}
while ($queue.Count -gt 0) {
    $curr = $queue.Dequeue()
    $dNext = $bfsDist[$curr] + 1
    foreach ($nb in ($adjMap[$curr] | Sort-Object)) {
        if ($nodesMap[$nb].tier -eq 0) { continue }
        if (-not $bfsDist.ContainsKey($nb)) {
            $bfsDist[$nb] = $dNext
            $parentOf[$nb] = $curr
            $queue.Enqueue($nb)
        }
    }
}

foreach ($nd in $nodesMap.Values) {
    if ($nd.tier -ge 0) { continue }
    if ($nd.external) {
        if ($nd.role -eq "AP") { $nd.tier = 4 }
        elseif ($adjMap[$nd.id].Count -gt 1) { $nd.tier = 2 }
        else { $nd.tier = 4 }
        continue
    }
    if ($adjMap[$nd.id].Count -eq 0) {
        $nd.tier = 5
        $nd.role = "ISOLATED"
        continue
    }
    # Verifica se tem filhos switches abaixo dele no BFS
    $hasSwitchChildren = $false
    foreach ($nb in $adjMap[$nd.id]) {
        if ($parentOf.ContainsKey($nb) -and $parentOf[$nb] -eq $nd.id -and -not $nodesMap[$nb].external) {
            $hasSwitchChildren = $true; break
        }
    }
    if ($nd.label -match '(?i)(DIST|AGG)' -or ($bfsDist.ContainsKey($nd.id) -and $bfsDist[$nd.id] -eq 1 -and $hasSwitchChildren)) {
        $nd.tier = 2
        $nd.role = if ($nd.zone -eq "OT") { "DIST_OT" } else { "DIST_IT" }
    } else {
        $nd.tier = 3
        $nd.role = if ($nd.zone -eq "OT") { "ACC_OT" } else { "ACC_IT" }
    }
}

# ------------------------- Calculo de Coordenadas 2D Sem Sobreposicao ---------
# Caixa do equipamento: 220 x 92 px. Passo generoso para cabos e rotulos de portas respirarem.
$NODE_W = 220; $NODE_H = 92
$STEP_X = 360; $STEP_Y = 300

# Ordena Distribuicao: IT a esquerda, OT a direita
$tier2Nodes = @($nodesMap.Values | Where-Object { $_.tier -eq 2 } |
    Sort-Object @{Expression={ if ($_.zone -eq "OT") { 1 } else { 0 } }}, @{Expression={ $_.label }})

# Agrupa switches de Acesso (Tier 3) embaixo do seu respectivo switch pai (Tier 2 ou Tier 1)
$tier3Nodes = @($nodesMap.Values | Where-Object { $_.tier -eq 3 } |
    Sort-Object @{Expression={ if ($_.zone -eq "OT") { 1 } else { 0 } }}, @{Expression={ if ($parentOf.ContainsKey($_.id)) { $parentOf[$_.id] } else { "ZZZ" } }}, @{Expression={ $_.label }})

# Se houver muitos switches de acesso sob o mesmo pai (ex: 6 por Dist, total 24),
# organiza em colunas de ate 3 por sub-linha sob cada pai (2 sub-linhas escalonadas),
# mantendo o diagrama compacto, legivel e 100% sem sobreposicao!
$parentGroups = [ordered]@{}
foreach ($t2 in $tier2Nodes) {
    $parentGroups[$t2.id] = New-Object System.Collections.Generic.List[object]
}
$orphanAccess = New-Object System.Collections.Generic.List[object]
foreach ($t3 in $tier3Nodes) {
    $parId = if ($parentOf.ContainsKey($t3.id)) { $parentOf[$t3.id] } else { "" }
    if ($parId -and $parentGroups.Contains($parId)) {
        $parentGroups[$parId].Add($t3)
    } else {
        $orphanAccess.Add($t3)
    }
}
if ($orphanAccess.Count -gt 0) {
    $parentGroups["__DIRECT__"] = $orphanAccess
}

$yTier0 = 80
$yTier1 = if ($fwNodes.Count -gt 0) { $yTier0 + $STEP_Y } else { 80 }
$yTier2 = $yTier1 + $STEP_Y
$yTier3A = if ($tier2Nodes.Count -gt 0) { $yTier2 + $STEP_Y } else { $yTier1 + $STEP_Y }
$maxSubRows = 1

$cursorX = 160
$groupCenterX = @{}

if ($parentGroups.Count -gt 0) {
    foreach ($gk in $parentGroups.Keys) {
        $children = $parentGroups[$gk]
        if ($children.Count -eq 0) {
            $groupCenterX[$gk] = $cursorX + ($NODE_W / 2)
            $cursorX += $STEP_X + 60
            continue
        }
        # Maximo de 3 colunas por sub-linha sob cada Dist (se > 6 filhos, 4 colunas)
        $colsPerGroup = if ($children.Count -le 3) { $children.Count } elseif ($children.Count -le 6) { 3 } else { 4 }
        $subRows = [int][Math]::Ceiling($children.Count / [double]$colsPerGroup)
        if ($subRows -gt $maxSubRows) { $maxSubRows = $subRows }

        $groupStartX = $cursorX
        for ($ci = 0; $ci -lt $children.Count; $ci++) {
            $col = $ci % $colsPerGroup
            $row = [int][Math]::Floor($ci / $colsPerGroup)
            # Deslocamento horizontal de 180px nas sub-linhas inferiores: cabos sobem no meio do corredor livre
            $stagger = ($row % 2) * 180
            $children[$ci]["x"] = [int]($groupStartX + ($col * $STEP_X) + $stagger)
            $children[$ci]["y"] = [int]($yTier3A + ($row * ($STEP_Y - 10)))
        }
        $maxStagger = if ($subRows -gt 1) { 180 } else { 0 }
        $groupWidth = (($colsPerGroup - 1) * $STEP_X) + $NODE_W + $maxStagger
        $groupCenterX[$gk] = [int]($groupStartX + ($groupWidth / 2))
        $cursorX = $groupStartX + $groupWidth + 180
    }
}

$totalCanvasW = [Math]::Max(1400, $cursorX + 100)
$centerX = [int]($totalCanvasW / 2)

# Posiciona Tier 2 (centralizado acima do seu grupo de filhos!)
for ($i = 0; $i -lt $tier2Nodes.Count; $i++) {
    $t2 = $tier2Nodes[$i]
    if ($groupCenterX.ContainsKey($t2.id)) {
        $t2["x"] = [int]($groupCenterX[$t2.id] - ($NODE_W / 2))
    } else {
        $span = $tier2Nodes.Count * ($STEP_X + 40)
        $t2["x"] = [int]($centerX - ($span / 2) + ($i * ($STEP_X + 40)))
    }
    $t2["y"] = $yTier2
}

# Posiciona Tier 1 (Cores centralizados)
$tier1Nodes = @($nodesMap.Values | Where-Object { $_.tier -eq 1 } | Sort-Object { $_.label })
$coreGap = [Math]::Max($STEP_X + 80, [int]($totalCanvasW / ([Math]::Max(2, $tier1Nodes.Count + 1) * 1.35)))
$coreSpan = ($tier1Nodes.Count - 1) * $coreGap
for ($i = 0; $i -lt $tier1Nodes.Count; $i++) {
    $tier1Nodes[$i]["x"] = [int]($centerX - ($coreSpan / 2) - ($NODE_W / 2) + ($i * $coreGap))
    $tier1Nodes[$i]["y"] = $yTier1
}

# Posiciona Tier 0 (Firewalls / Routers alinhados acima dos Cores)
$fwNodesSorted = @($fwNodes | Sort-Object { $_.label })
$fwSpan = ($fwNodesSorted.Count - 1) * $coreGap
for ($i = 0; $i -lt $fwNodesSorted.Count; $i++) {
    $fwNodesSorted[$i]["x"] = [int]($centerX - ($fwSpan / 2) - ($NODE_W / 2) + ($i * $coreGap))
    $fwNodesSorted[$i]["y"] = $yTier0
}

# Posiciona Tier 4 (APs / Endpoints externos abaixo do pai)
$yTier4 = $yTier3A + ($maxSubRows * ($STEP_Y - 10)) + 50
$tier4Nodes = @($nodesMap.Values | Where-Object { $_.tier -eq 4 } | Sort-Object { $_.label })
for ($i = 0; $i -lt $tier4Nodes.Count; $i++) {
    $t4 = $tier4Nodes[$i]
    $parId = if ($parentOf.ContainsKey($t4.id)) { $parentOf[$t4.id] } else { "" }
    if ($parId -and $nodesMap[$parId].ContainsKey("x")) {
        $t4["x"] = [int]$nodesMap[$parId]["x"]
    } else {
        $t4["x"] = 160 + ($i * $STEP_X)
    }
    $t4["y"] = $yTier4
}

# Posiciona Tier 5 (Isolados sem CDP/LLDP em grade limpa abaixo)
$yTier5 = if ($tier4Nodes.Count -gt 0) { $yTier4 + $STEP_Y } else { $yTier4 }
$tier5Nodes = @($nodesMap.Values | Where-Object { $_.tier -eq 5 } | Sort-Object { $_.label })
for ($i = 0; $i -lt $tier5Nodes.Count; $i++) {
    $col = $i % 6
    $row = [int][Math]::Floor($i / 6)
    $tier5Nodes[$i]["x"] = 160 + ($col * $STEP_X)
    $tier5Nodes[$i]["y"] = $yTier5 + ($row * ($STEP_Y - 20))
}

# Monta objetos JSON para o canvas 2D e para o Copilot
$jsonNodes = foreach ($nd in $nodesMap.Values) {
    $nObj = [ordered]@{}
    $nObj['id']        = $nd.id
    $nObj['label']     = $nd.label
    $nObj['ip']        = $nd.ip
    $nObj['model']     = $nd.model
    $nObj['serial']    = $nd.serial
    $nObj['version']   = $nd.version
    $nObj['uptime']    = $nd.uptime
    $nObj['cpu']       = $nd.cpu
    $nObj['mem']       = $nd.mem
    $nObj['role']      = $nd.role
    $nObj['zone']      = $nd.zone
    $nObj['external']  = $nd.external
    $nObj['tier']      = $nd.tier
    $nObj['x']         = if ($nd.ContainsKey("x")) { $nd.x } else { 160 }
    $nObj['y']         = if ($nd.ContainsKey("y")) { $nd.y } else { 160 }
    $nObj['portsUp']   = $nd.portsUp
    $nObj['portsTot']  = $nd.portsTot
    $nObj['errDis']    = $nd.errDis
    $nObj['alerts']    = $nd.alerts
    $nObj['vlansCnt']  = $nd.vlansCnt
    $nObj['trunksCnt'] = $nd.trunksCnt
    $nObj['vlanIds']   = @($nd.vlanIds)
    $nObj['ports']     = @($nd.ports)
    [pscustomobject]$nObj
}

$jsonEdges = foreach ($ve in $visualEdgesMap.Values) {
    $pAStr = ($ve.portsA -join ", ")
    $pBStr = ($ve.portsB -join ", ")
    if ($ve.poA -and $pAStr -notmatch [regex]::Escape($ve.poA)) { $pAStr = "$($ve.poA) ($pAStr)" }
    if ($ve.poB -and $pBStr -notmatch [regex]::Escape($ve.poB)) { $pBStr = "$($ve.poB) ($pBStr)" }
    $compactV = Format-CompactVlans $ve.vlans
    $vlanBadge = ""
    if ($ve.mode -eq "TRUNK") {
        $natPart = if ($ve.native) { "N:$($ve.native) " } else { "" }
        $vPart   = if ($compactV) { "V:$compactV" } else { "ALL" }
        $vlanBadge = ("TRUNK ${natPart}${vPart}").Trim()
    } elseif ($ve.mode -eq "ACCESS") {
        $vlanBadge = "VLAN $($ve.vlans)"
    } elseif ($ve.mode -eq "ROUTED") {
        $vlanBadge = "L3 ROUTED"
    } elseif ($ve.native) {
        $vlanBadge = "Nat VLAN $($ve.native)"
    } else {
        $vlanBadge = [string]$ve.proto
    }

    $veArr = New-Object int[] $ve.vlanIds.Count
    $ve.vlanIds.CopyTo($veArr)
    [array]::Sort($veArr)

    $eObj = [ordered]@{}
    $eObj['id']        = $ve.id
    $eObj['from']      = $ve.from
    $eObj['to']        = $ve.to
    $eObj['portFrom']  = $pAStr
    $eObj['portTo']    = $pBStr
    $eObj['mode']      = $ve.mode
    $eObj['native']    = $ve.native
    $eObj['vlans']     = $ve.vlans
    $eObj['vlanBadge'] = $vlanBadge
    $eObj['vlanIds']   = @($veArr)
    $eObj['proto']     = $ve.proto
    $eObj['speed']     = $ve.speed
    $eObj['hasError']  = $ve.hasError
    $eObj['links']     = $ve['linkList'].ToArray()
    [pscustomobject]$eObj
}

$pObj = [ordered]@{}
$pObj['planta'] = "$Planta"
$pObj['nodeW']  = $NODE_W
$pObj['nodeH']  = $NODE_H
$pObj['nodes']  = @($jsonNodes)
$pObj['edges']  = @($jsonEdges)
$topoPayload = [pscustomobject]$pObj
$topoJsonSafe = ConvertTo-SafeJson $topoPayload

# ------------------------- Opcoes de filtro -----------------------------------
$swOptionsSb = New-Object System.Text.StringBuilder
[void]$swOptionsSb.Append('<option value="" data-i18n="opt_all_sw">Todos os switches</option>')
foreach ($d in $dispositivos) {
    $swEnc = Html-Encode $d.Hostname
    [void]$swOptionsSb.Append("<option value=`"$swEnc`">$swEnc ($(Html-Encode $d.Ip))</option>")
}
$swOptionsHtml = $swOptionsSb.ToString()

$vlanFilterSb = New-Object System.Text.StringBuilder
[void]$vlanFilterSb.Append('<option value="" data-i18n="opt_all_vlans_map">Destacar VLAN: Todas</option>')
foreach ($vr in $vlanResumoMap.Values) {
    $vnStr = ($vr.Nomes | Sort-Object) -join "/"
    [void]$vlanFilterSb.Append("<option value=`"$($vr.VlanId)`">VLAN $($vr.VlanId) - $(Html-Encode $vnStr) ($($vr.Switches.Count) sw)</option>")
}
$vlanMapOptionsHtml = $vlanFilterSb.ToString()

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
# Matriz direta de interligacoes (Switch A : Porta A <-> Switch/FW B : Porta B + VLANs)
$linksMatrixSb = New-Object System.Text.StringBuilder
foreach ($pl in $physLinksMap.Values) {
    $poATag = if ($pl.PoA) { " <span class='badge badge-muted'>$(Html-Encode $pl.PoA)</span>" } else { "" }
    $poBTag = if ($pl.PoB) { " <span class='badge badge-muted'>$(Html-Encode $pl.PoB)</span>" } else { "" }
    $mCss   = if ($pl.Modo -eq "TRUNK") { "badge-info" } elseif ($pl.Modo -eq "ACCESS") { "badge-ok" } else { "badge-muted" }
    $errTag = if ($pl.Erros) { "<span class='badge badge-crit'>$(Html-Encode $pl.Erros)</span>" } else { "<span class='badge badge-ok'>OK</span>" }
    [void]$linksMatrixSb.Append("<tr data-switch=`"$(Html-Encode $pl.NodeA)`" data-peer=`"$(Html-Encode $pl.NodeB)`">")
    [void]$linksMatrixSb.Append("<td><strong>$(Html-Encode $pl.NodeA)</strong></td>")
    [void]$linksMatrixSb.Append("<td><code>$(Html-Encode $pl.PortA)</code>$poATag</td>")
    [void]$linksMatrixSb.Append("<td><strong>$(Html-Encode $pl.NodeB)</strong></td>")
    [void]$linksMatrixSb.Append("<td><code>$(Html-Encode $pl.PortB)</code>$poBTag</td>")
    [void]$linksMatrixSb.Append("<td><span class='badge $mCss'>$(Html-Encode $pl.Modo)</span></td>")
    [void]$linksMatrixSb.Append("<td><strong>$(Html-Encode $(if ($pl.NativeVlan) { $pl.NativeVlan } else { '-' }))</strong></td>")
    [void]$linksMatrixSb.Append("<td class='wrap'><code>$(Html-Encode $(if ($pl.Vlans) { $pl.Vlans } else { '-' }))</code></td>")
    [void]$linksMatrixSb.Append("<td>$(Html-Encode $pl.Protocolo)</td>")
    [void]$linksMatrixSb.Append("<td>$errTag</td></tr>`n")
}

# Cards de dispositivos
$cardsSb = New-Object System.Text.StringBuilder
foreach ($d in $dispositivos) {
    $alertTot = $d.AlertasCrit + $d.PortasErrDis
    $alertBadge = if ($alertTot -gt 0) {
        "<span class='badge badge-crit'><span data-i18n='badge_alerts'>Alertas</span>: $alertTot</span>"
    } else {
        "<span class='badge badge-ok' data-i18n='badge_healthy'>Saudavel</span>"
    }
    $zoneBadge = if ($d.Zone -eq "OT") { "<span class='badge badge-ot'>OT</span>" } elseif ($d.Zone -eq "CORE") { "<span class='badge badge-info'>CORE</span>" } else { "<span class='badge badge-muted'>IT</span>" }
    [void]$cardsSb.Append(@"
    <div class="card" data-switch="$(Html-Encode $d.Hostname)">
      <div class="card-header">
        <div>$zoneBadge <span class="hostname">$(Html-Encode $d.Hostname)</span> $alertBadge</div>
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

# Aba 2: Caminhos, Rotas & STP (Vizinhos brutos + Rotas + STP)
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

# Aba 3: VLANs
$vlanResumoSb = New-Object System.Text.StringBuilder
foreach ($vr in $vlanResumoMap.Values) {
    $nomesStr = ($vr.Nomes | Sort-Object) -join ", "
    $swsStr   = ($vr.Switches | Sort-Object) -join ", "
    [void]$vlanResumoSb.Append("<tr><td><strong>$($vr.VlanId)</strong></td><td>$(Html-Encode $nomesStr)</td><td>$($vr.Switches.Count)</td><td class='wrap'>$(Html-Encode $swsStr)</td></tr>`n")
}
$vlanDetSb = New-Object System.Text.StringBuilder
foreach ($v in ($allVlans | Sort-Object VlanId, Switch)) {
    $vCss = if ($v.Status -eq "active") { "badge-ok" } else { "badge-warn" }
    [void]$vlanDetSb.Append("<tr data-switch=`"$(Html-Encode $v.Switch)`" data-status=`"$(Html-Encode $v.Status)`">")
    [void]$vlanDetSb.Append("<td>$(Html-Encode $v.Switch)</td><td><strong>$($v.VlanId)</strong></td><td>$(Html-Encode $v.Nome)</td>")
    [void]$vlanDetSb.Append("<td><span class='badge $vCss'>$(Html-Encode $v.Status)</span></td><td class='wrap'><code>$(Html-Encode $v.Portas)</code></td></tr>`n")
}

# Aba 4: Trunks & EtherChannel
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

# Aba 5: Portas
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

# Aba 6: Erros & Alertas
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

# Aba 7: Logs
$logsSb = New-Object System.Text.StringBuilder
foreach ($lg in $allLogs) {
    [void]$logsSb.Append("<tr data-switch=`"$(Html-Encode $lg.Switch)`" data-sev=`"$(Html-Encode $lg.SevGroup)`" data-fac=`"$(Html-Encode $lg.Facility)`">")
    [void]$logsSb.Append("<td>$(Html-Encode $lg.Switch)</td><td><span class='badge $($lg.SevCss)'>$(Html-Encode $lg.SevLabel)</span></td>")
    [void]$logsSb.Append("<td><code>$(Html-Encode $lg.Timestamp)</code></td><td><code>$(Html-Encode $lg.Facility)</code></td>")
    [void]$logsSb.Append("<td><code>$(Html-Encode $lg.Mnemonic)</code></td><td class='wrap'>$(Html-Encode $lg.Mensagem)</td></tr>`n")
}

# Aba 8: IPs, ARP & Seguranca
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

# Aba 9: Inventario & Hardware
$invSb = New-Object System.Text.StringBuilder
foreach ($iv in $allInventory) {
    [void]$invSb.Append("<tr data-switch=`"$(Html-Encode $iv.Switch)`">")
    [void]$invSb.Append("<td>$(Html-Encode $iv.Switch)</td><td>$(Html-Encode $iv.Nome)</td><td>$(Html-Encode $iv.Descricao)</td>")
    [void]$invSb.Append("<td><code>$(Html-Encode $iv.Pid)</code></td><td>$(Html-Encode $iv.Vid)</td><td><code>$(Html-Encode $iv.Serial)</code></td></tr>`n")
}

# Aba 10: Dados Brutos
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

$plantaHtml   = Html-Encode $Planta
$txtNomeHtml  = Html-Encode (Split-Path -Leaf $TxtPath)
$genDateIso   = Get-Date -Format "yyyy-MM-dd HH:mm"
$errTabClass  = if ($allErrors.Count -gt 0) { "tab-btn tab-alert" } else { "tab-btn" }
$htmlLangAttr = if ($Lang -eq "en") { "en" } else { "pt-BR" }

# ------------------------- Monta documento HTML final -------------------------
$html = @"
<!DOCTYPE html>
<html lang="$htmlLangAttr" data-default-lang="$Lang" data-planta="$plantaHtml" data-theme="navy">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline';">
<title>Mapa de Rede - $plantaHtml</title>
<style>
  /* ==================== 6 TEMAS COMPLETOS (HTML + SVG 2D) ==================== */
  :root, html[data-theme="navy"] {
    --bg: #08111e; --panel: #101c2e; --panel2: #172740; --border: #283c59;
    --text: #e6edf3; --muted: #93a4b8; --heading: #93c5fd; --accent: #58a6ff; --accent2: #1f6feb;
    --code-bg: #060c16; --code-txt: #93c5fd; --card-head: #183254;
    --canvas-bg: #060d18; --canvas-dot: #1d3049;
    --tier-bg: rgba(147,197,253,0.03); --tier-border: rgba(147,197,253,0.10); --tier-text: #567396;
    --node-bg: #122136; --node-title: #f0f6fc; --node-sub: #93c5fd; --node-meta: #a3b3c6;
    --pill-port-bg: #0b1626; --pill-port-border: #334e70; --pill-port-txt: #93c5fd;
    --pill-vlan-bg: #132540; --pill-vlan-border: #2563eb; --pill-vlan-txt: #e2e8f0;
    --pill-ot-bg: #0c262a; --pill-ot-border: #0d9488;
    --tip-bg: rgba(12, 22, 38, 0.97); --tip-border: #3b82f6;
    --ok: #2ea043; --warn: #d29922; --err: #f85149; --crit: #da3633; --ot: #14b8a6;
  }
  /* 2. Escuro Preto (OLED / Alto Contraste) */
  html[data-theme="oled"] {
    --bg: #000000; --panel: #0a0b0e; --panel2: #13151a; --border: #282c34;
    --text: #f3f4f6; --muted: #9ca3af; --heading: #7dd3fc; --accent: #38bdf8; --accent2: #0284c7;
    --code-bg: #050507; --code-txt: #7dd3fc; --card-head: #141820;
    --canvas-bg: #000000; --canvas-dot: #22252d;
    --tier-bg: rgba(255,255,255,0.02); --tier-border: rgba(255,255,255,0.09); --tier-text: #6b7280;
    --node-bg: #0d0f14; --node-title: #ffffff; --node-sub: #7dd3fc; --node-meta: #9ca3af;
    --pill-port-bg: #08090c; --pill-port-border: #3f4451; --pill-port-txt: #7dd3fc;
    --pill-vlan-bg: #0f172a; --pill-vlan-border: #38bdf8; --pill-vlan-txt: #f8fafc;
    --pill-ot-bg: #051e1c; --pill-ot-border: #14b8a6;
    --tip-bg: rgba(6, 7, 10, 0.98); --tip-border: #38bdf8;
  }
  /* 3. Escuro Cinza (Grafite / Industrial) */
  html[data-theme="slate"] {
    --bg: #181a1f; --panel: #21252b; --panel2: #292e36; --border: #3b424d;
    --text: #e5e7eb; --muted: #9da5b4; --heading: #93c5fd; --accent: #60a5fa; --accent2: #2563eb;
    --code-bg: #131519; --code-txt: #93c5fd; --card-head: #2c333f;
    --canvas-bg: #14161a; --canvas-dot: #323842;
    --tier-bg: rgba(255,255,255,0.025); --tier-border: rgba(255,255,255,0.09); --tier-text: #7f8796;
    --node-bg: #23272f; --node-title: #f9fafb; --node-sub: #93c5fd; --node-meta: #b0b7c3;
    --pill-port-bg: #1a1d23; --pill-port-border: #4b5563; --pill-port-txt: #bfdbfe;
    --pill-vlan-bg: #1f2937; --pill-vlan-border: #60a5fa; --pill-vlan-txt: #f3f4f6;
    --pill-ot-bg: #132d2b; --pill-ot-border: #2dd4bf;
    --tip-bg: rgba(26, 29, 36, 0.97); --tip-border: #60a5fa;
  }
  /* 4. Escuro SCADA / OT (Verde-Esmeralda Industrial) */
  html[data-theme="cyber"] {
    --bg: #061316; --panel: #0b1e23; --panel2: #112a30; --border: #1e434c;
    --text: #e2f1f4; --muted: #86aeb7; --heading: #5eead4; --accent: #2dd4bf; --accent2: #0d9488;
    --code-bg: #040d0f; --code-txt: #5eead4; --card-head: #10353c;
    --canvas-bg: #040e10; --canvas-dot: #173840;
    --tier-bg: rgba(45,212,191,0.03); --tier-border: rgba(45,212,191,0.12); --tier-text: #4d858f;
    --node-bg: #0d2228; --node-title: #f0fdfa; --node-sub: #5eead4; --node-meta: #99c2ca;
    --pill-port-bg: #07171b; --pill-port-border: #285963; --pill-port-txt: #5eead4;
    --pill-vlan-bg: #0f2933; --pill-vlan-border: #2dd4bf; --pill-vlan-txt: #ecfeff;
    --pill-ot-bg: #092e28; --pill-ot-border: #10b981;
    --tip-bg: rgba(7, 23, 27, 0.97); --tip-border: #2dd4bf;
  }
  /* 5. Claro Branco (Apresentacao / Impressao) */
  html[data-theme="light"] {
    --bg: #f1f5f9; --panel: #ffffff; --panel2: #e2e8f0; --border: #cbd5e1;
    --text: #0f172a; --muted: #475569; --heading: #1d4ed8; --accent: #2563eb; --accent2: #1d4ed8;
    --code-bg: #eef2f6; --code-txt: #1e3a8a; --card-head: #dbeafe;
    --canvas-bg: #f8fafc; --canvas-dot: #cbd5e1;
    --tier-bg: rgba(37,99,235,0.035); --tier-border: rgba(37,99,235,0.18); --tier-text: #475569;
    --node-bg: #ffffff; --node-title: #0f172a; --node-sub: #1d4ed8; --node-meta: #475569;
    --pill-port-bg: #ffffff; --pill-port-border: #64748b; --pill-port-txt: #0f172a;
    --pill-vlan-bg: #eff6ff; --pill-vlan-border: #2563eb; --pill-vlan-txt: #1e3a8a;
    --pill-ot-bg: #f0fdfa; --pill-ot-border: #0d9488;
    --tip-bg: rgba(255, 255, 255, 0.98); --tip-border: #2563eb;
  }
  /* 6. Claro Cinza Suave (Conforto Visual / Sala Clara) */
  html[data-theme="sand"] {
    --bg: #e5e7eb; --panel: #f4f5f7; --panel2: #d8dce3; --border: #b8c0cc;
    --text: #111827; --muted: #4b5563; --heading: #1e40af; --accent: #2563eb; --accent2: #1e40af;
    --code-bg: #e2e5ec; --code-txt: #1e3a8a; --card-head: #d1d9e6;
    --canvas-bg: #eceef2; --canvas-dot: #b8c0cc;
    --tier-bg: rgba(30,64,175,0.04); --tier-border: rgba(30,64,175,0.18); --tier-text: #4b5563;
    --node-bg: #fcfcfd; --node-title: #111827; --node-sub: #1e40af; --node-meta: #4b5563;
    --pill-port-bg: #f9fafb; --pill-port-border: #6b7280; --pill-port-txt: #111827;
    --pill-vlan-bg: #e0e7ff; --pill-vlan-border: #3b82f6; --pill-vlan-txt: #1e3a8a;
    --pill-ot-bg: #ccfbf1; --pill-ot-border: #0d9488;
    --tip-bg: rgba(248, 249, 251, 0.98); --tip-border: #1e40af;
  }

  * { box-sizing: border-box; }
  body { font-family: 'Segoe UI', system-ui, Arial, sans-serif; background: var(--bg); color: var(--text); margin: 0; padding: 14px 20px 44px; }
  header { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 12px; border-bottom: 1px solid var(--border); padding-bottom: 10px; margin-bottom: 10px; }
  .head-right { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; }
  h1 { color: var(--heading); margin: 0; font-size: 21px; }
  h2 { color: var(--heading); margin: 18px 0 10px; font-size: 16px; }
  h3 { color: var(--heading); margin: 16px 0 8px; font-size: 14px; }
  .meta { color: var(--muted); font-size: 12.5px; }
  .nota { background: var(--panel2); border-left: 4px solid var(--warn); padding: 8px 13px; margin-bottom: 12px; border-radius: 4px; font-size: 12.5px; color: var(--text); }
  code { background: var(--code-bg); padding: 1px 5px; border-radius: 3px; font-family: Consolas, monospace; font-size: 12px; color: var(--code-txt); }

  .theme-select { background: var(--panel); color: var(--text); border: 1px solid var(--border); border-radius: 6px; padding: 5px 9px; font-size: 12px; cursor: pointer; font-weight: 600; }
  .lang-switch { display: inline-flex; border: 1px solid var(--border); border-radius: 6px; overflow: hidden; background: var(--panel); }
  .lang-btn { background: transparent; color: var(--muted); border: 0; padding: 5px 10px; font-size: 12px; font-weight: 600; cursor: pointer; }
  .lang-btn:hover { color: var(--text); background: var(--panel2); }
  .lang-btn.active { background: var(--accent2); color: #fff; }

  /* Abas */
  .tabs { display: flex; flex-wrap: wrap; gap: 6px; border-bottom: 1px solid var(--border); padding: 6px 0 10px; margin-bottom: 14px; position: sticky; top: 0; background: var(--bg); z-index: 20; }
  .tab-btn { background: var(--panel); color: var(--text); border: 1px solid var(--border); border-radius: 6px; padding: 6px 11px; cursor: pointer; font-size: 12.5px; display: inline-flex; align-items: center; gap: 6px; }
  .tab-btn:hover { border-color: var(--accent); background: var(--panel2); }
  .tab-btn.active { background: var(--accent2); border-color: var(--accent); color: #fff; font-weight: 600; }
  .tab-btn.tab-alert { border-color: var(--err); }
  .tab-count { background: rgba(128,128,128,0.18); padding: 1px 6px; border-radius: 10px; font-size: 11px; }
  .tab-btn.active .tab-count { background: rgba(255,255,255,0.22); color: #fff; }
  .tab-alert .tab-count { background: var(--crit); color: #fff; }
  .tab-pane { display: none; }
  .tab-pane.active { display: block; }

  /* KPIs */
  .kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(145px, 1fr)); gap: 8px; margin-bottom: 12px; }
  .kpi { background: var(--panel); border: 1px solid var(--border); border-radius: 8px; padding: 9px 12px; }
  .kpi-val { font-size: 21px; font-weight: 700; color: var(--heading); }
  .kpi-lbl { font-size: 11.5px; color: var(--muted); margin-top: 2px; }
  .kpi.kpi-err .kpi-val { color: var(--err); }

  /* ==================== MAPA 2D INTERATIVO ==================== */
  .map-shell { position: relative; border: 1px solid var(--border); border-radius: 10px; background: var(--panel); overflow: hidden; margin-bottom: 18px; }
  .map-shell.fullscreen, .map-shell:fullscreen { position: fixed; inset: 0; z-index: 100; margin: 0; border-radius: 0; border: 0; display: flex; flex-direction: column; width: 100vw; height: 100vh; }
  .map-toolbar { display: flex; flex-wrap: wrap; gap: 7px; align-items: center; padding: 8px 11px; background: var(--panel2); border-bottom: 1px solid var(--border); font-size: 12px; }
  .map-toolbar select, .map-toolbar button { background: var(--panel); color: var(--text); border: 1px solid var(--border); border-radius: 5px; padding: 5px 8px; font-size: 12px; cursor: pointer; }
  .map-toolbar button:hover, .map-toolbar select:hover { border-color: var(--accent); }
  .map-toolbar button.active-toggle { background: var(--accent2); color: #fff; border-color: var(--accent); }
  .ctrl-group { display: inline-flex; align-items: center; gap: 5px; background: var(--panel); padding: 3px 8px; border-radius: 6px; border: 1px solid var(--border); }
  .ctrl-group input[type="range"] { width: 80px; accent-color: var(--accent); cursor: pointer; }
  .ctrl-group label { display: inline-flex; align-items: center; gap: 4px; cursor: pointer; color: var(--text); white-space: nowrap; }

  .map-workspace { display: grid; grid-template-columns: 1fr 330px; min-height: 620px; height: 73vh; }
  .map-workspace.hide-panel { grid-template-columns: 1fr; }
  .map-workspace.hide-panel .map-inspector { display: none; }
  .map-shell.fullscreen .map-workspace, .map-shell:fullscreen .map-workspace { flex: 1; height: auto; min-height: 0; }
  @media (max-width: 1100px) { .map-workspace { grid-template-columns: 1fr; height: 70vh; } }

  .canvas-viewport { position: relative; overflow: auto; background-color: var(--canvas-bg); background-image: radial-gradient(var(--canvas-dot) 1px, transparent 1px); background-size: 24px 24px; cursor: grab; user-select: none; }
  .canvas-viewport.panning { cursor: grabbing; }
  svg#topo-svg { display: block; transform-origin: 0 0; }

  /* Estilos internos do SVG 2D adaptados aos 6 temas */
  .tier-band { fill: var(--tier-bg); stroke: var(--tier-border); stroke-dasharray: 5 5; }
  .tier-title { fill: var(--tier-text); font-size: 11px; font-weight: 700; letter-spacing: 0.8px; text-transform: uppercase; }
  .edge-group { cursor: pointer; transition: opacity 0.15s; }
  .edge-hit { fill: none; stroke: transparent; stroke-width: 15px; }
  .edge-line { fill: none; stroke: #3b82f6; stroke-width: 2.2px; opacity: 0.82; }
  .edge-line.edge-fw { stroke: #f97316; stroke-width: 2.7px; }
  .edge-line.edge-ot { stroke: #0d9488; stroke-width: 2.3px; }
  .edge-line.edge-err { stroke: #ef4444; stroke-dasharray: 6 3; stroke-width: 2.6px; }
  .edge-group.selected .edge-line, .edge-group:hover .edge-line, .edge-group.hover-link .edge-line { stroke: #eab308; stroke-width: 3.4px; opacity: 1; }
  .edge-group.vlan-hit .edge-line { stroke: #16a34a; stroke-width: 3.5px; opacity: 1; }

  .port-pill rect { fill: var(--pill-port-bg); stroke: var(--pill-port-border); stroke-width: 1px; rx: 4px; }
  .port-pill text { fill: var(--pill-port-txt); font-family: Consolas, monospace; font-size: 10px; font-weight: 700; }
  .vlan-pill rect { fill: var(--pill-vlan-bg); stroke: var(--pill-vlan-border); stroke-width: 1px; rx: 4px; }
  .vlan-pill.vlan-ot rect { stroke: var(--pill-ot-border); fill: var(--pill-ot-bg); }
  .vlan-pill text { fill: var(--pill-vlan-txt); font-family: Consolas, monospace; font-size: 10px; font-weight: 600; }

  .node-group { cursor: move; transition: opacity 0.15s; }
  .node-box { fill: var(--node-bg); stroke: #3b82f6; stroke-width: 1.9px; rx: 8px; }
  .node-head { fill: #1e40af; rx: 7px; }
  .node-role-fw .node-box { stroke: #f97316; }
  .node-role-fw .node-head { fill: #c2410c; }
  .node-role-core .node-box { stroke: #2563eb; stroke-width: 2.4px; }
  .node-role-core .node-head { fill: #1d4ed8; }
  .node-role-dist-it .node-box { stroke: #0284c7; }
  .node-role-dist-it .node-head { fill: #0369a1; }
  .node-role-dist-ot .node-box { stroke: #7c3aed; }
  .node-role-dist-ot .node-head { fill: #5b21b6; }
  .node-role-ot .node-box { stroke: #0d9488; }
  .node-role-ot .node-head { fill: #0f766e; }
  .node-role-ext .node-box { stroke: #9333ea; stroke-dasharray: 4 2; }
  .node-role-ext .node-head { fill: #6b21a8; }
  .node-alert .node-box { stroke: #ef4444 !important; stroke-width: 2.5px; }
  .node-group.selected .node-box, .node-group:hover .node-box { stroke: #eab308 !important; stroke-width: 3px; }
  .node-group.vlan-hit .node-box { stroke: #16a34a !important; stroke-width: 3px; }

  .node-badge-txt { fill: #ffffff; font-size: 9.5px; font-weight: 700; letter-spacing: 0.4px; }
  .node-title-txt { fill: var(--node-title); font-size: 12px; font-weight: 700; }
  .node-sub-txt { fill: var(--node-sub); font-family: Consolas, monospace; font-size: 10.5px; }
  .node-meta-txt { fill: var(--node-meta); font-size: 10px; }
  .dimmed { opacity: 0.16 !important; }

  /* Tooltip Flutuante Rico (Mouse-Over em Switches e Links - 2x maior, legivel em F11) */
  .map-tooltip {
    position: fixed; z-index: 9999; pointer-events: none;
    width: 720px; max-width: calc(100vw - 24px); max-height: calc(100vh - 24px); overflow: hidden;
    background: var(--tip-bg); color: var(--text);
    border: 2px solid var(--tip-border); border-radius: 14px;
    padding: 18px 22px; font-size: 20px; line-height: 1.45;
    box-shadow: 0 18px 46px rgba(0,0,0,0.55);
  }
  .tip-head { display: flex; justify-content: space-between; align-items: center; gap: 14px; border-bottom: 2px solid var(--border); padding-bottom: 10px; margin-bottom: 10px; }
  .tip-title { font-weight: 700; font-size: 24px; color: var(--heading); }
  .tip-ip { font-family: Consolas, monospace; font-size: 20px; color: var(--muted); }
  .tip-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 6px 18px; font-size: 18px; margin-bottom: 12px; }
  .tip-grid div span { color: var(--muted); }
  .tip-sec-title { font-weight: 700; font-size: 16px; text-transform: uppercase; letter-spacing: 0.6px; color: var(--heading); margin: 10px 0 6px; border-top: 2px solid var(--border); padding-top: 8px; }
  .tip-list { list-style: none; margin: 0; padding: 0; font-family: Consolas, monospace; font-size: 17px; }
  .tip-list li { padding: 5px 0; border-bottom: 1px dashed rgba(128,128,128,0.22); word-break: break-word; }
  .tip-list li:last-child { border-bottom: 0; }
  .tip-err { color: var(--err); font-weight: 600; }

  /* Inspetor Lateral */
  .map-inspector { border-left: 1px solid var(--border); background: var(--panel); padding: 11px 13px; overflow-y: auto; font-size: 12.5px; }
  .insp-head-row { display: flex; justify-content: space-between; align-items: flex-start; gap: 8px; margin-bottom: 6px; }
  .insp-title { font-size: 14px; font-weight: 700; color: var(--heading); margin: 0; word-break: break-word; }
  .btn-close-panel { background: transparent; color: var(--muted); border: 1px solid var(--border); border-radius: 5px; padding: 1px 7px; cursor: pointer; font-size: 13px; line-height: 1.3; }
  .btn-close-panel:hover { color: var(--text); border-color: var(--accent); }
  .insp-kv { margin: 4px 0; color: var(--text); }
  .insp-kv span { color: var(--muted); }
  .insp-links { list-style: none; padding: 0; margin: 10px 0 0; }
  .insp-links li { background: var(--panel2); border: 1px solid var(--border); border-radius: 6px; padding: 8px 9px; margin-bottom: 7px; font-size: 12px; }
  .insp-hint { color: var(--muted); font-size: 12px; line-height: 1.5; }

  .legend { display: flex; flex-wrap: wrap; gap: 12px; font-size: 11.5px; color: var(--muted); padding: 7px 12px; border-top: 1px solid var(--border); background: var(--panel2); align-items: center; }
  .dot { display: inline-block; width: 11px; height: 11px; border-radius: 3px; margin-right: 5px; vertical-align: middle; }

  /* Filtros, Cards e Tabelas */
  .filters { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; background: var(--panel); border: 1px solid var(--border); border-radius: 8px; padding: 9px 12px; margin-bottom: 12px; }
  .filters select, .filters input[type="search"] { background: var(--bg); color: var(--text); border: 1px solid var(--border); border-radius: 5px; padding: 6px 9px; font-size: 12.5px; }
  .filters input[type="search"] { min-width: 220px; flex: 1; }
  .filters button { background: var(--panel2); color: var(--text); border: 1px solid var(--border); border-radius: 5px; padding: 6px 10px; cursor: pointer; font-size: 12px; }
  .filters button:hover { border-color: var(--accent); }
  .filter-info { color: var(--muted); font-size: 12px; margin-left: auto; }

  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(350px, 1fr)); gap: 11px; margin-top: 10px; }
  .card { background: var(--panel); border: 1px solid var(--border); border-radius: 8px; overflow: hidden; }
  .card-header { background: var(--card-head); padding: 8px 12px; display: flex; justify-content: space-between; align-items: center; gap: 8px; }
  .hostname { font-weight: 700; font-size: 14px; }
  .ip { font-family: Consolas, monospace; color: var(--heading); font-size: 12.5px; }
  .card-body { padding: 10px 12px; font-size: 12.5px; }
  .card-body p { margin: 4px 0; }
  .mini-stats { display: flex; flex-wrap: wrap; gap: 10px; margin-top: 8px; padding-top: 7px; border-top: 1px solid var(--border); font-size: 11.5px; color: var(--muted); }
  .mini-stats strong { color: var(--text); }

  .tbl-wrap { overflow-x: auto; border: 1px solid var(--border); border-radius: 8px; background: var(--panel); margin-bottom: 16px; }
  table { width: 100%; border-collapse: collapse; font-size: 12.5px; }
  th { background: var(--panel2); color: var(--heading); text-align: left; padding: 8px 10px; border-bottom: 1px solid var(--border); white-space: nowrap; }
  td { padding: 6.5px 10px; border-bottom: 1px solid var(--border); vertical-align: top; }
  tr:hover td { background: rgba(88,166,255,0.08); }
  td.wrap { max-width: 420px; word-break: break-word; }
  .empty { color: var(--muted); font-style: italic; padding: 14px; text-align: center; }

  .badge { display: inline-block; padding: 2px 7px; border-radius: 10px; font-size: 11px; font-weight: 600; white-space: nowrap; }
  .badge-ok { background: rgba(46,160,67,0.18); color: #2ea043; border: 1px solid rgba(46,160,67,0.45); }
  .badge-ot { background: rgba(13,148,136,0.18); color: #0d9488; border: 1px solid rgba(13,148,136,0.45); }
  .badge-warn, .sev-warn { background: rgba(210,153,34,0.18); color: #b45309; border: 1px solid rgba(210,153,34,0.45); }
  html[data-theme="navy"] .badge-warn, html[data-theme="oled"] .badge-warn, html[data-theme="slate"] .badge-warn, html[data-theme="cyber"] .badge-warn,
  html[data-theme="navy"] .sev-warn, html[data-theme="oled"] .sev-warn, html[data-theme="slate"] .sev-warn, html[data-theme="cyber"] .sev-warn { color: #e3b341; }
  html[data-theme="navy"] .badge-ok, html[data-theme="oled"] .badge-ok, html[data-theme="slate"] .badge-ok, html[data-theme="cyber"] .badge-ok { color: #56d364; }
  html[data-theme="navy"] .badge-ot, html[data-theme="oled"] .badge-ot, html[data-theme="slate"] .badge-ot, html[data-theme="cyber"] .badge-ot { color: #5eead4; }
  .badge-err, .sev-err { background: rgba(248,81,73,0.18); color: #dc2626; border: 1px solid rgba(248,81,73,0.45); }
  html[data-theme="navy"] .badge-err, html[data-theme="oled"] .badge-err, html[data-theme="slate"] .badge-err, html[data-theme="cyber"] .badge-err,
  html[data-theme="navy"] .sev-err, html[data-theme="oled"] .sev-err, html[data-theme="slate"] .sev-err, html[data-theme="cyber"] .sev-err { color: #ff7b72; }
  .badge-crit, .sev-crit { background: rgba(218,54,51,0.24); color: #b91c1c; border: 1px solid rgba(248,81,73,0.7); }
  html[data-theme="navy"] .badge-crit, html[data-theme="oled"] .badge-crit, html[data-theme="slate"] .badge-crit, html[data-theme="cyber"] .badge-crit,
  html[data-theme="navy"] .sev-crit, html[data-theme="oled"] .sev-crit, html[data-theme="slate"] .sev-crit, html[data-theme="cyber"] .sev-crit { color: #ffa198; }
  .badge-info, .sev-info { background: rgba(37,99,235,0.16); color: var(--heading); border: 1px solid rgba(56,139,253,0.45); }
  .badge-muted, .sev-debug { background: rgba(139,148,158,0.16); color: var(--muted); border: 1px solid rgba(139,148,158,0.35); }

  details.raw-item { background: var(--panel); border: 1px solid var(--border); border-radius: 6px; margin-bottom: 8px; }
  details.raw-item summary { padding: 8px 12px; cursor: pointer; font-size: 12.5px; }
  details.raw-item pre { margin: 0; padding: 10px 12px; border-top: 1px solid var(--border); background: var(--code-bg); overflow-x: auto; font-family: Consolas, monospace; font-size: 12px; line-height: 1.4; color: var(--text); white-space: pre-wrap; }
  [hidden] { display: none !important; }
</style>
</head>
<body>

<header>
  <h1><span data-i18n="title_prefix">Mapa 2D de Rede</span> &mdash; $plantaHtml</h1>
  <div class="head-right">
    <div class="meta">
      <span data-i18n="meta_generated">Gerado em</span> $genDateIso &middot;
      <span data-i18n="meta_source">Fonte</span>: <code>$txtNomeHtml</code> &middot; 100% offline
    </div>
    <select class="theme-select" data-theme-picker aria-label="Theme">
      <option value="navy" data-i18n="thm_navy">Tema: Azul Escuro (NOC)</option>
      <option value="oled" data-i18n="thm_oled">Tema: Escuro Preto (OLED)</option>
      <option value="slate" data-i18n="thm_slate">Tema: Escuro Cinza (Grafite)</option>
      <option value="cyber" data-i18n="thm_cyber">Tema: Escuro Industrial (OT)</option>
      <option value="light" data-i18n="thm_light">Tema: Claro Branco</option>
      <option value="sand" data-i18n="thm_sand">Tema: Claro Cinza Suave</option>
    </select>
    <div class="lang-switch" role="group" aria-label="Language">
      <button type="button" class="lang-btn active" data-set-lang="pt">PT-BR</button>
      <button type="button" class="lang-btn" data-set-lang="en">EN</button>
    </div>
  </div>
</header>

<div class="nota">
  <strong data-i18n="note_title">Para o Copilot (Refino 3D):</strong>
  <span data-i18n="note_p1">este HTML ja contem o grafo 2D completo de interligacoes porta-a-porta + VLANs (bloco JSON <code>#topo-data</code>). Envie este HTML +</span>
  <code>$txtNomeHtml</code>
  <span data-i18n="note_p2">+ saidas do FortiGate ao Copilot para gerar o diagrama 3D final da planta.</span>
</div>

<nav class="tabs" role="tablist">
  <button class="tab-btn active" data-tab="tab-overview"><span data-i18n="tab_overview">Mapa 2D &amp; Interligacoes</span> <span class="tab-count">$($physLinksMap.Count)</span></button>
  <button class="tab-btn" data-tab="tab-topo"><span data-i18n="tab_topo">Caminhos, Rotas &amp; STP</span> <span class="tab-count">$($allRoutes.Count + $allStpRoots.Count)</span></button>
  <button class="tab-btn" data-tab="tab-vlans"><span data-i18n="tab_vlans">VLANs</span> <span class="tab-count">$($vlanResumoMap.Count)</span></button>
  <button class="tab-btn" data-tab="tab-trunks"><span data-i18n="tab_trunks">Trunks &amp; EtherChannel</span> <span class="tab-count">$($allTrunks.Count + $allChannels.Count)</span></button>
  <button class="tab-btn" data-tab="tab-ports"><span data-i18n="tab_ports">Portas</span> <span class="tab-count">$($allPorts.Count)</span></button>
  <button class="$errTabClass" data-tab="tab-errors"><span data-i18n="tab_errors">Erros &amp; Alertas</span> <span class="tab-count">$($allErrors.Count)</span></button>
  <button class="tab-btn" data-tab="tab-logs"><span data-i18n="tab_logs">Logs</span> <span class="tab-count">$($allLogs.Count)</span></button>
  <button class="tab-btn" data-tab="tab-net"><span data-i18n="tab_net">IPs, ARP &amp; Seguranca</span> <span class="tab-count">$($allL3Intf.Count + $allArp.Count)</span></button>
  <button class="tab-btn" data-tab="tab-hw"><span data-i18n="tab_hw">Inventario &amp; HW</span> <span class="tab-count">$($allInventory.Count)</span></button>
  <button class="tab-btn" data-tab="tab-raw"><span data-i18n="tab_raw">Dados Brutos (show)</span> <span class="tab-count">$($allRawBlocks.Count)</span></button>
</nav>

<!-- ===================== ABA 1: MAPA 2D & INTERLIGACOES ===================== -->
<section id="tab-overview" class="tab-pane active">
  <div class="kpis">
    <div class="kpi"><div class="kpi-val">$($dispositivos.Count)</div><div class="kpi-lbl" data-i18n="kpi_switches">Switches coletados</div></div>
    <div class="kpi"><div class="kpi-val">$($physLinksMap.Count)</div><div class="kpi-lbl" data-i18n="kpi_links">Interligacoes porta-a-porta</div></div>
    <div class="kpi"><div class="kpi-val">$totalPortsUp / $totalPortsAll</div><div class="kpi-lbl" data-i18n="kpi_ports">Portas conectadas</div></div>
    <div class="kpi"><div class="kpi-val">$($vlanResumoMap.Count)</div><div class="kpi-lbl" data-i18n="kpi_vlans">VLANs na planta</div></div>
    <div class="kpi"><div class="kpi-val">$($allTrunks.Count)</div><div class="kpi-lbl" data-i18n="kpi_trunks">Portas Trunk</div></div>
    <div class="kpi"><div class="kpi-val">$($allRoutes.Count)</div><div class="kpi-lbl" data-i18n="kpi_routes">Rotas L3</div></div>
    <div class="kpi $(if ($allErrors.Count -gt 0 -or $totalErrDis -gt 0) { 'kpi-err' })"><div class="kpi-val">$($allErrors.Count)</div><div class="kpi-lbl"><span data-i18n="kpi_errors">Erros / Alertas</span> ($totalErrDis err-dis)</div></div>
    <div class="kpi"><div class="kpi-val">$($allLogs.Count)</div><div class="kpi-lbl" data-i18n="kpi_logs">Entradas de Log</div></div>
  </div>

  <!-- CANVAS 2D INTERATIVO -->
  <div class="map-shell" id="map-shell">
    <div class="map-toolbar">
      <div class="ctrl-group">
        <button type="button" id="btn-zoom-out" title="Zoom -">&minus;</button>
        <span id="zoom-lbl" style="min-width:42px;text-align:center">100%</span>
        <button type="button" id="btn-zoom-in" title="Zoom +">+</button>
        <button type="button" id="btn-zoom-fit" data-i18n="btn_fit">Ajustar</button>
      </div>

      <div class="ctrl-group">
        <span data-i18n="lbl_spread_x">Espaco Lados (X):</span>
        <input type="range" id="rng-spread-x" min="100" max="260" step="10" value="100">
      </div>

      <div class="ctrl-group">
        <span data-i18n="lbl_spread_y">Espaco Vertical (Y):</span>
        <input type="range" id="rng-spread-y" min="90" max="200" step="10" value="100">
      </div>

      <select id="sel-map-vlan">$vlanMapOptionsHtml</select>

      <select id="sel-map-zone">
        <option value="" data-i18n="opt_zone_all">Zona: Todas (IT + OT)</option>
        <option value="CORE" data-i18n="opt_zone_core">Somente Firewall / Core</option>
        <option value="IT" data-i18n="opt_zone_it">Somente Rede IT (+ Core)</option>
        <option value="OT" data-i18n="opt_zone_ot">Somente Rede OT (+ Core)</option>
      </select>

      <div class="ctrl-group">
        <label><input type="checkbox" id="chk-show-ports" checked> <span data-i18n="chk_ports">Portas</span></label>
        <label><input type="checkbox" id="chk-show-vlans" checked> <span data-i18n="chk_vlans">VLANs</span></label>
      </div>

      <select class="theme-select" data-theme-picker aria-label="Theme">
        <option value="navy" data-i18n="thm_navy">Tema: Azul Escuro (NOC)</option>
        <option value="oled" data-i18n="thm_oled">Tema: Escuro Preto (OLED)</option>
        <option value="slate" data-i18n="thm_slate">Tema: Escuro Cinza (Grafite)</option>
        <option value="cyber" data-i18n="thm_cyber">Tema: Escuro Industrial (OT)</option>
        <option value="light" data-i18n="thm_light">Tema: Claro Branco</option>
        <option value="sand" data-i18n="thm_sand">Tema: Claro Cinza Suave</option>
      </select>

      <button type="button" id="btn-reset-layout" data-i18n="btn_reset_pos">Resetar Posicoes</button>
      <button type="button" id="btn-toggle-panel" data-i18n="btn_hide_panel">Ocultar Painel</button>
      <button type="button" id="btn-fullscreen" data-i18n="btn_fullscreen">Tela Cheia</button>
    </div>

    <div class="map-workspace" id="map-workspace">
      <div class="canvas-viewport" id="canvas-viewport">
        <svg id="topo-svg" xmlns="http://www.w3.org/2000/svg"></svg>
      </div>
      <aside class="map-inspector" id="map-inspector">
        <div class="insp-head-row">
          <div class="insp-title" id="insp-title" data-i18n="insp_default_title">Inspecao de Equipamento / Link</div>
          <button type="button" class="btn-close-panel" id="btn-close-panel" title="Close">&times;</button>
        </div>
        <div id="insp-body" class="insp-hint" data-i18n="insp_default_hint">
          Passe o mouse sobre qualquer switch ou cabo para ver os dados instantaneamente, use a roda do mouse (scroll) para dar zoom e arraste o fundo para navegar. Clique para fixar detalhes ou oculte este painel para usar 100% da tela (F11).
        </div>
      </aside>
    </div>
    <div id="map-tooltip" class="map-tooltip" hidden></div>

    <div class="legend">
      <span><i class="dot" style="background:#9a3412;border:1px solid #fb923c"></i><span data-i18n="leg_fw">Firewall / Gateway</span></span>
      <span><i class="dot" style="background:#1d4ed8;border:1px solid #60a5fa"></i><span data-i18n="leg_core">Switch Core</span></span>
      <span><i class="dot" style="background:#0369a1;border:1px solid #38bdf8"></i><span data-i18n="leg_dist_it">Distribuicao IT</span></span>
      <span><i class="dot" style="background:#5b21b6;border:1px solid #a78bfa"></i><span data-i18n="leg_dist_ot">Distribuicao OT</span></span>
      <span><i class="dot" style="background:#1e3a8a;border:1px solid #3b82f6"></i><span data-i18n="leg_acc_it">Acesso IT</span></span>
      <span><i class="dot" style="background:#0f766e;border:1px solid #2dd4bf"></i><span data-i18n="leg_acc_ot">Acesso OT / Industrial</span></span>
      <span><i class="dot" style="background:#581c87;border:1px solid #c084fc"></i><span data-i18n="leg_ext">Vizinho Externo / AP</span></span>
      <span><i class="dot" style="background:#1f1410;border:2px solid #f85149"></i><span data-i18n="leg_sw_alert">Com Alerta / Err-Disabled</span></span>
    </div>
  </div>

  <!-- MATRIZ DIRETA DE INTERLIGACOES PORTA-A-PORTA + VLANS -->
  <h2 data-i18n="h2_matrix">Matriz de Interligacoes (Switch &harr; Porta &harr; Vizinho &harr; VLANs na Porta)</h2>
  <div class="filters" data-scope="matrix-wrap">
    <select data-filter="switch">$swOptionsHtml</select>
    <input type="search" data-filter="text" data-i18n-ph="ph_matrix" placeholder="Filtrar switch, firewall, porta (Gi1/0/1, Po1, port1), native VLAN ou lista de VLANs...">
    <button type="button" class="btn-clear" data-i18n="btn_clear">Limpar</button>
    <span class="filter-info"></span>
  </div>
  <div id="matrix-wrap" class="tbl-wrap">
    <table class="filterable">
      <thead><tr>
        <th data-i18n="th_dev_a">Equipamento A</th>
        <th data-i18n="th_port_a">Porta A</th>
        <th data-i18n="th_dev_b">Equipamento B</th>
        <th data-i18n="th_port_b">Porta B</th>
        <th data-i18n="th_mode">Modo</th>
        <th>Native VLAN</th>
        <th data-i18n="th_vlans_on_port">VLANs nessa Porta</th>
        <th data-i18n="th_proto">Proto</th>
        <th data-i18n="th_health">Saude</th>
      </tr></thead>
      <tbody>$(if ($physLinksMap.Count -gt 0) { $linksMatrixSb.ToString() } else { '<tr><td colspan="9" class="empty" data-i18n="empty_neighbors">Nenhuma interligacao CDP/LLDP detectada.</td></tr>' })</tbody>
    </table>
  </div>

  <h2 data-i18n="h2_devices">Dispositivos Coletados</h2>
  <div class="grid">
    $($cardsSb.ToString())
  </div>
</section>

<!-- ===================== ABA 2: CAMINHOS, ROTAS & STP ===================== -->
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

  <h3 data-i18n="h3_routes">Caminhos L3 / Tabela de Rotas (show ip route)</h3>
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

  <h3 data-i18n="h3_stp">Spanning Tree Root por VLAN (show spanning-tree root)</h3>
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

  <h3 data-i18n="h3_neighbors">Saida Bruta de Vizinhos (CDP / LLDP)</h3>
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
        <th data-i18n="th_ports">Portas de Acesso</th>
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

<!-- GRAFO ESTRUTURADO (USADO PELO MAPA 2D E PELO COPILOT PARA GERAR O 3D) -->
<script type="application/json" id="topo-data">$topoJsonSafe</script>

<script>
(function () {
  var SVG_NS = "http://www.w3.org/2000/svg";

  var I18N = {
    pt: {
      title_prefix: "Mapa 2D de Rede",
      meta_generated: "Gerado em",
      meta_source: "Fonte",
      note_title: "Para o Copilot (Refino 3D):",
      note_p1: "este HTML ja contem o grafo 2D completo de interligacoes porta-a-porta + VLANs (bloco JSON #topo-data). Envie este HTML +",
      note_p2: "+ saidas do FortiGate ao Copilot para gerar o diagrama 3D final da planta.",
      tab_overview: "Mapa 2D & Interligacoes",
      tab_topo: "Caminhos, Rotas & STP",
      tab_vlans: "VLANs",
      tab_trunks: "Trunks & EtherChannel",
      tab_ports: "Portas",
      tab_errors: "Erros & Alertas",
      tab_logs: "Logs",
      tab_net: "IPs, ARP & Seguranca",
      tab_hw: "Inventario & HW",
      tab_raw: "Dados Brutos (show)",
      kpi_switches: "Switches coletados",
      kpi_links: "Interligacoes porta-a-porta",
      kpi_ports: "Portas conectadas",
      kpi_vlans: "VLANs na planta",
      kpi_trunks: "Portas Trunk",
      kpi_routes: "Rotas L3",
      kpi_errors: "Erros / Alertas",
      kpi_logs: "Entradas de Log",
      btn_fit: "Ajustar",
      lbl_spread_x: "Espaco Lados (X):",
      lbl_spread_y: "Espaco Vertical (Y):",
      opt_all_vlans_map: "Destacar VLAN: Todas",
      opt_zone_all: "Zona: Todas (IT + OT)",
      opt_zone_core: "Somente Firewall / Core",
      opt_zone_it: "Somente Rede IT (+ Core)",
      opt_zone_ot: "Somente Rede OT (+ Core)",
      chk_ports: "Portas",
      chk_vlans: "VLANs",
      btn_reset_pos: "Resetar Posicoes",
      btn_hide_panel: "Ocultar Painel",
      btn_show_panel: "Mostrar Painel",
      btn_fullscreen: "Tela Cheia",
      thm_navy: "Tema: Azul Escuro (NOC)",
      thm_oled: "Tema: Escuro Preto (OLED)",
      thm_slate: "Tema: Escuro Cinza (Grafite)",
      thm_cyber: "Tema: Escuro Industrial (OT)",
      thm_light: "Tema: Claro Branco",
      thm_sand: "Tema: Claro Cinza Suave",
      tip_uplinks: "Interligacoes (Porta <-> Vizinho)",
      tip_local_ports: "Portas Locais / Acesso / Alertas",
      insp_default_title: "Inspecao de Equipamento / Link",
      insp_default_hint: "Passe o mouse sobre qualquer switch ou cabo para ver os dados instantaneamente, use a roda do mouse (scroll) para dar zoom e arraste o fundo para navegar. Clique para fixar detalhes ou oculte este painel para usar 100% da tela (F11).",
      insp_connections: "Interligacoes deste equipamento",
      insp_no_links: "Sem links CDP/LLDP registrados.",
      insp_vlans_here: "VLANs neste link",
      insp_native: "Native VLAN",
      insp_mode: "Modo",
      insp_proto: "Protocolo",
      leg_fw: "Firewall / Gateway",
      leg_core: "Switch Core",
      leg_dist_it: "Distribuicao IT",
      leg_dist_ot: "Distribuicao OT",
      leg_acc_it: "Acesso IT",
      leg_acc_ot: "Acesso OT / Industrial",
      leg_ext: "Vizinho Externo / AP",
      leg_sw_alert: "Com Alerta / Err-Disabled",
      tier_0: "CAMADA 0 - FIREWALLS / GATEWAYS",
      tier_1: "CAMADA 1 - CORE",
      tier_2: "CAMADA 2 - DISTRIBUICAO (IT / OT)",
      tier_3: "CAMADA 3 - ACESSO (IT A ESQUERDA  |  OT INDUSTRIAL A DIREITA)",
      tier_4: "CAMADA 4 - ENDPOINTS / APs EXTERNOS",
      tier_5: "EQUIPAMENTOS SEM VIZINHOS CDP/LLDP",
      h2_matrix: "Matriz de Interligacoes (Switch <-> Porta <-> Vizinho <-> VLANs na Porta)",
      h2_devices: "Dispositivos Coletados",
      th_dev_a: "Equipamento A",
      th_port_a: "Porta A",
      th_dev_b: "Equipamento B",
      th_port_b: "Porta B",
      th_vlans_on_port: "VLANs nessa Porta",
      th_health: "Saude",
      ph_matrix: "Filtrar switch, firewall, porta (Gi1/0/1, Po1, port1), native VLAN ou lista de VLANs...",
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
      h3_neighbors: "Saida Bruta de Vizinhos (CDP / LLDP)",
      h3_routes: "Caminhos L3 / Tabela de Rotas (show ip route)",
      h3_stp: "Spanning Tree Root por VLAN (show spanning-tree root)",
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
      th_ports: "Portas de Acesso",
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
      empty_neighbors: "Nenhuma interligacao CDP/LLDP detectada.",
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
      title_prefix: "2D Network Map",
      meta_generated: "Generated on",
      meta_source: "Source",
      note_title: "For Copilot (3D Refinement):",
      note_p1: "this HTML already embeds the full 2D port-to-port + VLAN graph (JSON block #topo-data). Upload this HTML +",
      note_p2: "+ FortiGate outputs to Copilot to generate the final 3D plant diagram.",
      tab_overview: "2D Map & Interconnections",
      tab_topo: "Paths, Routes & STP",
      tab_vlans: "VLANs",
      tab_trunks: "Trunks & EtherChannel",
      tab_ports: "Ports",
      tab_errors: "Errors & Alerts",
      tab_logs: "Logs",
      tab_net: "IPs, ARP & Security",
      tab_hw: "Inventory & HW",
      tab_raw: "Raw Output (show)",
      kpi_switches: "Collected switches",
      kpi_links: "Port-to-port links",
      kpi_ports: "Connected ports",
      kpi_vlans: "Plant VLANs",
      kpi_trunks: "Trunk ports",
      kpi_routes: "L3 routes",
      kpi_errors: "Errors / Alerts",
      kpi_logs: "Log entries",
      btn_fit: "Fit",
      lbl_spread_x: "Horizontal Space (X):",
      lbl_spread_y: "Vertical Space (Y):",
      opt_all_vlans_map: "Highlight VLAN: All",
      opt_zone_all: "Zone: All (IT + OT)",
      opt_zone_core: "Firewall / Core Only",
      opt_zone_it: "IT Network Only (+ Core)",
      opt_zone_ot: "OT Network Only (+ Core)",
      chk_ports: "Ports",
      chk_vlans: "VLANs",
      btn_reset_pos: "Reset Positions",
      btn_hide_panel: "Hide Panel",
      btn_show_panel: "Show Panel",
      btn_fullscreen: "Fullscreen",
      thm_navy: "Theme: Dark Blue (NOC)",
      thm_oled: "Theme: Pitch Black (OLED)",
      thm_slate: "Theme: Dark Gray (Slate)",
      thm_cyber: "Theme: Industrial Dark (OT)",
      thm_light: "Theme: Clean Light",
      thm_sand: "Theme: Soft Warm Gray",
      tip_uplinks: "Interconnections (Port <-> Neighbor)",
      tip_local_ports: "Local / Access / Alert Ports",
      insp_default_title: "Device / Link Inspector",
      insp_default_hint: "Hover over any switch or cable to inspect data instantly, scroll the mouse wheel to zoom in/out, and drag the background to pan. Click to pin details or hide this right panel for a 100% full-screen (F11) view.",
      insp_connections: "Interconnections on this device",
      insp_no_links: "No CDP/LLDP links recorded.",
      insp_vlans_here: "VLANs on this link",
      insp_native: "Native VLAN",
      insp_mode: "Mode",
      insp_proto: "Protocol",
      leg_fw: "Firewall / Gateway",
      leg_core: "Core Switch",
      leg_dist_it: "IT Distribution",
      leg_dist_ot: "OT Distribution",
      leg_acc_it: "IT Access",
      leg_acc_ot: "OT / Industrial Access",
      leg_ext: "External Neighbor / AP",
      leg_sw_alert: "Alert / Err-Disabled",
      tier_0: "TIER 0 - FIREWALLS / GATEWAYS",
      tier_1: "TIER 1 - CORE",
      tier_2: "TIER 2 - DISTRIBUTION (IT / OT)",
      tier_3: "TIER 3 - ACCESS (IT LEFT  |  INDUSTRIAL OT RIGHT)",
      tier_4: "TIER 4 - EXTERNAL ENDPOINTS / APs",
      tier_5: "STANDALONE DEVICES (NO CDP/LLDP)",
      h2_matrix: "Interconnection Matrix (Switch <-> Port <-> Neighbor <-> Port VLANs)",
      h2_devices: "Collected Devices",
      th_dev_a: "Device A",
      th_port_a: "Port A",
      th_dev_b: "Device B",
      th_port_b: "Port B",
      th_vlans_on_port: "VLANs on Port",
      th_health: "Health",
      ph_matrix: "Filter switch, firewall, port (Gi1/0/1, Po1, port1), native VLAN, or VLAN list...",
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
      h3_neighbors: "Raw Discovered Neighbors (CDP / LLDP)",
      h3_routes: "L3 Paths / Routing Table (show ip route)",
      h3_stp: "Spanning Tree Root per VLAN (show spanning-tree root)",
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
      th_ports: "Access Ports",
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
      empty_neighbors: "No CDP/LLDP interconnections detected.",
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

  // ==================== MOTOR DO MAPA 2D INTERATIVO ====================
  var topoRaw = document.getElementById('topo-data');
  var topo = topoRaw ? JSON.parse(topoRaw.textContent) : { nodeW: 220, nodeH: 92, nodes: [], edges: [] };
  var NW = topo.nodeW || 220;
  var NH = topo.nodeH || 92;
  var MIN_GAP_X = 90;
  var MIN_GAP_Y = 120;

  var svg = document.getElementById('topo-svg');
  var viewport = document.getElementById('canvas-viewport');
  var inspTitle = document.getElementById('insp-title');
  var inspBody = document.getElementById('insp-body');

  var nodeById = {};
  topo.nodes.forEach(function (n) {
    n.baseX = n.x;
    n.baseY = n.y;
    nodeById[n.id] = n;
  });

  var zoom = 1.0;
  var spreadX = 1.0;
  var spreadY = 1.0;
  var canvasW = 1400;
  var canvasH = 800;
  var panelHidden = false;
  var isDraggingAny = false;
  var selectedNodeId = null;
  var selectedEdgeId = null;
  var tooltipEl = document.getElementById('map-tooltip');
  var workspaceEl = document.getElementById('map-workspace');
  var btnTogglePanel = document.getElementById('btn-toggle-panel');

  function svgEl(tag, attrs) {
    var el = document.createElementNS(SVG_NS, tag);
    if (attrs) {
      for (var k in attrs) { el.setAttribute(k, String(attrs[k])); }
    }
    return el;
  }

  function clearChildren(el) {
    while (el.firstChild) { el.removeChild(el.firstChild); }
  }

  function truncate(s, max) {
    if (!s) return '';
    return s.length > max ? s.substring(0, max - 1) + '…' : s;
  }

  // Resolvedor geometrico: NUNCA permite que dois switches/firewalls fiquem sobrepostos
  function enforceNoOverlap(pinnedId) {
    var activeNodes = topo.nodes.filter(function (n) { return !n._hiddenZone; });
    for (var iter = 0; iter < 18; iter++) {
      var moved = false;
      for (var i = 0; i < activeNodes.length; i++) {
        for (var j = i + 1; j < activeNodes.length; j++) {
          var a = activeNodes[i], b = activeNodes[j];
          var dx = (b.x + NW / 2) - (a.x + NW / 2);
          var dy = (b.y + NH / 2) - (a.y + NH / 2);
          var reqX = NW + MIN_GAP_X;
          var reqY = NH + MIN_GAP_Y;
          if (Math.abs(dx) < reqX && Math.abs(dy) < reqY) {
            var penX = reqX - Math.abs(dx);
            var penY = reqY - Math.abs(dy);
            if (penX <= penY * 1.35) {
              var signX = dx >= 0 ? 1 : -1;
              if (a.id === pinnedId) { b.x += signX * penX; }
              else if (b.id === pinnedId) { a.x -= signX * penX; }
              else { a.x -= signX * (penX / 2); b.x += signX * (penX / 2); }
            } else {
              var signY = dy >= 0 ? 1 : -1;
              if (a.id === pinnedId) { b.y += signY * penY; }
              else if (b.id === pinnedId) { a.y -= signY * penY; }
              else { a.y -= signY * (penY / 2); b.y += signY * (penY / 2); }
            }
            a.x = Math.max(30, Math.round(a.x));
            b.x = Math.max(30, Math.round(b.x));
            a.y = Math.max(35, Math.round(a.y));
            b.y = Math.max(35, Math.round(b.y));
            moved = true;
          }
        }
      }
      if (!moved) break;
    }
  }

  function applySpread() {
    var minX = Infinity, minY = Infinity;
    topo.nodes.forEach(function (n) {
      if (n.baseX < minX) minX = n.baseX;
      if (n.baseY < minY) minY = n.baseY;
    });
    if (!isFinite(minX)) { minX = 80; minY = 80; }
    topo.nodes.forEach(function (n) {
      n.x = Math.round(minX + (n.baseX - minX) * spreadX);
      n.y = Math.round(minY + (n.baseY - minY) * spreadY);
    });
    enforceNoOverlap(null);
  }

  function roleCss(n) {
    if (n.role === 'FIREWALL' || n.role === 'ROUTER') return 'node-role-fw';
    if (n.role === 'CORE') return 'node-role-core';
    if (n.role === 'DIST_IT') return 'node-role-dist-it';
    if (n.role === 'DIST_OT') return 'node-role-dist-ot';
    if (n.zone === 'OT') return 'node-role-ot';
    if (n.external) return 'node-role-ext';
    return 'node-role-it';
  }

  function roleTagText(n) {
    if (n.role === 'FIREWALL') return 'FIREWALL';
    if (n.role === 'ROUTER') return 'ROUTER';
    if (n.role === 'CORE') return 'CORE';
    if (n.role === 'DIST_IT') return 'DIST IT';
    if (n.role === 'DIST_OT') return 'DIST OT';
    if (n.role === 'ACC_OT') return 'OT IND';
    if (n.role === 'ACC_IT') return 'IT ACC';
    if (n.role === 'AP') return 'WIFI AP';
    if (n.role === 'ISOLATED') return 'NO CDP';
    return n.zone || 'EXT';
  }

  function makePill(textStr, cx, cy, cls) {
    var g = svgEl('g', { 'class': cls, transform: 'translate(' + Math.round(cx) + ',' + Math.round(cy) + ')' });
    var w = Math.max(40, Math.round(textStr.length * 6.5 + 14));
    var h = 19;
    var r = svgEl('rect', { x: -Math.round(w / 2), y: -Math.round(h / 2), width: w, height: h });
    var t = svgEl('text', { x: 0, y: 3.5, 'text-anchor': 'middle' });
    t.textContent = textStr;
    g.appendChild(r);
    g.appendChild(t);
    return { el: g, cx: cx, cy: cy, w: w, h: h };
  }

  // Ponto exato na curva de Bezier cubica
  function cubicBezierPt(p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y, t) {
    var mt = 1 - t;
    var x = mt*mt*mt*p0x + 3*mt*mt*t*p1x + 3*mt*t*t*p2x + t*t*t*p3x;
    var y = mt*mt*mt*p0y + 3*mt*mt*t*p1y + 3*mt*t*t*p2y + t*t*t*p3y;
    return { x: x, y: y };
  }

  // Evita que duas descricoes de portas ou VLANs fiquem sobrepostas
  function resolvePillOverlaps(pills) {
    for (var iter = 0; iter < 24; iter++) {
      var moved = false;
      for (var i = 0; i < pills.length; i++) {
        for (var j = i + 1; j < pills.length; j++) {
          var a = pills[i], b = pills[j];
          var reqX = (a.w + b.w) / 2 + 6;
          var reqY = (a.h + b.h) / 2 + 4;
          var dx = b.cx - a.cx;
          var dy = b.cy - a.cy;
          if (Math.abs(dx) < reqX && Math.abs(dy) < reqY) {
            var penX = reqX - Math.abs(dx);
            var penY = reqY - Math.abs(dy);
            if (penY <= penX * 1.15) {
              var sy = dy >= 0 ? 1 : -1;
              a.cy -= sy * (penY / 2);
              b.cy += sy * (penY / 2);
            } else {
              var sx = dx >= 0 ? 1 : -1;
              a.cx -= sx * (penX / 2);
              b.cx += sx * (penX / 2);
            }
            moved = true;
          }
        }
      }
      if (!moved) break;
    }
    pills.forEach(function (p) {
      p.el.setAttribute('transform', 'translate(' + Math.round(p.cx) + ',' + Math.round(p.cy) + ')');
    });
  }

  var gBands = svgEl('g');
  var gEdges = svgEl('g');
  var gNodes = svgEl('g');
  if (svg) {
    svg.appendChild(gBands);
    svg.appendChild(gEdges);
    svg.appendChild(gNodes);
  }

  var edgeDomMap = {};
  var nodeDomMap = {};

  function computeAnchorPair(a, b) {
    var ax = a.x + NW / 2, ay = a.y + NH / 2;
    var bx = b.x + NW / 2, by = b.y + NH / 2;
    if (Math.abs(by - ay) > 55) {
      if (by > ay) {
        return { x1: ax, y1: a.y + NH, x2: bx, y2: b.y, dir: 'V' };
      }
      return { x1: ax, y1: a.y, x2: bx, y2: b.y + NH, dir: 'V' };
    }
    if (bx >= ax) {
      return { x1: a.x + NW, y1: ay, x2: b.x, y2: by, dir: 'H' };
    }
    return { x1: a.x, y1: ay, x2: b.x + NW, y2: by, dir: 'H' };
  }

  function renderMap() {
    if (!svg) return;
    clearChildren(gBands);
    clearChildren(gEdges);
    clearChildren(gNodes);
    edgeDomMap = {};
    nodeDomMap = {};

    var zoneFilter = (document.getElementById('sel-map-zone').value || '');
    var vlanFilter = parseInt(document.getElementById('sel-map-vlan').value || '0', 10);
    var showPorts  = document.getElementById('chk-show-ports').checked;
    var showVlans  = document.getElementById('chk-show-vlans').checked;

    topo.nodes.forEach(function (n) {
      if (!zoneFilter) { n._hiddenZone = false; }
      else if (zoneFilter === 'CORE') { n._hiddenZone = (n.zone !== 'CORE'); }
      else if (zoneFilter === 'IT') { n._hiddenZone = (n.zone !== 'IT' && n.zone !== 'CORE'); }
      else if (zoneFilter === 'OT') { n._hiddenZone = (n.zone !== 'OT' && n.zone !== 'CORE'); }
    });

    var maxX = 1200, maxY = 720;
    var tierBounds = {};
    topo.nodes.forEach(function (n) {
      if (n._hiddenZone) return;
      if (n.x + NW + 100 > maxX) maxX = n.x + NW + 100;
      if (n.y + NH + 100 > maxY) maxY = n.y + NH + 100;
      var tk = n.tier;
      if (!tierBounds[tk]) { tierBounds[tk] = { minY: n.y, maxY: n.y + NH }; }
      else {
        if (n.y < tierBounds[tk].minY) tierBounds[tk].minY = n.y;
        if (n.y + NH > tierBounds[tk].maxY) tierBounds[tk].maxY = n.y + NH;
      }
    });

    canvasW = maxX;
    canvasH = maxY;
    svg.setAttribute('width', String(Math.round(canvasW * zoom)));
    svg.setAttribute('height', String(Math.round(canvasH * zoom)));
    svg.setAttribute('viewBox', '0 0 ' + canvasW + ' ' + canvasH);

    // Faixas horizontais discretas por camada (Tier)
    var dict = I18N[currentLang];
    Object.keys(tierBounds).forEach(function (tk) {
      var tb = tierBounds[tk];
      var lbl = dict['tier_' + tk] || '';
      var band = svgEl('rect', {
        'class': 'tier-band', x: 16, y: tb.minY - 24,
        width: maxX - 32, height: (tb.maxY - tb.minY) + 42, rx: 10
      });
      var txt = svgEl('text', { 'class': 'tier-title', x: 28, y: tb.minY - 9 });
      txt.textContent = lbl;
      gBands.appendChild(band);
      gBands.appendChild(txt);
    });

    // Pre-calcula lado de saida e distribui ancoras em leque (evita cabos e portas empilhados!)
    var visibleEdges = topo.edges.filter(function (e) {
      var a = nodeById[e.from], b = nodeById[e.to];
      return a && b && !a._hiddenZone && !b._hiddenZone;
    });
    var sideBuckets = {};
    function pushSide(nodeId, side, edgeId, peerCoord) {
      var k = nodeId + '|' + side;
      if (!sideBuckets[k]) sideBuckets[k] = [];
      sideBuckets[k].push({ edgeId: edgeId, peer: peerCoord });
    }
    var edgeSides = {};
    visibleEdges.forEach(function (e) {
      var a = nodeById[e.from], b = nodeById[e.to];
      var ax = a.x + NW / 2, ay = a.y + NH / 2;
      var bx = b.x + NW / 2, by = b.y + NH / 2;
      var sA, sB, pA, pB;
      if (Math.abs(by - ay) > 65) {
        if (by > ay) { sA = 'bottom'; sB = 'top'; } else { sA = 'top'; sB = 'bottom'; }
        pA = bx; pB = ax;
      } else {
        if (bx >= ax) { sA = 'right'; sB = 'left'; } else { sA = 'left'; sB = 'right'; }
        pA = by; pB = ay;
      }
      edgeSides[e.id] = { sA: sA, sB: sB, dir: (sA === 'top' || sA === 'bottom') ? 'V' : 'H' };
      pushSide(a.id, sA, e.id, pA);
      pushSide(b.id, sB, e.id, pB);
    });
    var anchorMap = {};
    Object.keys(sideBuckets).forEach(function (key) {
      var parts = key.split('|');
      var nd = nodeById[parts[0]];
      var side = parts[1];
      var arr = sideBuckets[key];
      arr.sort(function (u, v) { return u.peer - v.peer; });
      for (var k = 0; k < arr.length; k++) {
        var frac = (k + 1) / (arr.length + 1);
        var px, py;
        if (side === 'top')    { px = nd.x + 16 + (NW - 32) * frac; py = nd.y; }
        else if (side === 'bottom') { px = nd.x + 16 + (NW - 32) * frac; py = nd.y + NH; }
        else if (side === 'left')   { px = nd.x; py = nd.y + 18 + (NH - 36) * frac; }
        else                        { px = nd.x + NW; py = nd.y + 18 + (NH - 36) * frac; }
        anchorMap[arr[k].edgeId + '|' + nd.id] = { x: Math.round(px), y: Math.round(py) };
      }
    });

    // Desenha Conexoes (Curvas Bezier com ancoras em leque + Portas nas pontas + VLAN no meio)
    var idxCounter = 0;
    var allPills = [];
    visibleEdges.forEach(function (e) {
      var a = nodeById[e.from], b = nodeById[e.to];
      idxCounter++;

      var es = edgeSides[e.id];
      var p1 = anchorMap[e.id + '|' + a.id];
      var p2 = anchorMap[e.id + '|' + b.id];
      var c1x, c1y, c2x, c2y, dPath;
      if (es.dir === 'V') {
        var midY = (p1.y + p2.y) / 2;
        c1x = p1.x; c1y = midY; c2x = p2.x; c2y = midY;
      } else {
        var midX = (p1.x + p2.x) / 2;
        c1x = midX; c1y = p1.y; c2x = midX; c2y = p2.y;
      }
      dPath = 'M ' + p1.x + ' ' + p1.y + ' C ' + c1x + ' ' + c1y + ', ' + c2x + ' ' + c2y + ', ' + p2.x + ' ' + p2.y;

      var eg = svgEl('g', { 'class': 'edge-group', 'data-edge-id': e.id });
      var lineCls = 'edge-line';
      if (e.hasError) lineCls += ' edge-err';
      else if (a.role === 'FIREWALL' || b.role === 'FIREWALL') lineCls += ' edge-fw';
      else if (a.zone === 'OT' || b.zone === 'OT') lineCls += ' edge-ot';

      var hit = svgEl('path', { 'class': 'edge-hit', d: dPath });
      var path = svgEl('path', { 'class': lineCls, d: dPath });
      eg.appendChild(hit);
      eg.appendChild(path);

      if (showPorts) {
        if (e.portFrom) {
          var ptA = cubicBezierPt(p1.x, p1.y, c1x, c1y, c2x, c2y, p2.x, p2.y, 0.14);
          var pillA = makePill(truncate(e.portFrom, 18), ptA.x, ptA.y, 'port-pill');
          eg.appendChild(pillA.el);
          allPills.push(pillA);
        }
        if (e.portTo) {
          var ptB = cubicBezierPt(p1.x, p1.y, c1x, c1y, c2x, c2y, p2.x, p2.y, 0.86);
          var pillB = makePill(truncate(e.portTo, 18), ptB.x, ptB.y, 'port-pill');
          eg.appendChild(pillB.el);
          allPills.push(pillB);
        }
      }
      if (showVlans && e.vlanBadge) {
        var tMid = 0.38 + ((idxCounter % 3) * 0.12);
        var ptM = cubicBezierPt(p1.x, p1.y, c1x, c1y, c2x, c2y, p2.x, p2.y, tMid);
        var vCls = (a.zone === 'OT' || b.zone === 'OT') ? 'vlan-pill vlan-ot' : 'vlan-pill';
        var pillV = makePill(truncate(e.vlanBadge, 24), ptM.x, ptM.y, vCls);
        eg.appendChild(pillV.el);
        allPills.push(pillV);
      }

      eg.addEventListener('click', function (ev) {
        ev.stopPropagation();
        selectEdge(e.id);
      });
      eg.addEventListener('pointerenter', function (ev) {
        if (isDraggingAny) return;
        showEdgeTooltip(e, ev);
      });
      eg.addEventListener('pointermove', function (ev) {
        if (isDraggingAny) return;
        positionTooltip(ev);
      });
      eg.addEventListener('pointerleave', function () {
        hideTooltip();
      });

      gEdges.appendChild(eg);
      edgeDomMap[e.id] = { group: eg, data: e };
    });

    if (allPills.length > 0) {
      resolvePillOverlaps(allPills);
    }

    // Desenha Caixas dos Equipamentos
    topo.nodes.forEach(function (n) {
      if (n._hiddenZone) return;
      var cls = 'node-group ' + roleCss(n) + (n.alerts > 0 ? ' node-alert' : '');
      var ng = svgEl('g', { 'class': cls, transform: 'translate(' + n.x + ',' + n.y + ')', 'data-node-id': n.id });

      var box = svgEl('rect', { 'class': 'node-box', x: 0, y: 0, width: NW, height: NH });
      var head = svgEl('rect', { 'class': 'node-head', x: 2, y: 2, width: NW - 4, height: 22 });
      var roleTxt = svgEl('text', { 'class': 'node-badge-txt', x: 9, y: 16 });
      roleTxt.textContent = roleTagText(n);

      var ipTop = svgEl('text', { 'class': 'node-badge-txt', x: NW - 9, y: 16, 'text-anchor': 'end' });
      ipTop.textContent = n.ip && n.ip !== '?' ? n.ip : '';

      var title = svgEl('text', { 'class': 'node-title-txt', x: 10, y: 42 });
      title.textContent = truncate(n.label, 24);

      var sub = svgEl('text', { 'class': 'node-sub-txt', x: 10, y: 59 });
      sub.textContent = truncate(n.model || (n.external ? 'External Device' : 'Cisco Switch'), 27);

      var meta = svgEl('text', { 'class': 'node-meta-txt', x: 10, y: 78 });
      if (n.external) {
        meta.textContent = (n.vlanIds && n.vlanIds.length > 0) ? ('VLANs: ' + n.vlanIds.length) : 'CDP/LLDP Neighbor';
      } else {
        meta.textContent = n.portsUp + '/' + n.portsTot + ' up · ' + n.vlansCnt + ' VLANs · ' + n.trunksCnt + ' Trk' + (n.alerts > 0 ? (' · !' + n.alerts) : '');
      }

      ng.appendChild(box);
      ng.appendChild(head);
      ng.appendChild(roleTxt);
      ng.appendChild(ipTop);
      ng.appendChild(title);
      ng.appendChild(sub);
      ng.appendChild(meta);

      ng.addEventListener('pointerenter', function (ev) {
        if (isDraggingAny) return;
        showNodeTooltip(n, ev);
        // Destaca suavemente os cabos conectados ao passar o mouse (se nada estiver travado no clique)
        if (!selectedNodeId && !selectedEdgeId) {
          topo.edges.forEach(function (ed) {
            if ((ed.from === n.id || ed.to === n.id) && edgeDomMap[ed.id]) {
              edgeDomMap[ed.id].group.classList.add('hover-link');
            }
          });
        }
      });
      ng.addEventListener('pointermove', function (ev) {
        if (isDraggingAny) return;
        positionTooltip(ev);
      });
      ng.addEventListener('pointerleave', function () {
        hideTooltip();
        Object.keys(edgeDomMap).forEach(function (eid) {
          edgeDomMap[eid].group.classList.remove('hover-link');
        });
      });

      enableNodeDrag(ng, n);
      gNodes.appendChild(ng);
      nodeDomMap[n.id] = { group: ng, data: n };
    });

    updateHighlights(vlanFilter);
  }

  function updateHighlights(vlanFilter) {
    if (typeof vlanFilter !== 'number') {
      vlanFilter = parseInt(document.getElementById('sel-map-vlan').value || '0', 10);
    }
    var hasSelection = !!(selectedNodeId || selectedEdgeId);
    var connectedNodes = {};
    var connectedEdges = {};

    if (selectedNodeId) {
      connectedNodes[selectedNodeId] = true;
      topo.edges.forEach(function (e) {
        if (e.from === selectedNodeId || e.to === selectedNodeId) {
          connectedEdges[e.id] = true;
          connectedNodes[e.from] = true;
          connectedNodes[e.to] = true;
        }
      });
    } else if (selectedEdgeId && edgeDomMap[selectedEdgeId]) {
      var ed = edgeDomMap[selectedEdgeId].data;
      connectedEdges[ed.id] = true;
      connectedNodes[ed.from] = true;
      connectedNodes[ed.to] = true;
    }

    Object.keys(nodeDomMap).forEach(function (nid) {
      var nd = nodeDomMap[nid];
      var g = nd.group;
      var vlanMatch = vlanFilter > 0 && (nd.data.vlanIds || []).indexOf(vlanFilter) !== -1;
      g.classList.toggle('selected', nid === selectedNodeId);
      g.classList.toggle('vlan-hit', vlanMatch);
      var dim = false;
      if (hasSelection && !connectedNodes[nid]) dim = true;
      if (!hasSelection && vlanFilter > 0 && !vlanMatch) dim = true;
      g.classList.toggle('dimmed', dim);
    });

    Object.keys(edgeDomMap).forEach(function (eid) {
      var ed = edgeDomMap[eid];
      var g = ed.group;
      var vlanMatch = vlanFilter > 0 && (ed.data.vlanIds || []).indexOf(vlanFilter) !== -1;
      g.classList.toggle('selected', eid === selectedEdgeId);
      g.classList.toggle('vlan-hit', vlanMatch);
      var dim = false;
      if (hasSelection && !connectedEdges[eid]) dim = true;
      if (!hasSelection && vlanFilter > 0 && !vlanMatch) dim = true;
      g.classList.toggle('dimmed', dim);
    });
  }

  function addKv(parent, label, val) {
    var p = document.createElement('div');
    p.className = 'insp-kv';
    var sp = document.createElement('span');
    sp.textContent = label + ': ';
    var st = document.createElement('strong');
    st.textContent = val || '-';
    p.appendChild(sp);
    p.appendChild(st);
    parent.appendChild(p);
  }

  function selectNode(nodeId) {
    selectedNodeId = nodeId;
    selectedEdgeId = null;
    updateHighlights();
    var n = nodeById[nodeId];
    if (!n) return;
    var dict = I18N[currentLang];
    inspTitle.textContent = n.label + (n.ip && n.ip !== '?' ? (' (' + n.ip + ')') : '');
    clearChildren(inspBody);
    inspBody.className = '';

    addKv(inspBody, 'Role / Zone', roleTagText(n) + ' / ' + (n.zone || '-'));
    addKv(inspBody, 'Model', n.model || '-');
    if (!n.external) {
      addKv(inspBody, dict.lbl_ports, n.portsUp + '/' + n.portsTot + ' up (err-dis: ' + n.errDis + ')');
      addKv(inspBody, 'VLANs', (n.vlanIds && n.vlanIds.length) ? n.vlanIds.join(', ') : String(n.vlansCnt));
    }

    var h = document.createElement('h3');
    h.textContent = dict.insp_connections;
    inspBody.appendChild(h);

    var myEdges = topo.edges.filter(function (e) { return e.from === nodeId || e.to === nodeId; });
    if (myEdges.length === 0) {
      var emp = document.createElement('div');
      emp.className = 'insp-hint';
      emp.textContent = dict.insp_no_links;
      inspBody.appendChild(emp);
      return;
    }

    var ul = document.createElement('ul');
    ul.className = 'insp-links';
    myEdges.forEach(function (e) {
      e.links.forEach(function (lk) {
        var isFrom = (lk.from === nodeId);
        var myPort = isFrom ? lk.fromPort : lk.toPort;
        var myPo   = isFrom ? lk.fromPo : lk.toPo;
        var peer   = isFrom ? lk.to : lk.from;
        var pPort  = isFrom ? lk.toPort : lk.fromPort;
        var pPo    = isFrom ? lk.toPo : lk.fromPo;

        var li = document.createElement('li');
        var topLine = document.createElement('div');
        var b1 = document.createElement('strong');
        b1.textContent = myPort + (myPo ? (' [' + myPo + ']') : '') + '  <->  ' + peer + ' : ' + pPort + (pPo ? (' [' + pPo + ']') : '');
        topLine.appendChild(b1);
        li.appendChild(topLine);

        var vLine = document.createElement('div');
        vLine.style.marginTop = '4px';
        vLine.style.color = '#93c5fd';
        vLine.textContent = (lk.mode || 'LINK') +
          (lk.native ? (' | Native: ' + lk.native) : '') +
          (lk.vlans ? (' | VLANs: ' + lk.vlans) : '') +
          (lk.proto ? (' (' + lk.proto + ')') : '');
        li.appendChild(vLine);

        if (lk.errors) {
          var eLine = document.createElement('div');
          eLine.style.marginTop = '3px';
          eLine.style.color = '#ff7b72';
          eLine.textContent = '! ' + lk.errors;
          li.appendChild(eLine);
        }
        ul.appendChild(li);
      });
    });
    inspBody.appendChild(ul);
  }

  function selectEdge(edgeId) {
    selectedEdgeId = edgeId;
    selectedNodeId = null;
    updateHighlights();
    var entry = edgeDomMap[edgeId];
    if (!entry) return;
    var e = entry.data;
    var dict = I18N[currentLang];
    inspTitle.textContent = e.from + '  <->  ' + e.to;
    clearChildren(inspBody);
    inspBody.className = '';

    addKv(inspBody, e.from, e.portFrom || '-');
    addKv(inspBody, e.to, e.portTo || '-');
    addKv(inspBody, dict.insp_mode, e.mode || '-');
    addKv(inspBody, dict.insp_native, e.native || '-');
    addKv(inspBody, dict.insp_vlans_here, e.vlans || '-');
    addKv(inspBody, dict.insp_proto, e.proto || '-');

    var ul = document.createElement('ul');
    ul.className = 'insp-links';
    e.links.forEach(function (lk) {
      var li = document.createElement('li');
      li.textContent = lk.from + ':' + lk.fromPort + (lk.fromPo ? ('(' + lk.fromPo + ')') : '') +
        ' <-> ' + lk.to + ':' + lk.toPort + (lk.toPo ? ('(' + lk.toPo + ')') : '') +
        (lk.speed ? (' | Speed: ' + lk.speed) : '') +
        (lk.errors ? (' | ! ' + lk.errors) : '');
      ul.appendChild(li);
    });
    inspBody.appendChild(ul);
  }

  function resetInspector() {
    selectedNodeId = null;
    selectedEdgeId = null;
    updateHighlights();
    var dict = I18N[currentLang];
    inspTitle.textContent = dict.insp_default_title;
    clearChildren(inspBody);
    inspBody.className = 'insp-hint';
    inspBody.textContent = dict.insp_default_hint;
  }

  // ==================== TOOLTIP FLUTUANTE (MOUSE-OVER) ====================
  function positionTooltip(ev) {
    if (!tooltipEl || tooltipEl.hidden) return;
    var pad = 16;
    var tw = tooltipEl.offsetWidth || 720;
    var th = tooltipEl.offsetHeight || 420;
    var vw = window.innerWidth;
    var vh = window.innerHeight;
    var x = ev.clientX + pad;
    var y = ev.clientY + pad;
    if (x + tw + 12 > vw) { x = Math.max(8, ev.clientX - tw - pad); }
    if (y + th + 12 > vh) { y = Math.max(8, vh - th - 12); }
    tooltipEl.style.left = x + 'px';
    tooltipEl.style.top = y + 'px';
  }

  function hideTooltip() {
    if (tooltipEl) tooltipEl.hidden = true;
  }

  function addTipCell(grid, k, v) {
    if (!v || v === '-') return;
    var d = document.createElement('div');
    var s = document.createElement('span');
    s.textContent = k + ': ';
    var b = document.createElement('strong');
    b.textContent = v;
    d.appendChild(s);
    d.appendChild(b);
    grid.appendChild(d);
  }

  function showNodeTooltip(n, ev) {
    if (!tooltipEl) return;
    var dict = I18N[currentLang];
    clearChildren(tooltipEl);

    var head = document.createElement('div');
    head.className = 'tip-head';
    var ttl = document.createElement('div');
    ttl.className = 'tip-title';
    ttl.textContent = '[' + roleTagText(n) + '] ' + n.label;
    var ipSpan = document.createElement('div');
    ipSpan.className = 'tip-ip';
    ipSpan.textContent = (n.ip && n.ip !== '?') ? n.ip : '';
    head.appendChild(ttl);
    head.appendChild(ipSpan);
    tooltipEl.appendChild(head);

    var grid = document.createElement('div');
    grid.className = 'tip-grid';
    addTipCell(grid, 'Model', n.model);
    addTipCell(grid, 'Serial', n.serial);
    if (!n.external) {
      addTipCell(grid, dict.lbl_ports, n.portsUp + '/' + n.portsTot + ' up' + (n.errDis > 0 ? (' (!' + n.errDis + ' err-dis)') : ''));
      addTipCell(grid, 'VLANs / Trunks', n.vlansCnt + ' / ' + n.trunksCnt);
      addTipCell(grid, 'Uptime', truncate(n.uptime, 24));
      addTipCell(grid, 'CPU / Mem', ((n.cpu || '-') + ' | ' + (n.mem || '-')));
    } else if (n.vlanIds && n.vlanIds.length) {
      addTipCell(grid, 'VLANs', n.vlanIds.join(', '));
    }
    tooltipEl.appendChild(grid);

    // 1) Portas de Interligacao (Vizinhos CDP/LLDP + VLANs na porta)
    var myEdges = topo.edges.filter(function (e) { return e.from === n.id || e.to === n.id; });
    if (myEdges.length > 0) {
      var st1 = document.createElement('div');
      st1.className = 'tip-sec-title';
      st1.textContent = dict.tip_uplinks + ' (' + myEdges.length + ')';
      tooltipEl.appendChild(st1);

      var ul1 = document.createElement('ul');
      ul1.className = 'tip-list';
      myEdges.slice(0, 8).forEach(function (e) {
        e.links.forEach(function (lk) {
          var isFrom = (lk.from === n.id);
          var myP = isFrom ? lk.fromPort : lk.toPort;
          var myPo = isFrom ? lk.fromPo : lk.toPo;
          var peer = isFrom ? lk.to : lk.from;
          var pP = isFrom ? lk.toPort : lk.fromPort;
          var li = document.createElement('li');
          var txt = myP + (myPo ? ('[' + myPo + ']') : '') + ' <-> ' + peer + ':' + pP +
            ' | ' + (lk.mode || 'LINK') +
            (lk.native ? (' N:' + lk.native) : '') +
            (lk.vlans ? (' V:' + truncate(lk.vlans, 26)) : '');
          li.textContent = txt;
          if (lk.errors) {
            var er = document.createElement('div');
            er.className = 'tip-err';
            er.textContent = '! ' + lk.errors;
            li.appendChild(er);
          }
          ul1.appendChild(li);
        });
      });
      tooltipEl.appendChild(ul1);
    }

    // 2) Portas Locais / Acesso / Err-Disabled
    if (n.ports && n.ports.length > 0) {
      var st2 = document.createElement('div');
      st2.className = 'tip-sec-title';
      st2.textContent = dict.tip_local_ports;
      tooltipEl.appendChild(st2);

      var ul2 = document.createElement('ul');
      ul2.className = 'tip-list';
      n.ports.slice(0, 6).forEach(function (pt) {
        var li = document.createElement('li');
        var isBad = (pt.status === 'err-disabled' || pt.status === 'faulty' || pt.err);
        if (isBad) li.className = 'tip-err';
        li.textContent = pt.port + ' [' + pt.status + ' | VLAN ' + pt.vlan + '] ' +
          truncate(pt.desc || '', 26) + (pt.err ? (' (! ' + pt.err + ')') : '');
        ul2.appendChild(li);
      });
      tooltipEl.appendChild(ul2);
    }

    tooltipEl.hidden = false;
    positionTooltip(ev);
  }

  function showEdgeTooltip(e, ev) {
    if (!tooltipEl) return;
    var dict = I18N[currentLang];
    clearChildren(tooltipEl);

    var head = document.createElement('div');
    head.className = 'tip-head';
    var ttl = document.createElement('div');
    ttl.className = 'tip-title';
    ttl.textContent = e.from + '  <->  ' + e.to;
    head.appendChild(ttl);
    tooltipEl.appendChild(head);

    var grid = document.createElement('div');
    grid.className = 'tip-grid';
    addTipCell(grid, e.from, e.portFrom);
    addTipCell(grid, e.to, e.portTo);
    addTipCell(grid, dict.insp_mode, e.mode);
    addTipCell(grid, dict.insp_native, e.native);
    addTipCell(grid, dict.insp_proto, e.proto);
    addTipCell(grid, 'Speed', e.speed);
    tooltipEl.appendChild(grid);

    if (e.vlans) {
      var vSec = document.createElement('div');
      vSec.className = 'tip-sec-title';
      vSec.textContent = dict.insp_vlans_here + ': ' + e.vlans;
      tooltipEl.appendChild(vSec);
    }

    e.links.forEach(function (lk) {
      if (lk.errors) {
        var er = document.createElement('div');
        er.className = 'tip-err';
        er.textContent = '! ' + lk.from + ':' + lk.fromPort + ' -> ' + lk.errors;
        tooltipEl.appendChild(er);
      }
    });

    tooltipEl.hidden = false;
    positionTooltip(ev);
  }

  // Drag & drop individual de cada switch/firewall com anti-sobreposicao automatica
  function enableNodeDrag(ng, n) {
    var dragging = false, moved = false, startX = 0, startY = 0, origX = 0, origY = 0;
    ng.addEventListener('pointerdown', function (ev) {
      if (ev.button !== 0) return;
      ev.stopPropagation();
      dragging = true;
      isDraggingAny = true;
      hideTooltip();
      moved = false;
      startX = ev.clientX;
      startY = ev.clientY;
      origX = n.x;
      origY = n.y;
      ng.setPointerCapture(ev.pointerId);
    });
    ng.addEventListener('pointermove', function (ev) {
      if (!dragging) return;
      var dx = (ev.clientX - startX) / zoom;
      var dy = (ev.clientY - startY) / zoom;
      if (Math.abs(dx) > 3 || Math.abs(dy) > 3) moved = true;
      if (moved) {
        n.x = Math.max(25, Math.round(origX + dx));
        n.y = Math.max(35, Math.round(origY + dy));
        ng.setAttribute('transform', 'translate(' + n.x + ',' + n.y + ')');
      }
    });
    ng.addEventListener('pointerup', function (ev) {
      if (!dragging) return;
      dragging = false;
      isDraggingAny = false;
      try { ng.releasePointerCapture(ev.pointerId); } catch (err) {}
      if (moved) {
        enforceNoOverlap(n.id);
        renderMap();
        selectNode(n.id);
      } else {
        selectNode(n.id);
      }
    });
  }

  // Pan do fundo do mapa + Zoom suave com Scroll do Mouse centrado no cursor!
  if (viewport) {
    var isPan = false, panSX = 0, panSY = 0, panSL = 0, panST = 0, panMoved = false;
    viewport.addEventListener('pointerdown', function (ev) {
      if (ev.target.closest('.node-group') || ev.target.closest('.edge-group')) return;
      isPan = true; panMoved = false; isDraggingAny = true; hideTooltip();
      panSX = ev.clientX; panSY = ev.clientY;
      panSL = viewport.scrollLeft; panST = viewport.scrollTop;
      viewport.classList.add('panning');
    });
    window.addEventListener('pointermove', function (ev) {
      if (!isPan) return;
      var dx = ev.clientX - panSX, dy = ev.clientY - panSY;
      if (Math.abs(dx) > 3 || Math.abs(dy) > 3) panMoved = true;
      viewport.scrollLeft = panSL - dx;
      viewport.scrollTop = panST - dy;
    });
    window.addEventListener('pointerup', function () {
      if (!isPan) return;
      isPan = false; isDraggingAny = false;
      viewport.classList.remove('panning');
      if (!panMoved) resetInspector();
    });

    // Zoom In / Zoom Out com a roda do mouse (scroll) ancorado na posicao do cursor (60fps, sem recriar DOM)
    viewport.addEventListener('wheel', function (ev) {
      ev.preventDefault();
      hideTooltip();
      var rect = viewport.getBoundingClientRect();
      var mx = ev.clientX - rect.left;
      var my = ev.clientY - rect.top;
      var wx = (viewport.scrollLeft + mx) / zoom;
      var wy = (viewport.scrollTop + my) / zoom;
      var factor = ev.deltaY < 0 ? 1.13 : (1 / 1.13);
      setZoom(zoom * factor, true);
      viewport.scrollLeft = Math.round(wx * zoom - mx);
      viewport.scrollTop  = Math.round(wy * zoom - my);
    }, { passive: false });
  }

  function setZoom(z, skipRender) {
    zoom = Math.max(0.25, Math.min(2.8, Math.round(z * 100) / 100));
    document.getElementById('zoom-lbl').textContent = Math.round(zoom * 100) + '%';
    if (svg) {
      svg.setAttribute('width', String(Math.round(canvasW * zoom)));
      svg.setAttribute('height', String(Math.round(canvasH * zoom)));
    }
    if (!skipRender && !svg.getAttribute('viewBox')) {
      renderMap();
    }
  }

  // Ocultar / Mostrar Painel Lateral Direito
  function updatePanelToggleText() {
    if (!btnTogglePanel) return;
    var dict = I18N[currentLang];
    btnTogglePanel.textContent = panelHidden ? dict.btn_show_panel : dict.btn_hide_panel;
    btnTogglePanel.classList.toggle('active-toggle', panelHidden);
  }
  function setPanelHidden(hide) {
    panelHidden = !!hide;
    if (workspaceEl) workspaceEl.classList.toggle('hide-panel', panelHidden);
    updatePanelToggleText();
  }
  if (btnTogglePanel) {
    btnTogglePanel.addEventListener('click', function () { setPanelHidden(!panelHidden); });
  }
  var btnClosePanel = document.getElementById('btn-close-panel');
  if (btnClosePanel) {
    btnClosePanel.addEventListener('click', function () { setPanelHidden(true); });
  }

  // Seletor de 6 Temas sincronizado (cabecalho + barra do mapa)
  var themePickers = document.querySelectorAll('[data-theme-picker]');
  function setTheme(thm) {
    document.documentElement.setAttribute('data-theme', thm);
    themePickers.forEach(function (sel) { sel.value = thm; });
  }
  themePickers.forEach(function (sel) {
    sel.addEventListener('change', function (ev) { setTheme(ev.target.value); });
  });

  document.getElementById('btn-zoom-in').addEventListener('click', function () { setZoom(zoom * 1.18, true); });
  document.getElementById('btn-zoom-out').addEventListener('click', function () { setZoom(zoom / 1.18, true); });
  document.getElementById('btn-zoom-fit').addEventListener('click', function () {
    var vw = Math.max(400, viewport.clientWidth - 24);
    setZoom(Math.min(1.15, vw / Math.max(400, canvasW)), true);
    viewport.scrollLeft = 0; viewport.scrollTop = 0;
  });

  document.getElementById('rng-spread-x').addEventListener('input', function (ev) {
    spreadX = parseInt(ev.target.value, 10) / 100.0;
    applySpread();
    renderMap();
  });
  document.getElementById('rng-spread-y').addEventListener('input', function (ev) {
    spreadY = parseInt(ev.target.value, 10) / 100.0;
    applySpread();
    renderMap();
  });
  document.getElementById('sel-map-vlan').addEventListener('change', function () { updateHighlights(); });
  document.getElementById('sel-map-zone').addEventListener('change', function () { renderMap(); });
  document.getElementById('chk-show-ports').addEventListener('change', function () { renderMap(); });
  document.getElementById('chk-show-vlans').addEventListener('change', function () { renderMap(); });
  document.getElementById('btn-reset-layout').addEventListener('click', function () {
    spreadX = 1.0; spreadY = 1.0;
    document.getElementById('rng-spread-x').value = '100';
    document.getElementById('rng-spread-y').value = '100';
    document.getElementById('sel-map-vlan').value = '';
    document.getElementById('sel-map-zone').value = '';
    applySpread();
    resetInspector();
    renderMap();
  });
  document.getElementById('btn-fullscreen').addEventListener('click', function () {
    var shell = document.getElementById('map-shell');
    if (document.fullscreenElement === shell) {
      document.exitFullscreen();
    } else if (shell.classList.contains('fullscreen')) {
      shell.classList.remove('fullscreen');
    } else if (shell.requestFullscreen) {
      shell.requestFullscreen().catch(function () { shell.classList.toggle('fullscreen'); });
    } else {
      shell.classList.toggle('fullscreen');
    }
  });

  // ==================== IDIOMA PT-BR / EN & ABAS ====================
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

    if (selectedNodeId) selectNode(selectedNodeId);
    else if (selectedEdgeId) selectEdge(selectedEdgeId);
    else resetInspector();
    updatePanelToggleText();
    renderMap();
  }

  document.querySelectorAll('[data-set-lang]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      applyLang(btn.getAttribute('data-set-lang'));
    });
  });

  var tabBtns = document.querySelectorAll('.tab-btn');
  var tabPanes = document.querySelectorAll('.tab-pane');
  tabBtns.forEach(function (btn) {
    btn.addEventListener('click', function () {
      var target = btn.getAttribute('data-tab');
      tabBtns.forEach(function (b) { b.classList.toggle('active', b === btn); });
      tabPanes.forEach(function (p) { p.classList.toggle('active', p.id === target); });
    });
  });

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
        if (fk === 'switch') {
          var swMatch = (item.getAttribute('data-switch') === filters[fk]) || (item.getAttribute('data-peer') === filters[fk]);
          if (!swMatch) { ok = false; break; }
        } else if (item.getAttribute('data-' + fk) !== filters[fk]) {
          ok = false; break;
        }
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

  enforceNoOverlap(null);
  applyLang(currentLang);
  // Ajusta o zoom inicial automaticamente se o diagrama for muito largo, preservando scroll lateral
  if (viewport && svg) {
    var vbInit = (svg.getAttribute('viewBox') || '0 0 1400 800').split(' ');
    var wInit = parseFloat(vbInit[2]) || 1400;
    if (wInit > viewport.clientWidth * 1.8) {
      setZoom(0.75);
    }
  }
})();
</script>
</body>
</html>
"@

Set-Content -LiteralPath $ArquivoHtml -Value $html -Encoding UTF8

Write-Host "HTML gerado: $ArquivoHtml" -ForegroundColor Green
Write-Host ("Resumo: {0} switch(es) | {1} interligacao(oes) | {2} porta(s) | {3} VLAN(s) | {4} trunk(s) | {5} erro(s)/alerta(s) | {6} log(s)" -f `
    $dispositivos.Count, $physLinksMap.Count, $allPorts.Count, $vlanResumoMap.Count, $allTrunks.Count, $allErrors.Count, $allLogs.Count)
