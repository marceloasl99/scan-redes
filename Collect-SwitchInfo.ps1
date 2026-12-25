<#
================================================================================
 ETAPA 2 - COLETA DE INFORMACOES DOS SWITCHES CISCO (SSH - SOMENTE LEITURA)
================================================================================
 Objetivo: conectar via SSH em cada switch vivo (descoberto na Etapa 1) e
 coletar TODA informacao possivel via comandos 'show'/'display', salvando
 tudo em um unico arquivo .txt organizado por equipamento.

 PRE-REQUISITOS:
  - Ter rodado a Etapa 1 (Scan-Switches.ps1) - este script le o CSV gerado.
  - Mesma configuracao de SSH (usuario, chave, porta) da Etapa 1.

 RESULTADO:
  - Inventario_<PLANTA>.txt   -> relatorio completo organizado
  - MapaRede_<PLANTA>.html    -> gerado automaticamente ao final (visao 2D)

 COMO USAR:
  1. Edite o bloco CONFIGURACAO abaixo (mantenha igual ao da Etapa 1).
  2. Rode:  powershell -ExecutionPolicy Bypass -File .\Collect-SwitchInfo.ps1
================================================================================
#>

# ============================ CONFIGURACAO ====================================

# Nome da filial/planta - DEVE ser igual ao usado na Etapa 1
$Planta = "MATRIZ"          # <<< PREENCHER (igual ao Scan-Switches.ps1)

# Credenciais SSH (iguais aos da Etapa 1)
$SshUser  = "seu_usuario"   # <<< PREENCHER
$SshPort  = 22
$ChaveSsh = "C:\caminho\para\sua_chave"  # <<< PREENCHER ("" = chave padrao)

# Quais switches coletar: "TODOS" usa todos do CSV, ou informe lista:
#   $IpsAlvo = @("192.168.10.2", "192.168.10.5")
$IpsAlvo = "TODOS"

# Comandos coletados de cada switch (somente leitura - 'show'/'display').
# Ajuste conforme o IOS/NX-OS/XE do seu parque. Comandos invalidos geram
# erro no log, mas nao interrompem a coleta.
$Comandos = @(
    # --- Identidade e versao ---
    "show version"
    "show inventory"
    "show boot"
    "show license all"
    "show redundancy"

    # --- Vlans e IPs ---
    "show vlan brief"
    "show vlan"
    "show interfaces status"
    "show ip interface brief"
    "show ip route"
    "show ip arp"
    "show spanning-tree vlan"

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

    # --- Vizinhos e topologia (CDP/LACP/LLDP) ---
    "show cdp neighbors detail"
    "show cdp traffic"
    "show lldp neighbors detail"
    "show lldp traffic"

    # --- Saúde, logs e alarmes ---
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

    # --- Segurança (somente leitura) ---
    "show ip access-lists"
    "show port-security"
    "show dot1x summary"
    "show aaa sessions"
    "show ip ssh"
    "show crypto pki certificates"

    # --- QoS / ACLs aplicadas ---
    "show mls qos interface"
    "show policy-map interface"
    "show class-map"
    "show policy-map"
)

# Comandos extras por plataforma (descomente se usar Nexus/IOS-XR)
# $ComandosNX = @("show interface status", "show vlan brief", ...)

# Tempo limite por comando SSH (segundos)
$TimeoutComando = 30

# Intervalo entre dispositivos (segundos) - educado com o equipamento
$DelayEntreSwitches = 1

# ============================ FIM DA CONFIGURACAO ==============================

$ErrorActionPreference = "Stop"
$PastaSaida = $PSScriptRoot
$ArquivoTxt = Join-Path $PastaSaida "Inventario_$Planta.txt"
$CsvEntrada = Join-Path $PastaSaida "Switches_Alive_$Planta.csv"

# Arquivo temporario com os comandos - enviado via stdin para o SSH do switch
$ArquivoCmds = Join-Path $env:TEMP "comandos_switch_$Planta.txt"
"terminal length 0" | Set-Content $ArquivoCmds -Encoding ASCII
$Comandos | ForEach-Object { $_ } | Add-Content $ArquivoCmds -Encoding ASCII

# Monta argumentos SSH comuns
function Get-SshArgs([string]$Ip) {
    $a = @(
        "-p", $SshPort,
        "-o", "BatchMode=yes",
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "ConnectTimeout=10",
        "-o", "ServerAliveInterval=15",
        "-o", "ServerAliveCountMax=4"
    )
    if ($ChaveSsh -and (Test-Path $ChaveSsh)) {
        $a += @("-i", $ChaveSsh)
    }
    $a += @("$SshUser@$Ip")
    return $a
}

# Coleta um unico comando (fallback caso o batch falhe)
function Get-ComandoUnico([string]$Ip, [string]$Cmd) {
    $saida = & ssh.exe @((Get-SshArgs $Ip) + @($Cmd)) 2>&1
    return ($saida | Out-String)
}

# ------------------------------- EXECUCAO ------------------------------------

