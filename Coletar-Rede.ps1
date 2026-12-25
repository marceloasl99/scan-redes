<#
================================================================================
 COLETAR-REDE.PS1 - ORQUESTRADOR (TODAS AS FILIAIS, 1 LOGIN, 4 EM PARALELO)
================================================================================
 Fluxo:
  1. Le todas as subpastas de .\filiais\ que contenham um arquivo config.ps1
  2. Pede usuario e senha SSH UMA unica vez (valem para todas as filiais)
  3. Para cada filial:
       a) ETAPA 1 - ping + teste de login SSH em cada IP do range (paralelo)
       b) ETAPA 2 - coleta dos comandos 'show' em cada switch (4 por vez)
       c) Gera Inventario_<PLANTA>.txt e MapaRede_<PLANTA>.html na pasta da filial

 ESTRUTURA ESPERADA:
   C:\scan-redes\
     Coletar-Rede.ps1      <- este arquivo
     Rodar-Coleta.bat      <- duplo-clique para executar
     Gerar-MapaHtml.ps1
     filiais\
       FILIAL_01\
         config.ps1        <- planta, range de IPs, porta
         Inventario_*.txt  <- saida gerada aqui
         MapaRede_*.html
       FILIAL_02\
         config.ps1
       ...

 PARA ADICIONAR UMA FILIAL: copie uma pasta existente, renomeie e edite o
 config.ps1 dela. Nenhum script precisa ser alterado.
================================================================================
#>

$ErrorActionPreference = "Stop"
$PastaRaiz    = $PSScriptRoot
$PastaFiliais = Join-Path $PastaRaiz "filiais"
$Paralelismo  = 4   # switches simultaneos na coleta (e no scan SSH)

# ------------------------- COMANDOS COLETADOS (SHOW) -------------------------
# Comandos somente-leitura executados em cada switch. Ajuste conforme o parque.
$ComandosPadrao = @(
    "show version", "show inventory", "show boot", "show license all", "show redundancy",
    "show vlan brief", "show vlan", "show interfaces status",
    "show ip interface brief", "show ip route", "show ip arp", "show spanning-tree vlan",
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

# Converte range "ip.ini" -> "ip.fim" em lista de IPs
function ConvertFrom-IpRange([string]$Inicio, [string]$Fim) {
    $ini = ([System.Net.IPAddress]::Parse($Inicio)).GetAddressBytes()
    $fim = ([System.Net.IPAddress]::Parse($Fim)).GetAddressBytes()
    $ips = @()
    for ($i = [BitConverter]::ToUInt32($ini, 0); $i -le [BitConverter]::ToUInt32($fim, 0); $i++) {
        $b = [BitConverter]::GetBytes($i); [array]::Reverse($b)
        $ips += [System.Net.IPAddress]::new($b).ToString()
    }
    return $ips
}

# Executa um scriptblock em paralelo (runspace pool). Retorna saidas na ordem.
# Uso: Invoke-EmParalelo -Itens @(...) -PoolSize 4 -ScriptBlock $sb -Args @(...extras)
function Invoke-EmParalelo {
    param(
        [array]$Itens,
        [int]$PoolSize,
        [scriptblock]$ScriptBlock,
        [array]$ArgsExtras = @()
    )
    $pool = [runspacefactory]::CreateRunspacePool(1, $PoolSize)
    $pool.Open()
    $running = @()

    foreach ($item in $Itens) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        # AddScript retorna PowerShell; AddArgument(s) retornam void -> chamadas separadas
        [void]$ps.AddScript($ScriptBlock)
        [void]$ps.AddArgument($item)
        foreach ($a in $ArgsExtras) { [void]$ps.AddArgument($a) }
        $running += [pscustomobject]@{ Pipe = $ps; Handle = $ps.BeginInvoke(); Item = $item }
    }

    $resultados = foreach ($r in $running) {
        try {
            $saida = $r.Pipe.EndInvoke($r.Handle)
            # EndInvoke retorna colecao; achata preservando a ordem de submissao
            foreach ($s in @($saida)) { if ($null -ne $s) { $s } }
        } catch {
            Write-Warning "Runspace falhou para '$($r.Item)': $($_.Exception.Message)"
            # Objeto de erro compativel com os dois formatos (scan e coleta)
            [pscustomobject]@{
                Ip=$r.Item; Ping="ERRO"; SshOk=$false; SshDetalhe="runspace error"
                Ok=$false; Bloco=""; Erro=$_.Exception.Message
            }
        } finally {
            $r.Pipe.Dispose()
        }
    }
    $pool.Close()
    $pool.Dispose()
    return $resultados
}

