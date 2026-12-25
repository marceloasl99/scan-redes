<#
================================================================================
 ETAPA 2 - COLETA DE INFORMACOES DOS SWITCHES CISCO (SSH USUARIO/SENHA)
================================================================================
 Objetivo: conectar via SSH em cada switch vivo (descoberto na Etapa 1) e
 coletar informacoes somente-leitura via comandos 'show', salvando tudo em
 um unico arquivo .txt organizado por equipamento.

 PRE-REQUISITOS:
  - Ter rodado a Etapa 1 (Scan-Switches.ps1) - este script le o CSV gerado.
  - ssh.exe nativo (System32\OpenSSH) - assinatura Microsoft verificada.
  - SshHelper.ps1 e AskPass.cs na mesma pasta deste script.
  - Mesma configuracao (planta, usuario) da Etapa 1.

 RESULTADO:
  - Inventory_<PLANTA>.txt   -> relatorio completo organizado
  - NetworkMap_<PLANTA>.html -> gerado automaticamente ao final (visao 2D)
================================================================================
#>

# ============================ CONFIGURACAO ====================================

# Nome da filial/planta - DEVE ser igual ao usado na Etapa 1
$Planta = "MATRIZ"          # <<< PREENCHER (igual ao Scan-Switches.ps1)

# Login SSH (usuario/senha) - identico ao da Etapa 1
$SshUser  = "seu_usuario"   # <<< PREENCHER
$SshPort  = 22
# A SENHA sera pedida interativamente na execucao (nao fica salva em arquivo)

# Quais switches coletar: "TODOS" usa todos do CSV, ou informe lista:
#   $IpsAlvo = @("192.168.10.2", "192.168.10.5")
$IpsAlvo = "TODOS"

# Comandos coletados de cada switch (SOMENTE LEITURA - apenas 'show ...').
# Por seguranca, qualquer comando fora da allowlist read-only e bloqueado.
$Comandos = @(
    # --- Identidade e versao ---
    "show version"
    "show inventory"
    "show boot"
    "show license all"
    "show redundancy"

    # --- VLANs e IPs ---
    "show vlan brief"
    "show vlan"
    "show interfaces status"
    "show ip interface brief"
    "show ip route"
    "show ip arp"
    "show spanning-tree root"

    # --- Portas, trunks e etherchannels ---
    "show interfaces description"
    "show interfaces trunk"
    "show interfaces switchport"
    "show etherchannel summary"
    "show lacp neighbor"
    "show port-channel summary"

    # --- Spanning Tree ---
    "show spanning-tree summary"
    "show spanning-tree detail"
    "show spanning-tree inconsistentports"
    "show spanning-tree mst configuration"

    # --- Vizinhos e topologia (CDP/LLDP) ---
    "show cdp neighbors detail"
    "show cdp traffic"
    "show lldp neighbors detail"
    "show lldp traffic"

    # --- Saude, logs e alarmes ---
    "show logging"
    "show logging last 200"
    "show environment"
    "show environment temperature"
    "show memory statistics"
    "show processes cpu sorted"
    "show processes memory sorted"
    "show interfaces counters errors"
    "show interfaces counters protocol"
    "show platform"
    "show diagnostic result"

    # --- Seguranca (somente leitura) ---
    "show ip access-lists"
    "show port-security"
    "show dot1x summary"
    "show aaa sessions"
    "show ip ssh"
    "show crypto pki certificates"

    # --- QoS ---
    "show mls qos interface"
    "show policy-map interface"
    "show class-map"
    "show policy-map"
)

# Tempo limite por comando SSH (segundos)
$TimeoutComando = 30

# Intervalo entre dispositivos (segundos)
$DelayEntreSwitches = 1

# ============================ FIM DA CONFIGURACAO ==============================

$ErrorActionPreference = "Stop"
$PastaSaida = $PSScriptRoot

. (Join-Path $PastaSaida 'SshHelper.ps1')
$PlantaFile = ConvertTo-SafeFileName $Planta
$ArquivoTxt = Join-Path $PastaSaida "Inventory_$PlantaFile.txt"
$CsvEntrada = Join-Path $PastaSaida "Switches_Alive_$PlantaFile.csv"
$KnownHosts = Join-Path $PastaSaida "known_hosts"

if (-not (Test-ValidSshUser $SshUser)) {
    Write-Host "ERRO: '$SshUser' nao e um usuario SSH valido." -ForegroundColor Red
    exit 1
}

if (-not (Test-Path -LiteralPath $CsvEntrada)) {
    Write-Host "ERRO: $CsvEntrada nao encontrado." -ForegroundColor Red
    Write-Host "Rode primeiro o Scan-Switches.ps1 (Etapa 1)." -ForegroundColor Yellow
    exit 1
}

