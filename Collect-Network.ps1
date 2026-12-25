<#
================================================================================
 COLLECT-NETWORK.PS1 - ORCHESTRATOR (ALL SITES, 1 LOGIN, 4 IN PARALLEL)
================================================================================
 Flow:
  1. Reads every subfolder of .\sites\ containing a config.ps1 file
  2. Asks for user (or uses $SshUserPadrao) and SSH password ONCE
  3. For each site:
       a) STEP 1 - ping + SSH login test on each IP in the range (parallel)
       b) STEP 2 - collects 'show' commands on each switch (4 at a time)
       c) Generates Inventory_<PLANTA>.txt and NetworkMap_<PLANTA>.html
          inside the site folder

 Security guarantees:
  - Read-only on switches: only 'exit' and 'show ...' validated by allowlist
  - Nothing is installed; uses only ssh.exe (and csc.exe, if needed) with
    verified Microsoft signature
  - Does not touch ~/.ssh/known_hosts, does not use the user's private keys,
    does not change global Windows environment variables and writes only
    inside .\sites\
  - Password stays only in memory during execution (wiped in finally)
  - Activity remains visible in switch logs and EDR/SIEM (authorized use)
================================================================================
#>

$ErrorActionPreference = "Stop"
$PastaRaiz       = $PSScriptRoot
$PastaSites      = Join-Path $PastaRaiz "sites"
$SshUserPadrao   = ""    # OPCIONAL: pre-defina o usuario aqui para digitar so a senha
$Paralelismo     = 4     # switches simultaneos na coleta (e no scan SSH)
$TimeoutCmd      = 30    # segundos por comando 'show'
$TimeoutConexao  = 10    # segundos para abrir a sessao SSH
$MaxMinPorSwitch = 20    # timeout maximo por dispositivo na coleta (min)
$MaxIpsPorFilial = 1024  # trava de seguranca contra ranges acidentalmente gigantes

# -------------------- COMANDOS COLETADOS (SOMENTE SHOW) -----------------------
$ComandosPadrao = @(
    "show version", "show inventory", "show boot", "show license all", "show redundancy",
    "show vlan brief", "show vlan", "show interfaces status",
    "show ip interface brief", "show ip route", "show ip arp", "show spanning-tree root",
    "show interfaces description", "show interfaces trunk", "show interfaces switchport",
    "show etherchannel summary", "show lacp neighbor", "show port-channel summary",
    "show spanning-tree summary", "show spanning-tree detail",
    "show spanning-tree inconsistentports", "show spanning-tree mst configuration",
    "show cdp neighbors detail", "show cdp traffic",
    "show lldp neighbors detail", "show lldp traffic",
    "show logging", "show logging last 200",
    "show environment", "show environment temperature",
    "show memory statistics", "show processes cpu sorted", "show processes memory sorted",
    "show interfaces counters errors", "show interfaces counters protocol",
    "show platform", "show diagnostic result",
    "show ip access-lists", "show port-security", "show dot1x summary",
    "show aaa sessions", "show ip ssh", "show crypto pki certificates",
    "show mls qos interface", "show policy-map interface",
    "show class-map", "show policy-map"
)

# ------------------------------ FUNCOES --------------------------------------

# Executa scriptblock em paralelo (runspace pool), preservando a ordem.
function Invoke-EmParalelo {
    param(
        [array]$Itens,
        [int]$PoolSize,
        [scriptblock]$ScriptBlock,
        [array]$ArgsExtras = @(),
        [int]$MaxSegundosPorItem = 1200
    )
    if (-not $Itens -or $Itens.Count -eq 0) { return @() }
    if ($PoolSize -lt 1) { $PoolSize = 1 }
    if ($PoolSize -gt 16) { $PoolSize = 16 }

    $pool = [runspacefactory]::CreateRunspacePool(1, $PoolSize)
    $pool.Open()
    $running = @()

    try {
        foreach ($item in $Itens) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($ScriptBlock)
            [void]$ps.AddArgument($item)
            foreach ($a in $ArgsExtras) { [void]$ps.AddArgument($a) }
            $running += [pscustomobject]@{ Pipe = $ps; Handle = $ps.BeginInvoke(); Item = $item }
        }

        $deadlines = @{}
        foreach ($r in $running) { $deadlines[$r.Pipe] = (Get-Date).AddSeconds($MaxSegundosPorItem) }
        do {
            $pendentes = $false
            foreach ($r in $running) {
                if ($r.Pipe.InvocationStateInfo.State -eq 'Running' -and (Get-Date) -gt $deadlines[$r.Pipe]) {
                    Write-Warning "Timeout de ${MaxSegundosPorItem}s em '$($r.Item)' - interrompendo."
                    try { $r.Pipe.Stop() } catch {}
                }
                if ($r.Pipe.InvocationStateInfo.State -eq 'Running') { $pendentes = $true }
            }
            if ($pendentes) { Start-Sleep -Milliseconds 500 }
        } while ($pendentes)

        $resultados = foreach ($r in $running) {
            try {
                $saida = $r.Pipe.EndInvoke($r.Handle)
                foreach ($s in @($saida)) { if ($null -ne $s) { $s } }
            } catch {
                Write-Warning "Runspace falhou para '$($r.Item)': $($_.Exception.Message)"
                [pscustomobject]@{
                    Ip=$r.Item; Ping="ERRO"; SshOk=$false; SshDetalhe="runspace error"
                    Ok=$false; Bloco=""; Erro=$_.Exception.Message; FalhasCmd=0
                }
            } finally {
                $r.Pipe.Dispose()
            }
        }
        return $resultados
    } finally {
        $pool.Close()
        $pool.Dispose()
    }
}