if (-not (Test-Path $CsvEntrada)) {
    Write-Host "ERRO: $CsvEntrada nao encontrado." -ForegroundColor Red
    Write-Host "Rode primeiro o Scan-Switches.ps1 (Etapa 1)." -ForegroundColor Yellow
    exit 1
}

$csv = Import-Csv $CsvEntrada
if ($IpsAlvo -ne "TODOS") {
    $csv = $csv | Where-Object { $IpsAlvo -contains $_.Ip }
}
$alvos = $csv | Where-Object { $_.SshOk -eq $true -or $_.SshOk -eq "True" }

if (-not $alvos) {
    Write-Host "Nenhum switch com SSH OK no CSV. Rode a Etapa 1 novamente." -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "=== ETAPA 2: COLETA DE INVENTARIO - $Planta ===" -ForegroundColor Cyan
Write-Host "Dispositivos: $($alvos.Count) | Comandos por dispositivo: $($Comandos.Count)"
Write-Host "Arquivo de saida: $ArquivoTxt"
Write-Host ""

# Cabecalho do relatorio
$cabecalho = @"
================================================================================
 INVENTARIO DE REDE - $Planta
 Gerado em: $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
 Fonte   : coleta automatica via SSH (comandos show/display, somente leitura)
================================================================================
"@
Set-Content -Path $ArquivoTxt -Value $cabecalho -Encoding UTF8

$falhas = @()
$indice = 0

foreach ($dev in $alvos) {
    $indice++
    $ip = $dev.Ip
    Write-Host "[$indice/$($alvos.Count)] Coletando $ip ..." -ForegroundColor Yellow -NoNewline

    # Bloco de cabecalho do dispositivo
    $bloco = @"

--------------------------------------------------------------------------------
 DISPOSITIVO $indice DE $($alvos.Count)
 IP        : $ip
 Ping      : $($dev.Ping)
 SshOk     : $($dev.SshOk)
 Coletado  : $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
--------------------------------------------------------------------------------
"@

    # Envia todos os comandos via stdin (uma sessao SSH por dispositivo)
    try {
        $job = Start-Job -ScriptBlock {
            param($ArgsSsh, $CmdFile)
            Get-Content $CmdFile | & ssh.exe @ArgsSsh 2>&1 | Out-String
        } -ArgumentList @(Get-SshArgs $ip), $ArquivoCmds

        if (Wait-Job $job -Timeout $TimeoutComando) {
            $saida = Receive-Job $job
            Remove-Job $job -Force

            if ($saida -and $saida.Trim().Length -gt 0) {
                $bloco += "`n$saida"
                Write-Host " OK ($([math]::Round(($saida.Length/1KB),1)) KB)" -ForegroundColor Green
            } else {
                $bloco += "`n[ERRO] Resposta vazia do dispositivo."
                $falhas += "$ip : resposta vazia"
                Write-Host " VAZIO" -ForegroundColor Red
            }
        } else {
            Stop-Job $job -ErrorAction SilentlyContinue
            Remove-Job $job -Force
            $bloco += "`n[ERRO] Timeout de ${TimeoutComando}s na coleta."
            $falhas += "$ip : timeout"
            Write-Host " TIMEOUT" -ForegroundColor Red
        }
    } catch {
        # Fallback: tenta comando por comando
        Write-Host " fallback..." -ForegroundColor DarkYellow -NoNewline
        $bloco += "`n[COLETA PARCIAL - fallback comando a comando]`n"
        foreach ($cmd in $Comandos) {
            $bloco += "`n### $cmd`n"
            try {
                $bloco += Get-ComandoUnico $ip $cmd
            } catch {
                $bloco += "[ERRO ao executar: $($_.Exception.Message)]`n"
            }
        }
        Write-Host " OK" -ForegroundColor Green
    }

    Add-Content -Path $ArquivoTxt -Value $bloco -Encoding UTF8
    Start-Sleep -Seconds $DelayEntreSwitches
}

# Rodape
$rodape = @"

================================================================================
 FIM DO INVENTARIO - $Planta
 Dispositivos processados : $($alhasCount = $alvos.Count)
 Falhas                    : $($falhas.Count)
$(if ($falhas.Count -gt 0) { $falhas | ForEach-Object { "  - $_" } })
================================================================================
"@
Add-Content -Path $ArquivoTxt -Value $rodape -Encoding UTF8

Remove-Item $ArquivoCmds -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "=== CONCLUIDO ===" -ForegroundColor Green
Write-Host "Relatorio: $ArquivoTxt"
if ($falhas.Count -gt 0) {
    Write-Host "Falhas ($($falhas.Count)):" -ForegroundColor Red
    $falhas | ForEach-Object { Write-Host "  - $_" }
}

# ------------------------- GERAR HTML (ETAPA 2.5) -----------------------------
# Chama o gerador de mapa HTML automaticamente
$htmlScript = Join-Path $PastaSaida "Gerar-MapaHtml.ps1"
if (Test-Path $htmlScript) {
    Write-Host ""
    Write-Host "Gerando mapa HTML..." -ForegroundColor Cyan
    & powershell -ExecutionPolicy Bypass -File $htmlScript -Planta $Planta -TxtPath $ArquivoTxt
}