# Scriptblock executado em cada runspace: ping + handshake SSH
$ScriptScan = {
    param($Ip, $User, $Pass, $Port, $SshTimeout)
    Import-Module Posh-SSH -ErrorAction SilentlyContinue
    $ping = $false
    try { $ping = [bool](Test-Connection -ComputerName $Ip -Count 1 -Quiet -ErrorAction Stop) }
    catch { $ping = [bool](ping -n 1 -w 500 $Ip | Select-String "TTL=") }
    if (-not $ping) {
        return [pscustomobject]@{ Ip=$Ip; Ping="FAIL"; SshOk=$false; SshDetalhe="sem resposta ICMP" }
    }
    $sessao = $null
    try {
        $cred = [PSCredential]::new($User, (ConvertTo-SecureString $Pass -AsPlainText -Force))
        $sessao = New-SSHSession -ComputerName $Ip -Port $Port -Credential $cred -AcceptKey `
            -ConnectionTimeout $SshTimeout -ErrorAction Stop
        return [pscustomobject]@{ Ip=$Ip; Ping="OK"; SshOk=$true; SshDetalhe="login OK" }
    } catch {
        return [pscustomobject]@{ Ip=$Ip; Ping="OK"; SshOk=$false; SshDetalhe=$_.Exception.Message }
    } finally {
        if ($sessao) { Remove-SSHSession -SessionId $sessao.SessionId -ErrorAction SilentlyContinue }
    }
}

# Scriptblock executado em cada runspace: coleta todos os 'show' de 1 switch
$ScriptColeta = {
    param($Ip, $User, $Pass, $Port, $Comandos, $Timeout)
    Import-Module Posh-SSH -ErrorAction SilentlyContinue
    $cred = [PSCredential]::new($User, (ConvertTo-SecureString $Pass -AsPlainText -Force))
    $sessao = $null
    $bloco = ""
    try {
        $sessao = New-SSHSession -ComputerName $Ip -Port $Port -Credential $cred -AcceptKey `
            -ConnectionTimeout 10 -ErrorAction Stop
        Invoke-SSHCommand -SessionId $sessao.SessionId -Command "terminal length 0" -TimeOut $Timeout | Out-Null
        foreach ($cmd in $Comandos) {
            try {
                $r = Invoke-SSHCommand -SessionId $sessao.SessionId -Command $cmd -TimeOut $Timeout -ErrorAction Stop
                $bloco += "`n### $cmd`n" + ($r.Output | Out-String)
            } catch {
                $bloco += "`n### $cmd`n[ERRO ao executar: $($_.Exception.Message)]`n"
            }
        }
        return [pscustomobject]@{ Ip=$Ip; Ok=$true; Bloco=$bloco; Erro="" }
    } catch {
        return [pscustomobject]@{ Ip=$Ip; Ok=$false; Bloco=""; Erro=$_.Exception.Message }
    } finally {
        if ($sessao) { Remove-SSHSession -SessionId $sessao.SessionId -ErrorAction SilentlyContinue }
    }
}

# ------------------------------ PRE-REQUISITOS --------------------------------

if (-not (Get-Module -ListAvailable -Name Posh-SSH)) {
    Write-Host "Modulo Posh-SSH nao encontrado. Instalando..." -ForegroundColor Yellow
    Install-Module Posh-SSH -Scope CurrentUser -Force -AllowClobber
}
Import-Module Posh-SSH

if (-not (Test-Path $PastaFiliais)) {
    Write-Host "ERRO: pasta '$PastaFiliais' nao encontrada." -ForegroundColor Red
    Write-Host "Crie-a e coloque uma subpasta por filial, cada uma com um config.ps1" -ForegroundColor Yellow
    exit 1
}

$filiais = Get-ChildItem $PastaFiliais -Directory |
    Where-Object { Test-Path (Join-Path $_.FullName "config.ps1") }

if (-not $filiais) {
    Write-Host "ERRO: nenhuma filial com config.ps1 encontrada em $PastaFiliais" -ForegroundColor Red
    exit 1
}

# ------------------------------ LOGIN (1x) ------------------------------------

Write-Host ""
Write-Host "=== COLETOR DE REDE - $($filiais.Count) filial(is) ===" -ForegroundColor Cyan
Write-Host "Filiais: $(($filiais | ForEach-Object { $_.Name }) -join ', ')"
Write-Host "Paralelismo: $Paralelismo switches simultaneos"
Write-Host ""

$SshUser = Read-Host "Usuario SSH"
$secPass = Read-Host "Senha SSH" -AsSecureString
# Converte para texto puro apenas em memoria (necessario p/ runspaces)
$BSTR = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
$SshPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)

# ------------------------------ LOOP DAS FILIAIS -------------------------------