# Scriptblock por runspace: ping + teste de login SSH (comando 'exit')
$ScriptScan = {
    param($Ip, $User, $Pass, $Port, $SshTimeout, $Lib, $AskPassExe, $SshExe, $KnownHostsPath)
    . (Join-Path $Lib 'SshHelper.ps1')

    if (-not (Test-ValidIpv4 $Ip)) {
        return [pscustomobject]@{ Ip=$Ip; Ping="ERRO"; SshOk=$false; SshDetalhe="IPv4 invalido" }
    }

    $ping = $false
    try { $ping = [bool](Test-Connection -ComputerName $Ip -Count 1 -Quiet -ErrorAction Stop) }
    catch { $ping = [bool](ping -n 1 -w 500 $Ip | Select-String "TTL=") }
    if (-not $ping) {
        return [pscustomobject]@{ Ip=$Ip; Ping="FAIL"; SshOk=$false; SshDetalhe="sem resposta ICMP" }
    }
    try {
        $r = Invoke-SshCommand -Ip $Ip -User $User -Pass $Pass -Port $Port `
             -Command 'exit' -TimeoutSec $SshTimeout -AskPassExe $AskPassExe `
             -SshExe $SshExe -KnownHostsPath $KnownHostsPath
        if ($r.ExitCode -eq 0) {
            return [pscustomobject]@{ Ip=$Ip; Ping="OK"; SshOk=$true; SshDetalhe="login OK" }
        }
        return [pscustomobject]@{ Ip=$Ip; Ping="OK"; SshOk=$false; SshDetalhe="ssh exit $($r.ExitCode): $($r.Output.Trim())" }
    } catch {
        return [pscustomobject]@{ Ip=$Ip; Ping="OK"; SshOk=$false; SshDetalhe=$_.Exception.Message }
    }
}

# Scriptblock por runspace: coleta todos os 'show' de 1 switch
$ScriptColeta = {
    param($Ip, $User, $Pass, $Port, $Comandos, $TimeoutCmd, $Lib, $AskPassExe, $SshExe, $KnownHostsPath)
    . (Join-Path $Lib 'SshHelper.ps1')

    $bloco = ""
    $falhasCmd = 0
    foreach ($cmd in $Comandos) {
        if (-not (Test-ReadOnlyCommand $cmd)) {
            $bloco += "`n### $cmd`n[BLOQUEADO pela politica read-only]`n"
            $falhasCmd++
            continue
        }
        try {
            $r = Invoke-SshCommand -Ip $Ip -User $User -Pass $Pass -Port $Port `
                 -Command $cmd -TimeoutSec $TimeoutCmd -AskPassExe $AskPassExe `
                 -SshExe $SshExe -KnownHostsPath $KnownHostsPath
            $bloco += "`n### $cmd`n" + $r.Output
            if ($r.TimedOut) { $bloco += "`n[ERRO: timeout de ${TimeoutCmd}s]`n"; $falhasCmd++ }
        } catch {
            $bloco += "`n### $cmd`n[ERRO ao executar: $($_.Exception.Message)]`n"
            $falhasCmd++
        }
    }
    return [pscustomobject]@{ Ip=$Ip; Ok=$true; Bloco=$bloco; Erro=""; FalhasCmd=$falhasCmd }
}

# ------------------------------ PRE-REQUISITOS --------------------------------

