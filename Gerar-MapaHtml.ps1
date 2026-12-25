<#
================================================================================
 GERADOR DE MAPA HTML 2D - SEMI-PRONTO PARA O COPILOT REFINAR
================================================================================
 Le o Inventario_<PLANTA>.txt gerado pela Etapa 2 e gera um
 MapaRede_<PLANTA>.html na mesma pasta do .txt (ou em -OutputDir), com:

  - Cabecalho com nome da planta e data
  - Cards por dispositivo (IP, hostname, versao, uptime, contagem de VLANs)
  - Content-Security-Policy restritiva (nao carrega nada externo, sem JS)
  - Todos os campos escapados com HtmlEncode (protecao contra XSS)

 Uso:
  powershell -File .\Gerar-MapaHtml.ps1 -Planta "MATRIZ" -TxtPath ".\filiais\MATRIZ\Inventario_MATRIZ.txt"
================================================================================
#>
param(
    [string]$Planta = "MATRIZ",
    [string]$TxtPath = "",
    [string]$OutputDir = ""
)

$ErrorActionPreference = "Stop"

function ConvertTo-SafeFileNameLocal([string]$Name) {
    $clean = ($Name.Trim() -replace '[^A-Za-z0-9._\-]', '_') -replace '\.{2,}', '_'
    if ([string]::IsNullOrWhiteSpace($clean)) { return 'PLANTA' }
    return $clean
}

