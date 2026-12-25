<#
================================================================================
 ETAPA 1 - SCAN DE SWITCHES CISCO (PING + LOGIN SSH - USUARIO/SENHA)
================================================================================
 Objetivo: varrer um range de IPs, descobrir quais estao vivos e testar se
 o login SSH funciona com usuario + senha.

 PRE-REQUISITOS:
  - Windows Server 2025 com PowerShell 5.1+ (nada precisa ser instalado).
  - As DLLs do SSH.NET devem estar na pasta .\lib\ (ja vem no projeto).
  - Usuario SSH valido nos switches (senha sera pedida UMA vez na execucao).

 RESULTADO:
  - Switches_Alive_<PLANTA>.csv  -> usado pela Etapa 2 (Collect-SwitchInfo.ps1)

 COMO USAR:
  1. Edite o bloco CONFIGURACAO abaixo (planta + range de IPs + usuario).
  2. Rode:  powershell -ExecutionPolicy Bypass -File .\Scan-Switches.ps1
  3. Digite a senha quando pedido (fica valida para todos os switches).
================================================================================
#>

# ============================ CONFIGURACAO ====================================

# Nome da filial/planta - usado no nome dos arquivos gerados
$Planta = "MATRIZ"          # <<< PREENCHER

# Range de IPs dos switches Cisco a varrer
$IpInicio  = "192.168.10.1" # <<< PREENCHER (primeiro IP)
$IpFim     = "192.168.10.50"# <<< PREENCHER (ultimo IP)

# Login SSH (usuario/senha)
$SshUser   = "seu_usuario"  # <<< PREENCHER
$SshPort   = 22
# A SENHA sera pedida interativamente na execucao (nao fica salva em arquivo)

# Parametros do scan
$TimeoutPingMs = 500        # timeout de cada ping em ms
$TimeoutSshSeg = 8          # timeout de conexao SSH em segundos

# ============================ FIM DA CONFIGURACAO ==============================

$ErrorActionPreference = "Stop"
$PastaSaida = $PSScriptRoot
$LibPath    = Join-Path $PastaSaida "lib"
$ArquivoCsv = Join-Path $PastaSaida "Switches_Alive_$Planta.csv"

# --- Carrega DLLs do SSH.NET ---
foreach ($d in 'Microsoft.Bcl.AsyncInterfaces.dll','System.Formats.Asn1.dll',
               'BouncyCastle.Cryptography.dll','Renci.SshNet.dll') {
    $p = Join-Path $LibPath $d
    if (-not (Test-Path $p)) { Write-Host "ERRO: $d nao encontrada em $LibPath" -ForegroundColor Red; exit 1 }
    try { Add-Type -Path $p -ErrorAction Stop } catch {}
}

# --- Pede a senha UMA vez ---
$secPass = Read-Host "Senha SSH de '$SshUser'" -AsSecureString
$BSTR = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
$SshPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)

# Abre conexao SSH e retorna SshClient (ou lanca excecao)
function Connect-SshSwitch([string]$Ip) {
    $pwd = New-Object Renci.SshNet.PasswordAuthenticationMethod($SshUser, $SshPass)
    $kbd = New-Object Renci.SshNet.KeyboardInteractiveAuthenticationMethod($SshUser)
    $script:__SshNetPass = $SshPass
    $kbd.add_AuthenticationPrompt({
        param($sender, $e)
        foreach ($p in $e.Prompts) { $p.Response = $script:__SshNetPass }
    })
    $info = New-Object Renci.SshNet.ConnectionInfo($Ip, $SshPort, $SshUser, @($pwd, $kbd))
    $info.Timeout = [TimeSpan]::FromSeconds($TimeoutSshSeg)
    $client = New-Object Renci.SshNet.SshClient($info)
    $client.Connect()
    return $client
}