$SshHelper = Join-Path $PastaRaiz 'SshHelper.ps1'
$AskPassCs = Join-Path $PastaRaiz 'AskPass.cs'
if (-not (Test-Path -LiteralPath $SshHelper) -or -not (Test-Path -LiteralPath $AskPassCs)) {
    Write-Host "ERRO: SshHelper.ps1 e AskPass.cs sao obrigatorios na raiz do projeto." -ForegroundColor Red
    exit 1
}
. $SshHelper
$SshExe     = Get-SshExePath
$AskPassExe = Initialize-AskPass -WorkDir $PastaRaiz
Write-Host "ssh.exe : $SshExe (assinatura Microsoft OK)"
Write-Host "askpass : $AskPassExe"

if (-not (Test-Path -LiteralPath $PastaSites)) {
    Write-Host "ERRO: pasta '$PastaSites' nao encontrada." -ForegroundColor Red
    Write-Host "Crie-a e coloque uma subpasta por filial, cada uma com um config.ps1" -ForegroundColor Yellow
    exit 1
}

$filiais = @(Get-ChildItem -LiteralPath $PastaSites -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "config.ps1") })

if ($filiais.Count -eq 0) {
    Write-Host "ERRO: nenhuma filial com config.ps1 encontrada em $PastaSites" -ForegroundColor Red
    exit 1
}

# ------------------------------ LOGIN (1x) ------------------------------------

Write-Host ""
Write-Host "=== COLETOR DE REDE - $($filiais.Count) filial(is) ===" -ForegroundColor Cyan
Write-Host "Filiais: $(($filiais | ForEach-Object { $_.Name }) -join ', ')"
Write-Host "Paralelismo: $Paralelismo switches simultaneos"
Write-Host "Modo: SOMENTE LEITURA (apenas comandos 'show')"
Write-Host ""

$SshUser = if ($SshUserPadrao) { $SshUserPadrao } else { Read-Host "Usuario SSH" }
if (-not (Test-ValidSshUser $SshUser)) {
    Write-Host "ERRO: usuario SSH invalido." -ForegroundColor Red
    exit 1
}

$secPass = Read-Host "Senha SSH de '$SshUser'" -AsSecureString
$SshPass = $null
$BSTR = [IntPtr]::Zero