# Pre-valida comandos somente-leitura
$comandosInvalidos = @($Comandos | Where-Object { -not (Test-ReadOnlyCommand $_) })
if ($comandosInvalidos.Count -gt 0) {
    Write-Host "AVISO: comandos bloqueados pela politica read-only:" -ForegroundColor Yellow
    $comandosInvalidos | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    $Comandos = @($Comandos | Where-Object { Test-ReadOnlyCommand $_ })
}
if ($Comandos.Count -eq 0) {
    Write-Host "ERRO: nenhum comando read-only valido na lista." -ForegroundColor Red
    exit 1
}

$csv = @(Import-Csv -LiteralPath $CsvEntrada)
if ($IpsAlvo -ne "TODOS") {
    $csv = @($csv | Where-Object { $IpsAlvo -contains $_.Ip })
}
$alvos = @($csv | Where-Object { $_.SshOk -eq $true -or $_.SshOk -eq "True" })

if ($alvos.Count -eq 0) {
    Write-Host "Nenhum switch com SSH OK no CSV. Rode a Etapa 1 novamente." -ForegroundColor Red
    exit 1
}

$SshExe     = Get-SshExePath
$AskPassExe = Initialize-AskPass -WorkDir $PastaSaida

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
    Write-Host "=== ETAPA 2: COLETA DE INVENTARIO - $Planta ===" -ForegroundColor Cyan
    Write-Host "Dispositivos: $($alvos.Count) | Comandos por dispositivo: $($Comandos.Count)"
    Write-Host "Arquivo de saida: $ArquivoTxt"
    Write-Host "Modo: SOMENTE LEITURA (apenas comandos 'show')"
    Write-Host ""

    $cabecalho = @"
================================================================================
 INVENTARIO DE REDE - $Planta
 Gerado em: $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
 Fonte   : coleta automatica via SSH (comandos show, somente leitura)
================================================================================
"@
    Set-Content -LiteralPath $ArquivoTxt -Value $cabecalho -Encoding UTF8

    $falhas = @()
    $indice = 0

    foreach ($dev in $alvos) {
        $indice++
        $ip = $dev.Ip
        Write-Host "[$indice/$($alvos.Count)] Coletando $ip ..." -ForegroundColor Yellow -NoNewline

        $bloco = @"

--------------------------------------------------------------------------------
 DISPOSITIVO $indice DE $($alvos.Count)
 IP        : $ip
 Ping      : $($dev.Ping)
 SshOk     : $($dev.SshOk)
 Coletado  : $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
--------------------------------------------------------------------------------
"@

        $comandosOk = 0
        $comandosFalha = 0
        foreach ($cmd in $Comandos) {
            try {
                $r = Invoke-SshCommand -Ip $ip -User $SshUser -Pass $SshPass -Port $SshPort `
                     -Command $cmd -TimeoutSec $TimeoutComando -AskPassExe $AskPassExe `
                     -SshExe $SshExe -KnownHostsPath $KnownHosts
                $bloco += "`n### $cmd`n" + $r.Output
                if ($r.TimedOut) {
                    $bloco += "`n[ERRO: timeout de ${TimeoutComando}s]`n"
                    $comandosFalha++
                } else {
                    $comandosOk++
                }
            } catch {
                $bloco += "`n### $cmd`n[ERRO ao executar: $($_.Exception.Message)]`n"
                $comandosFalha++
            }
        }

        Write-Host " OK ($comandosOk comandos, $comandosFalha falhas)" -ForegroundColor Green
        if ($comandosFalha -gt 0) { $falhas += "$ip : $comandosFalha comando(s) com erro/timeout" }

        Add-Content -LiteralPath $ArquivoTxt -Value $bloco -Encoding UTF8
        if ($indice -lt $alvos.Count -and $DelayEntreSwitches -gt 0) {
            Start-Sleep -Seconds $DelayEntreSwitches
        }
    }

    $rodape = @"

================================================================================
 FIM DO INVENTARIO - $Planta
 Dispositivos processados : $($alvos.Count)
 Falhas                    : $($falhas.Count)
$(if ($falhas.Count -gt 0) { ($falhas | ForEach-Object { "  - $_" }) -join "`n" })
================================================================================
"@
    Add-Content -LiteralPath $ArquivoTxt -Value $rodape -Encoding UTF8

    Write-Host ""
    Write-Host "=== CONCLUIDO ===" -ForegroundColor Green
    Write-Host "Relatorio: $ArquivoTxt"
    if ($falhas.Count -gt 0) {
        Write-Host "Falhas ($($falhas.Count)):" -ForegroundColor Red
        $falhas | ForEach-Object { Write-Host "  - $_" }
    }

    # ------------------------- GERAR HTML (in-process) ------------------------
    $htmlScript = Join-Path $PastaSaida "Generate-NetworkMap.ps1"
    if (Test-Path -LiteralPath $htmlScript) {
        Write-Host ""
        Write-Host "Gerando mapa HTML..." -ForegroundColor Cyan
        & $htmlScript -Planta $Planta -TxtPath $ArquivoTxt -OutputDir $PastaSaida
    }
} finally {
    if ($BSTR -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    }
    $SshPass = $null
    $secPass = $null
}