# Converte range de IPs para lista
function ConvertFrom-IpRange([string]$Inicio, [string]$Fim) {
    $ini = ([System.Net.IPAddress]::Parse($Inicio)).GetAddressBytes()
    $fim = ([System.Net.IPAddress]::Parse($Fim)).GetAddressBytes()
    $ips = @()
    for ($i = [BitConverter]::ToUInt32($ini, 0); $i -le [BitConverter]::ToUInt32($fim, 0); $i++) {
        $b = [BitConverter]::GetBytes($i)
        [array]::Reverse($b)
        $ips += [System.Net.IPAddress]::new($b).ToString()
    }
    return $ips
}

# Testa ping (ICMP)
function Test-PingHost([string]$Ip) {
    try {
        return [bool](Test-Connection -ComputerName $Ip -Count 1 -Quiet -ErrorAction Stop)
    } catch {
        $r = ping -n 1 -w $TimeoutPingMs $Ip | Select-String "TTL="
        return [bool]$r
    }
}

# Testa login SSH: abre sessao, autentica usuario/senha e aceita a chave do host
function Test-SshHandshake([string]$Ip) {
    $client = $null
    try {
        $client = Connect-SshSwitch $Ip
        return @{ SshOk = $true; Detalhe = "login OK" }
    } catch {
        return @{ SshOk = $false; Detalhe = $_.Exception.Message }
    } finally {
        if ($client) { try { $client.Disconnect() } catch {} }
    }
}

# ------------------------------- EXECUCAO ------------------------------------

Write-Host ""
Write-Host "=== ETAPA 1: SCAN DE SWITCHES - $Planta ===" -ForegroundColor Cyan
Write-Host "Range : $IpInicio -> $IpFim"
Write-Host "SSH   : $SshUser@$Ip (porta $SshPort)"
Write-Host ""

$ips = ConvertFrom-IpRange $IpInicio $IpFim
Write-Host "Testando $($ips.Count) IPs..." -ForegroundColor Yellow

$resultados = foreach ($ip in $ips) {
    if (Test-PingHost $ip) {
        $ssh = Test-SshHandshake $ip
        [PSCustomObject]@{
            Ip         = $ip
            Ping       = "OK"
            SshOk      = $ssh.SshOk
            SshDetalhe = $ssh.Detalhe
            Timestamp  = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        }
    } else {
        [PSCustomObject]@{
            Ip         = $ip
            Ping       = "FAIL"
            SshOk      = $false
            SshDetalhe = "sem resposta ICMP"
            Timestamp  = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        }
    }
}

$resultados | Export-Csv -Path $ArquivoCsv -NoTypeInformation -Encoding UTF8

$vivos = $resultados | Where-Object { $_.Ping -eq "OK" }
$sshOk = $resultados | Where-Object { $_.SshOk -eq $true }

Write-Host ""
Write-Host "=== RESUMO ===" -ForegroundColor Green
Write-Host "IPs testados : $($ips.Count)"
Write-Host "Com ping OK  : $($vivos.Count)"
Write-Host "SSH OK       : $($sshOk.Count)"
Write-Host "Arquivo      : $ArquivoCsv"
Write-Host ""

if ($sshOk.Count -gt 0) {
    Write-Host "Switches aptos para a Etapa 2:" -ForegroundColor Cyan
    $sshOk | ForEach-Object { Write-Host "  - $($_.Ip)" }
    Write-Host ""
    Write-Host "Proximo passo: edite e rode Collect-SwitchInfo.ps1" -ForegroundColor Yellow
} else {
    Write-Host "Nenhum switch respondeu SSH. Verifique:" -ForegroundColor Red
    Write-Host "  - usuario e senha validos"
    Write-Host "  - usuario com privilegio de leitura (ideal: privilege 15)"
    Write-Host "  - 'ip ssh' habilitado no switch e ACL/firewall liberando porta 22"
    Write-Host "  - 'show ip ssh' no switch para ver sessoes rejeitadas"
}

$SshPass = $null; $secPass = $null
