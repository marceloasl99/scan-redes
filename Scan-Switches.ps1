<#
================================================================================
 ETAPA 1 - SCAN DE SWITCHES CISCO (PING + LOGIN SSH - USUARIO/SENHA)
================================================================================
 Objetivo: varrer um range de IPs IPv4, descobrir quais estao vivos e testar se
 o login SSH funciona com usuario + senha (comando 'exit', somente leitura).

 PRE-REQUISITOS:
  - Windows Server 2025 (ou Windows 10/11) com PowerShell 5.1+
  - ssh.exe nativo (System32\OpenSSH) - assinatura Microsoft verificada
  - SshHelper.ps1 e AskPass.cs na mesma pasta deste script
  - Usuario SSH valido nos switches (senha pedida 1x na execucao)

 RESULTADO:
  - Switches_Alive_<PLANTA>.csv  -> usado pela Etapa 2 (Collect-SwitchInfo.ps1)
  - known_hosts local na pasta do projeto (NAO altera ~/.ssh/known_hosts)
================================================================================
#>

# ============================ CONFIGURACAO ====================================

# Nome da filial/planta - usado no nome dos arquivos gerados
$Planta = "MATRIZ"          # <<< PREENCHER

# Range de IPs IPv4 dos switches Cisco a varrer (limite padrao: 1024 IPs)
$IpInicio  = "192.168.10.1" # <<< PREENCHER (primeiro IP)
$IpFim     = "192.168.10.50"# <<< PREENCHER (ultimo IP)

# Login SSH (usuario/senha)
$SshUser   = "seu_usuario"  # <<< PREENCHER
$SshPort   = 22
# A SENHA sera pedida interativamente na execucao (nao fica salva em arquivo)

# Parametros do scan
$TimeoutPingMs  = 500       # timeout de cada ping em ms (fallback ping.exe)
$TimeoutSshSeg  = 10        # timeout de conexao SSH em segundos
$MaxIpsPorScan  = 1024      # trava de seguranca contra ranges muito grandes

# ============================ FIM DA CONFIGURACAO ==============================

$ErrorActionPreference = "Stop"
$PastaSaida = $PSScriptRoot

. (Join-Path $PastaSaida 'SshHelper.ps1')
$PlantaFile = ConvertTo-SafeFileName $Planta
$ArquivoCsv = Join-Path $PastaSaida "Switches_Alive_$PlantaFile.csv"
$KnownHosts = Join-Path $PastaSaida "known_hosts"

if (-not (Test-ValidSshUser $SshUser)) {
    Write-Host "ERRO: '$SshUser' nao e um usuario SSH valido." -ForegroundColor Red
    exit 1
}

$SshExe     = Get-SshExePath
$AskPassExe = Initialize-AskPass -WorkDir $PastaSaida
$ips        = ConvertFrom-IpRange -Inicio $IpInicio -Fim $IpFim -MaxIps $MaxIpsPorScan

# Testa ping (ICMP)
function Test-PingHost([string]$Ip) {
    try {
        return [bool](Test-Connection -ComputerName $Ip -Count 1 -Quiet -ErrorAction Stop)
    } catch {
        $r = ping -n 1 -w $TimeoutPingMs $Ip | Select-String "TTL="
        return [bool]$r
    }
}

# Testa login SSH executando 'exit'
function Test-SshHandshake([string]$Ip, [string]$Pass) {
    try {
        $r = Invoke-SshCommand -Ip $Ip -User $SshUser -Pass $Pass -Port $SshPort `
             -Command 'exit' -TimeoutSec $TimeoutSshSeg -AskPassExe $AskPassExe `
             -SshExe $SshExe -KnownHostsPath $KnownHosts
        if ($r.ExitCode -eq 0) { return @{ SshOk = $true; Detalhe = "login OK" } }
        return @{ SshOk = $false; Detalhe = "ssh exit $($r.ExitCode): $($r.Output.Trim())" }
    } catch {
        return @{ SshOk = $false; Detalhe = $_.Exception.Message }
    }
}

# --- Pede a senha UMA vez ---
$secPass = Read-Host "Senha SSH de '$SshUser'" -AsSecureString
$SshPass = $null
$BSTR = [IntPtr]::Zero

try {
    $BSTR = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
    $SshPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    $BSTR = [IntPtr]::Zero

    Write-Host ""
    Write-Host "=== ETAPA 1: SCAN DE SWITCHES - $Planta ===" -ForegroundColor Cyan
    Write-Host "Range : $IpInicio -> $IpFim ($($ips.Count) IPs)"
    Write-Host "SSH   : $SshUser (porta $SshPort)"
    Write-Host "known_hosts local: $KnownHosts"
    Write-Host ""

    Write-Host "Testando $($ips.Count) IPs..." -ForegroundColor Yellow

    $resultados = @(foreach ($ip in $ips) {
        if (Test-PingHost $ip) {
            $ssh = Test-SshHandshake -Ip $ip -Pass $SshPass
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
    })

    $resultados | Export-Csv -LiteralPath $ArquivoCsv -NoTypeInformation -Encoding UTF8

    $vivos = @($resultados | Where-Object { $_.Ping -eq "OK" })
    $sshOk = @($resultados | Where-Object { $_.SshOk -eq $true })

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
        Write-Host "  - usuario com privilegio de leitura"
        Write-Host "  - 'ip ssh' habilitado no switch e ACL/firewall liberando porta $SshPort"
        Write-Host "  - 'show ip ssh' no switch para ver sessoes rejeitadas"
    }
} finally {
    if ($BSTR -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    }
    $SshPass = $null
    $secPass = $null
}