function Html-Encode([string]$s) {
    if (-not $s) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($s)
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

# ------------------------- Extrai dispositivos do TXT --------------------------
$blocos = [regex]::Matches($txt, "(?ms)^ DISPOSITIVO\s+\d+\s+DE\s+\d+.*?(?=^ DISPOSITIVO\s+\d+\s+DE\s+\d+|\z)")

$dispositivos = @()
$devIndex = 0
foreach ($b in $blocos) {
    $devIndex++
    $bloco = $b.Value
    $ip    = if ($bloco -match "IP\s*:\s*([\d\.]+)") { $Matches[1] } else { "?" }
    $sshOk = if ($bloco -match "SshOk\s+:\s+(\w+)") { $Matches[1] } else { "?" }

    # hostname: tenta 'hostname ...', '<host> uptime is ...' ou prompt '<host>#'
    $hostname = ""
    if ($bloco -match "(?im)^hostname\s+([A-Za-z0-9._\-]+)") { $hostname = $Matches[1] }
    if (-not $hostname -and $bloco -match "(?m)^([A-Za-z0-9._\-]+)\s+uptime is\b") { $hostname = $Matches[1] }
    if (-not $hostname -and $bloco -match "(?m)^([A-Za-z0-9._\-]+)\s*#") { $hostname = $Matches[1] }

    # versao
    $versao = ""
    if ($bloco -match "(?i)(Cisco IOS Software[^\r\n]*)") { $versao = $Matches[1].Trim() }
    if (-not $versao -and $bloco -match '(?i)System image file is "([^"]+)"') { $versao = $Matches[1].Trim() }

    # uptime
    $uptime = ""
    if ($bloco -match "(?i)uptime is ([^\r\n]+)") { $uptime = $Matches[1].Trim() }

    # vlans: conta linhas iniciando com ID numerico dentro da secao 'show vlan brief'
    $vlanCount = ""
    if ($bloco -match "(?s)###\s+show vlan brief\s*\r?\n(.*?)(?=\r?\n###\s+|\z)") {
        $sec = $Matches[1]
        $vlanCount = [string]([regex]::Matches($sec, "(?m)^\s*\d+\s+")).Count
    }

    # erros recentes no log (linhas %FACILITY-SEV-MNEMONIC)
    $alertas = @([regex]::Matches($bloco, "(?m)^%\w+-\w+.*") | ForEach-Object { $_.Value.Trim() })

    # lista de secoes 'show' coletadas
    $secoes = @([regex]::Matches($bloco, "(?m)^###\s+(show [^\r\n]+)$") | ForEach-Object { $_.Groups[1].Value.Trim() })

    $dispositivos += [PSCustomObject]@{
        Index    = $devIndex
        Ip       = $ip
        Hostname = $hostname
        Versao   = $versao
        Uptime   = $uptime
        Vlans    = $vlanCount
        SshOk    = $sshOk
        Alertas  = $alertas
        Secoes   = $secoes
    }
}

if (-not $dispositivos) {
    Write-Host "AVISO: nenhum bloco 'DISPOSITIVO' encontrado no TXT - gerando HTML basico." -ForegroundColor Yellow
}

# ------------------------------- Monta HTML -----------------------------------
$plantaHtml = Html-Encode $Planta
$txtNomeHtml = Html-Encode (Split-Path -Leaf $TxtPath)

$cards = foreach ($d in $dispositivos) {
    $alertasHtml = ""
    if ($d.Alertas.Count -gt 0) {
        $alertasHtml = '<div class="alertas"><strong>Alertas no log:</strong><ul>' +
            (($d.Alertas | Select-Object -First 10 | ForEach-Object { "<li>$(Html-Encode $_)</li>" }) -join "") +
            '</ul></div>'
    }
    $secoesHtml = ($d.Secoes | ForEach-Object { "<li><code>$(Html-Encode $_)</code></li>" }) -join ""

    @"
    <div class="card">
      <div class="card-header">
        <span class="hostname">$(Html-Encode $d.Hostname)</span>
        <span class="ip">$(Html-Encode $d.Ip)</span>
      </div>
      <div class="card-body">
        <p><strong>Versao:</strong> $(Html-Encode $d.Versao)</p>
        <p><strong>Uptime:</strong> $(Html-Encode $d.Uptime)</p>
        <p><strong>VLANs detectadas:</strong> $(Html-Encode $d.Vlans)</p>
        <details><summary>Comandos coletados ($($d.Secoes.Count))</summary><ul>$secoesHtml</ul></details>
        $alertasHtml
      </div>
    </div>
"@
}

# SVG de topologia basica: dispositivos em circulo
$svgCirculos = ""
if ($dispositivos.Count -gt 0) {
    $cx, $cy, $raio = 300, 200, 140
    foreach ($d in $dispositivos) {
        $ang = 2 * [Math]::PI * ($d.Index - 1) / $dispositivos.Count - [Math]::PI / 2
        $x = $cx + $raio * [Math]::Cos($ang)
        $y = $cy + $raio * [Math]::Sin($ang)
        $label = if ($d.Hostname) { $d.Hostname } else { $d.Ip }
        $svgCirculos += "<circle cx='$([math]::Round($x,1))' cy='$([math]::Round($y,1))' r='34' fill='#1a5276' stroke='#aed6f1'/>"
        $svgCirculos += "<text x='$([math]::Round($x,1))' y='$([math]::Round($y+4,1))' fill='white' font-size='10' text-anchor='middle'>$(Html-Encode $label)</text>"
        $svgCirculos += "<text x='$([math]::Round($x,1))' y='$([math]::Round($y+16,1))' fill='#aed6f1' font-size='9' text-anchor='middle'>$(Html-Encode $d.Ip)</text>"
        $svgCirculos += "<line x1='$cx' y1='$cy' x2='$([math]::Round($x,1))' y2='$([math]::Round($y,1))' stroke='#5d6d7e' stroke-dasharray='4'/>"
    }
    $svgCirculos += "<circle cx='$cx' cy='$cy' r='46' fill='#922b21' stroke='#f1948a'/>"
    $svgCirculos += "<text x='$cx' y='$($cy-2)' fill='white' font-size='11' text-anchor='middle'>CORE</text>"
    $svgCirculos += "<text x='$cx' y='$($cy+12)' fill='#f1948a' font-size='9' text-anchor='middle'>$($dispositivos.Count) switch(es)</text>"
}

$html = @"
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="UTF-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline';">
<title>Mapa de Rede - $plantaHtml</title>
<style>
  body { font-family: 'Segoe UI', Arial, sans-serif; background: #0f1419; color: #e8e8e8; margin: 0; padding: 20px; }
  h1 { color: #aed6f1; border-bottom: 2px solid #1a5276; padding-bottom: 8px; }
  h2 { color: #85c1e9; }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(340px, 1fr)); gap: 15px; margin-top: 20px; }
  .card { background: #1c2833; border: 1px solid #2e4053; border-radius: 8px; overflow: hidden; }
  .card-header { background: #1a5276; padding: 10px 14px; display: flex; justify-content: space-between; gap: 10px; }
  .hostname { font-weight: bold; font-size: 15px; }
  .ip { font-family: Consolas, monospace; color: #d6eaf8; }
  .card-body { padding: 12px 14px; font-size: 13px; }
  .card-body p { margin: 4px 0; }
  details { margin-top: 8px; }
  summary { cursor: pointer; color: #85c1e9; }
  .alertas { margin-top: 10px; background: #4a235a; border-radius: 6px; padding: 8px 12px; font-size: 12px; }
  .alertas ul { margin: 6px 0 0; padding-left: 18px; }
  svg.topologia { background: #1c2833; border-radius: 8px; margin-top: 20px; width: 100%; max-width: 700px; }
  code { background: #0f1419; padding: 1px 5px; border-radius: 3px; font-size: 11px; }
  .nota { background: #2e4053; border-left: 4px solid #f39c12; padding: 12px 16px; margin: 20px 0; border-radius: 4px; font-size: 13px; }
</style>
</head>
<body>
<h1>Mapa de Rede - $plantaHtml</h1>
<p>Gerado em $(Get-Date -Format "dd/MM/yyyy HH:mm") &middot; $($dispositivos.Count) dispositivo(s) coletado(s)</p>

<div class="nota">
  <strong>Para o Copilot:</strong> use este HTML + o arquivo <code>$txtNomeHtml</code>
  para refinar o diagrama. Insira tambem os dados do FortiGate (firewall) e os
  detalhes de enderecamento IP para gerar o diagrama 3D final com topologia,
  VLANs, trunks e dependencias IT/OT.
</div>

<h2>Visao geral (2D)</h2>
<svg class="topologia" viewBox="0 0 600 400" xmlns="http://www.w3.org/2000/svg">
  <rect width="600" height="400" fill="#1c2833" rx="8"/>
  $svgCirculos
  <text x="300" y="385" fill="#5d6d7e" font-size="11" text-anchor="middle">Layout automatico - refinar com Copilot</text>
</svg>

<h2>Dispositivos</h2>
<div class="grid">
$($cards -join "`n")
</div>
</body>
</html>
"@

Set-Content -LiteralPath $ArquivoHtml -Value $html -Encoding UTF8

Write-Host "HTML gerado: $ArquivoHtml" -ForegroundColor Green
Write-Host "Dispositivos mapeados: $($dispositivos.Count)"