try {
    $BSTR = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
    $SshPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    $BSTR = [IntPtr]::Zero

    # ------------------------------ LOOP DAS FILIAIS --------------------------
    foreach ($filial in $filiais) {
        $Planta   = $null; $IpInicio = $null; $IpFim = $null; $SshPort = 22
        $Comandos = $null; $IpsColetar = $null
        . (Join-Path $filial.FullName "config.ps1")

        if (-not $Planta -or -not $IpInicio -or -not $IpFim) {
            Write-Host "AVISO: $($filial.Name) - config.ps1 incompleto, pulando." -ForegroundColor Yellow
            continue
        }
        $PlantaFile = ConvertTo-SafeFileName $Planta
        if (-not $Comandos) { $Comandos = $ComandosPadrao }

        # Valida lista de comandos antes de conectar em qualquer switch
        $comandosInvalidos = @($Comandos | Where-Object { -not (Test-ReadOnlyCommand $_) })
        if ($comandosInvalidos.Count -gt 0) {
            Write-Host "AVISO: comandos bloqueados pela politica read-only em $($filial.Name):" -ForegroundColor Yellow
            $comandosInvalidos | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
            $Comandos = @($Comandos | Where-Object { Test-ReadOnlyCommand $_ })
        }
        if ($Comandos.Count -eq 0) {
            Write-Host "AVISO: $($filial.Name) - nenhum comando read-only valido, pulando." -ForegroundColor Yellow
            continue
        }

        Write-Host ""
        Write-Host "############################################" -ForegroundColor Magenta
        Write-Host "# FILIAL: $($filial.Name)  (Planta: $Planta)" -ForegroundColor Magenta
        Write-Host "############################################" -ForegroundColor Magenta

        $ips = ConvertFrom-IpRange -Inicio $IpInicio -Fim $IpFim -MaxIps $MaxIpsPorFilial
        $knownHosts = Join-Path $filial.FullName "known_hosts"
        Write-Host "Range: $IpInicio -> $IpFim ($($ips.Count) IPs) | Porta SSH: $SshPort"
        Write-Host "known_hosts local: $knownHosts"

        # ---------------- ETAPA 1: SCAN (paralelo) ----------------
        Write-Host "`n[ETAPA 1] Testando ping + login SSH ($Paralelismo por vez)..." -ForegroundColor Cyan
        $scanArgs = @($SshUser, $SshPass, $SshPort, $TimeoutConexao, $PastaRaiz, $AskPassExe, $SshExe, $knownHosts)
        $scan = @(Invoke-EmParalelo -Itens $ips -PoolSize $Paralelismo `
            -ScriptBlock $ScriptScan -ArgsExtras $scanArgs -MaxSegundosPorItem 120)

        $csvPath = Join-Path $filial.FullName "Switches_Alive_$PlantaFile.csv"
        $scan | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding UTF8

        $vivos = @($scan | Where-Object { $_.Ping -eq "OK" })
        $sshOk = @($scan | Where-Object { $_.SshOk -eq $true })
        Write-Host "  IPs testados: $($ips.Count) | ping OK: $($vivos.Count) | SSH OK: $($sshOk.Count)"

        if ($sshOk.Count -eq 0) {
            Write-Host "  Nenhum switch com SSH OK nesta filial. Pulando coleta." -ForegroundColor Red
            continue
        }

        # ---------------- ETAPA 2: COLETA (4 por vez) ----------------
        $alvos = @($sshOk | ForEach-Object { $_.Ip })
        if ($IpsColetar) { $alvos = @($alvos | Where-Object { $IpsColetar -contains $_ }) }
        if ($alvos.Count -eq 0) {
            Write-Host "  Nenhum IP de `$IpsColetar respondeu SSH OK. Pulando coleta." -ForegroundColor Yellow
            continue
        }

        Write-Host "`n[ETAPA 2] Coletando $($alvos.Count) switch(es), $Paralelismo por vez..." -ForegroundColor Cyan

        $txtPath = Join-Path $filial.FullName "Inventory_$PlantaFile.txt"
        $cab = ("=" * 80) + "`n INVENTARIO DE REDE - $Planta`n Gerado em: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n Fonte: coleta automatica via SSH (show, somente leitura)`n" + ("=" * 80)
        Set-Content -LiteralPath $txtPath -Value $cab -Encoding UTF8

        $coletaArgs = @($SshUser, $SshPass, $SshPort, $Comandos, $TimeoutCmd, $PastaRaiz, $AskPassExe, $SshExe, $knownHosts)
        $coletas = @(Invoke-EmParalelo -Itens $alvos -PoolSize $Paralelismo `
            -ScriptBlock $ScriptColeta -ArgsExtras $coletaArgs -MaxSegundosPorItem ($MaxMinPorSwitch * 60))

        $falhas = 0; $idx = 0
        foreach ($c in $coletas) {
            $idx++
            $bloco = "`n" + ("-" * 80) + "`n DISPOSITIVO $idx DE $($coletas.Count)`n IP: $($c.Ip)`n" + ("-" * 80) + "`n"
            if ($c.Ok) {
                $bloco += $c.Bloco
                if ($c.FalhasCmd -gt 0) {
                    Write-Host "  [$idx/$($coletas.Count)] $($c.Ip) OK ($($c.FalhasCmd) cmd com falha/timeout)" -ForegroundColor Yellow
                    $falhas += $c.FalhasCmd
                } else {
                    Write-Host "  [$idx/$($coletas.Count)] $($c.Ip) OK" -ForegroundColor Green
                }
            } else {
                $bloco += "[ERRO] $($c.Erro)"
                $falhas++
                Write-Host "  [$idx/$($coletas.Count)] $($c.Ip) FALHOU: $($c.Erro)" -ForegroundColor Red
            }
            Add-Content -LiteralPath $txtPath -Value $bloco -Encoding UTF8
        }

        Add-Content -LiteralPath $txtPath -Value ("`n" + ("=" * 80) + "`n FIM - $Planta | erros/timeouts: $falhas`n" + ("=" * 80)) -Encoding UTF8
        Write-Host "  Relatorio: $txtPath" -ForegroundColor Green

        # ---------------- ETAPA 3: HTML (in-process) ----------------
        $htmlScript = Join-Path $PastaRaiz "Generate-NetworkMap.ps1"
        if (Test-Path -LiteralPath $htmlScript) {
            & $htmlScript -Planta $Planta -TxtPath $txtPath -OutputDir $filial.FullName
        }
    }

    Write-Host ""
    Write-Host "=== TODAS AS FILIAIS PROCESSADAS ===" -ForegroundColor Green
} finally {
    if ($BSTR -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    }
    $SshPass = $null
    $secPass = $null
    Write-Host "Credencial em memoria descartada." -ForegroundColor Cyan
}