foreach ($filial in $filiais) {
    # Carrega config.ps1 da filial
    $Planta   = $null; $IpInicio = $null; $IpFim = $null; $SshPort = 22
    $Comandos = $null; $IpsColetar = $null
    . (Join-Path $filial.FullName "config.ps1")

    if (-not $Planta -or -not $IpInicio -or -not $IpFim) {
        Write-Host "AVISO: $($filial.Name) - config.ps1 incompleto, pulando." -ForegroundColor Yellow
        continue
    }
    if (-not $Comandos) { $Comandos = $ComandosPadrao }

    Write-Host ""
    Write-Host "############################################" -ForegroundColor Magenta
    Write-Host "# FILIAL: $($filial.Name)  (Planta: $Planta)" -ForegroundColor Magenta
    Write-Host "############################################" -ForegroundColor Magenta

    $ips = ConvertFrom-IpRange $IpInicio $IpFim
    Write-Host "Range: $IpInicio -> $IpFim ($($ips.Count) IPs)"

    # ---------------- ETAPA 1: SCAN (paralelo) ----------------
    Write-Host "`n[ETAPA 1] Testando ping + login SSH ($Paralelismo por vez)..." -ForegroundColor Cyan
    $scanArgs = @($SshUser, $SshPass, $SshPort, 8)
    $scan = Invoke-EmParalelo -Itens $ips -PoolSize $Paralelismo `
        -ScriptBlock $ScriptScan -ArgsExtras $scanArgs

    $csvPath = Join-Path $filial.FullName "Switches_Alive_$Planta.csv"
    $scan | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8

    $vivos  = $scan | Where-Object { $_.Ping -eq "OK" }
    $sshOk  = $scan | Where-Object { $_.SshOk -eq $true }
    Write-Host "  IPs testados: $($ips.Count) | ping OK: $($vivos.Count) | SSH OK: $($sshOk.Count)"

    if (-not $sshOk) {
        Write-Host "  Nenhum switch com SSH OK nesta filial. Pulando coleta." -ForegroundColor Red
        continue
    }

    # ---------------- ETAPA 2: COLETA (4 por vez) ----------------
    $alvos = @($sshOk | ForEach-Object { $_.Ip })
    if ($IpsColetar) { $alvos = @($alvos | Where-Object { $IpsColetar -contains $_ }) }

    Write-Host "`n[ETAPA 2] Coletando $($alvos.Count) switch(es), $Paralelismo por vez..." -ForegroundColor Cyan

    $txtPath = Join-Path $filial.FullName "Inventario_$Planta.txt"
    $cab = "=" * 80 + "`n INVENTARIO DE REDE - $Planta`n Gerado em: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n Fonte: coleta automatica via SSH (show, somente leitura)`n" + ("=" * 80)
    Set-Content -Path $txtPath -Value $cab -Encoding UTF8

    $coletaArgs = @($SshUser, $SshPass, $SshPort, $Comandos, 30)
    $coletas = Invoke-EmParalelo -Itens $alvos -PoolSize $Paralelismo `
        -ScriptBlock $ScriptColeta -ArgsExtras $coletaArgs

    $falhas = 0; $idx = 0
    foreach ($c in $coletas) {
        $idx++
        $bloco = "`n" + ("-" * 80) + "`n DISPOSITIVO $idx DE $($coletas.Count)`n IP: $($c.Ip)`n" + ("-" * 80) + "`n"
        if ($c.Ok) {
            $bloco += $c.Bloco
            Write-Host "  [$idx/$($coletas.Count)] $($c.Ip) OK" -ForegroundColor Green
        } else {
            $bloco += "[ERRO] $($c.Erro)"
            $falhas++
            Write-Host "  [$idx/$($coletas.Count)] $($c.Ip) FALHOU: $($c.Erro)" -ForegroundColor Red
        }
        Add-Content -Path $txtPath -Value $bloco -Encoding UTF8
    }

    Add-Content -Path $txtPath -Value ("`n" + ("=" * 80) + "`n FIM - $Planta | falhas: $falhas`n" + ("=" * 80)) -Encoding UTF8
    Write-Host "  Relatorio: $txtPath" -ForegroundColor Green

    # ---------------- ETAPA 2.5: HTML ----------------
    $htmlScript = Join-Path $PastaRaiz "Gerar-MapaHtml.ps1"
    if (Test-Path $htmlScript) {
        & powershell -ExecutionPolicy Bypass -File $htmlScript -Planta $Planta -TxtPath $txtPath
    }
}

Write-Host ""
Write-Host "=== TODAS AS FILIAIS PROCESSADAS ===" -ForegroundColor Green
# Descarta credencial da memoria
$SshPass = $null; $secPass = $null
Write-Host "Credencial em memoria descartada. Ate logo!" -ForegroundColor Cyan
