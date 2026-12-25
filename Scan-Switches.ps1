<#
================================================================================
 ETAPA 1 - SCAN DE SWITCHES CISCO (PING + HANDSHAKE SSH)
================================================================================
 Objetivo: varrer um range de IPs, descobrir quais estao vivos e testar se
 o handshake SSH funciona com a chave configurada abaixo.

 PRE-REQUISITOS:
  - Windows Server com OpenSSH Client instalado (ssh.exe). No Server 2025 ja vem.
    Verifique com:  Get-Command ssh
  - Voce precisa JA ter uma chave publica instalada nos switches (autenticacao
    por chave). Este script NAO copia chave - apenas testa.
  - Permissao de leitura na rede (TTL 1 / ACLs) e credencial SSH valida.

 RESULTADO:
  - Switches_Alive_<PLANTA>.csv  -> usado pela Etapa 2 (Collect-SwitchInfo.ps1)

 COMO USAR:
  1. Edite o bloco CONFIGURACAO abaixo.
  2. Rode:  powershell -ExecutionPolicy Bypass -File .\Scan-Switches.ps1
================================================================================
#>

# ============================ CONFIGURACAO ====================================

# Nome da filial/planta - usado no nome dos arquivos gerados
$Planta = "MATRIZ"          # <<< PREENCHER

# Range de IPs dos switches Cisco a varrer
$IpInicio  = "192.168.10.1" # <<< PREENCHER (primeiro IP)
$IpFim     = "192.168.10.50"# <<< PREENCHER (ultimo IP)

# Credenciais SSH
$SshUser   = "seu_usuario"  # <<< PREENCHER
$SshPort   = 22
$ChaveSsh  = "C:\caminho\para\sua_chave"  # <<< PREENCHER (ex: C:\Users\voce\.ssh\id_rsa)
                                      # deixe "" se usar chave padrao do usuario

# Parametros do scan
$TimeoutPingMs = 500        # timeout de cada ping em ms
$TimeoutSshSeg = 5          # timeout de conexao SSH em segundos
$JobsParalelo  = 20         # quantos IPs testar ao mesmo tempo

# ============================ FIM DA CONFIGURACAO ==============================

$ErrorActionPreference = "Stop"
$PastaSaida = $PSScriptRoot
$ArquivoCsv = Join-Path $PastaSaida "Switches_Alive_$Planta.csv"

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
        $r = Test-Connection -ComputerName $Ip -Count 1 -Quiet -ErrorAction Stop
        return [bool]$r
    } catch {
        # fallback para versoes antigas do PowerShell
        $r = ping -n 1 -w $TimeoutPingMs $Ip | Select-String "TTL="
        return [bool]$r
    }
}

# Testa handshake SSH: conecta, autentica com chave e sai.
# BatchMode=yes impede que ele fique esperando senha interativamente.
function Test-SshHandshake([string]$Ip) {
    $argsSsh = @(
        "-p", $SshPort,
        "-o", "BatchMode=yes",
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "ConnectTimeout=$TimeoutSshSeg",
        "-o", "ConnectionAttempts=1"
    )
    if ($ChaveSsh -and (Test-Path $ChaveSsh)) {
        $argsSsh += @("-i", $ChaveSsh)
    }
    $argsSsh += @("$SshUser@$Ip", "exit")

    $saida = & ssh.exe @argsSsh 2>&1
    $cod = $LASTEXITCODE

    # exit code 0 = autenticou e executou 'exit'. 255 = falha de conexao/auth.
    return @{
        SshOk   = ($cod -eq 0)
        Detalhe = ($saida | Out-String).Trim()
    }
}

# ------------------------------- EXECUCAO ------------------------------------

Write-Host ""
Write-Host "=== ETAPA 1: SCAN DE SWITCHES - $Planta ===" -ForegroundColor Cyan
Write-Host "Range : $IpInicio -> $IpFim"
Write-Host "SSH   : $SshUser@$Ip (porta $SshPort)"
Write-Host "Chave : $(if ($ChaveSsh) { $ChaveSsh } else { 'padrao do usuario' })"
Write-Host ""

$ips = ConvertFrom-IpRange $IpInicio $IpFim
Write-Host "Testando $($ips.Count) IPs..." -ForegroundColor Yellow

$resultados = foreach ($ip in $ips) {
    if (Test-PingHost $ip) {
        $ssh = Test-SshHandshake $ip
        [PSCustomObject]@{
            Ip        = $ip
            Ping      = "OK"
            SshOk     = $ssh.SshOk
            SshDetalhe= $ssh.Detalhe
            Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        }
    } else {
        [PSCustomObject]@{
            Ip        = $ip
            Ping      = "FAIL"
            SshOk     = $false
            SshDetalhe= "sem resposta ICMP"
            Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        }
    }
}

# (opcional) paralelizar seria mais rapido em ranges grandes; mantido sequencial
# para log legivel. Para ranges grandes, considere Foreach-Object -Parallel.

$resultados | Export-Csv -Path $ArquivoCsv -NoTypeInformation -Encoding UTF8

$vivos  = $resultados | Where-Object { $_.Ping -eq "OK" }
$sshOk  = $resultados | Where-Object { $_.SshOk -eq $true }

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
    Write-Host "  - chave publica instalada no switch (crypto key import / username ... sshkey)"
    Write-Host "  - usuario e permissoes (privilege 15)"
    Write-Host "  - 'show ip ssh' no switch para ver sessoes rejeitadas"
    Write-Host "  - firewall/ACL bloqueando porta 22"
}
