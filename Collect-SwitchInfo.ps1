<#
================================================================================
 ETAPA 2 - COLETA DE INFORMACOES DOS SWITCHES CISCO (SSH USUARIO/SENHA)
================================================================================
 Objetivo: conectar via SSH em cada switch vivo (descoberto na Etapa 1) e
 coletar TODA informacao possivel via comandos 'show'/'display', salvando
 tudo em um unico arquivo .txt organizado por equipamento.

 PRE-REQUISITOS:
  - Ter rodado a Etapa 1 (Scan-Switches.ps1) - este script le o CSV gerado.
  - DLLs do SSH.NET na pasta .\lib\ (ja vem no projeto - nada e instalado).
  - Mesma configuracao (planta, usuario) da Etapa 1.

 RESULTADO:
  - Inventario_<PLANTA>.txt   -> relatorio completo organizado
  - MapaRede_<PLANTA>.html    -> gerado automaticamente ao final (visao 2D)

 COMO USAR:
  1. Edite o bloco CONFIGURACAO abaixo (mantenha igual ao da Etapa 1).
  2. Rode:  powershell -ExecutionPolicy Bypass -File .\Collect-SwitchInfo.ps1
  3. Digite a senha quando pedido (uma vez, vale para todos).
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

# Tempo limite por comando SSH (segundos)
$TimeoutComando = 30

# Intervalo entre dispositivos (segundos) - educado com o equipamento
$DelayEntreSwitches = 1

# ============================ FIM DA CONFIGURACAO ==============================

$ErrorActionPreference = "Stop"
$PastaSaida = $PSScriptRoot
$LibPath    = Join-Path $PastaSaida "lib"
$ArquivoTxt = Join-Path $PastaSaida "Inventario_$Planta.txt"
$CsvEntrada = Join-Path $PastaSaida "Switches_Alive_$Planta.csv"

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
    $info.Timeout = [TimeSpan]::FromSeconds(10)
    $client = New-Object Renci.SshNet.SshClient($info)
    $client.Connect()
    return $client
}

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

    $bloco = @"

--------------------------------------------------------------------------------
 DISPOSITIVO $indice DE $($alvos.Count)
 IP        : $ip
 Ping      : $($dev.Ping)
 SshOk     : $($dev.SshOk)
 Coletado  : $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
--------------------------------------------------------------------------------
"@

    $client = $null
    try {
        $client = Connect-SshSwitch $ip

        # Desativa o pager do IOS para nao travar esperando '----- More -----'
        try {
            $c0 = $client.CreateCommand("terminal length 0")
            [void]$c0.Execute()
        } catch {}

        $comandosOk = 0
        $comandosFalha = 0
        foreach ($cmd in $Comandos) {
            try {
                $c = $client.CreateCommand($cmd)
                $out = $c.Execute()
                $bloco += "`n### $cmd`n" + ($out | Out-String)
                $comandosOk++
            } catch {
                $bloco += "`n### $cmd`n[ERRO ao executar: $($_.Exception.Message)]`n"
                $comandosFalha++
            }
        }

        Write-Host " OK ($comandosOk comandos, $comandosFalha falhas)" -ForegroundColor Green
        if ($comandosFalha -gt 0) { $falhas += "$ip : $comandosFalha comando(s) com erro" }
    } catch {
        $bloco += "`n[ERRO] Falha ao conectar/executar: $($_.Exception.Message)`n"
        $falhas += "$ip : $($_.Exception.Message)"
        Write-Host " FALHOU" -ForegroundColor Red
    } finally {
        if ($client) { try { $client.Disconnect() } catch {} }
    }

    Add-Content -Path $ArquivoTxt -Value $bloco -Encoding UTF8
    Start-Sleep -Seconds $DelayEntreSwitches
}

# Rodape
$rodape = @"

================================================================================
 FIM DO INVENTARIO - $Planta
 Dispositivos processados : $($alvos.Count)
 Falhas                    : $($falhas.Count)
$(if ($falhas.Count -gt 0) { $falhas | ForEach-Object { "  - $_" } })
================================================================================
"@
Add-Content -Path $ArquivoTxt -Value $rodape -Encoding UTF8

Write-Host ""
Write-Host "=== CONCLUIDO ===" -ForegroundColor Green
Write-Host "Relatorio: $ArquivoTxt"
if ($falhas.Count -gt 0) {
    Write-Host "Falhas ($($falhas.Count)):" -ForegroundColor Red
    $falhas | ForEach-Object { Write-Host "  - $_" }
}

# ------------------------- GERAR HTML (ETAPA 2.5) -----------------------------
$htmlScript = Join-Path $PastaSaida "Gerar-MapaHtml.ps1"
if (Test-Path $htmlScript) {
    Write-Host ""
    Write-Host "Gerando mapa HTML..." -ForegroundColor Cyan
    & powershell -ExecutionPolicy Bypass -File $htmlScript -Planta $Planta -TxtPath $ArquivoTxt
}

$SshPass = $null; $secPass = $null
