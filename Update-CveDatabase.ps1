<#
================================================================================
 UPDATE-CVE-DATABASE.PS1 - DOWNLOADS THE LOCAL CVE DATABASE
================================================================================
 Purpose: download the public vulnerability datasets used by the CVE analysis
 in Generate-NetworkMap.ps1, then refresh them periodically.

 Sources (public, no API key, read-only):
  1. CISA KEV  - catalog of vulnerabilities known to be exploited
                 https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json
  2. FIRST EPSS - estimated probability of exploitation in the next 30 days
                 https://epss.cyentia.com/epss_scores-current.csv.gz
  3. NVD API 2.0 - CVEs by keyword (Cisco IOS/XE/NX-OS/Catalyst,
                 FortiOS/FortiGate/Fortinet)
                 https://services.nvd.nist.gov/rest/json/cves/2.0

 Output in .\cve-db\ (gitignored):
  - kev.json      : raw KEV catalog
  - epss.csv      : decompressed cve,epss,percentile data
  - nvd-cves.json : filtered CVEs (description, CVSS, CPEs)

 NOTE: NVD allows about 5 requests per 30 seconds without an API key; this
 script respects that rate limit.
================================================================================
#>
param(
    [string]$CveDbDir = (Join-Path $PSScriptRoot "cve-db"),
    [int]$MaxPaginasPorQuery = 8,     # 2,000 CVEs/page; up to 16,000 per keyword
    [switch]$SkipNvd,               # download only KEV + EPSS (fast)
    [switch]$SkipEpss               # download only KEV + NVD
)

$ErrorActionPreference = "Stop"

# NVD search keywords covering Cisco IOS/XE/NX-OS switches and FortiGate/FortiOS
$NvdQueries = @(
    "Cisco IOS",
    "Cisco IOS XE",
    "Cisco NX-OS",
    "Cisco Catalyst",
    "FortiOS",
    "FortiGate",
    "Fortinet"
)

New-Item -ItemType Directory -Force -Path $CveDbDir | Out-Null

function Save-JsonFile([string]$Path, [object]$Obj) {
    $json = $Obj | ConvertTo-Json -Depth 10 -Compress
    [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
}

# Split a version into tokens (comma-separated) for CSV serialization so the
# analyzer does not need to run regexes while loading the database.
function Split-CveVersionTokens([string]$v) {
    if ([string]::IsNullOrWhiteSpace($v) -or $v -eq '*') { return "" }
    # Split at letter/digit transitions and non-alphanumeric characters.
    $raw = $v.ToLowerInvariant() -split '[^a-z0-9]+|(?<=[a-z])(?=\d)|(?<=\d)(?=[a-z])' |
           Where-Object { $_ }
    $sb = New-Object System.Text.StringBuilder
    foreach ($t in $raw) {
        $n = 0L
        if (-not [int64]::TryParse($t, [ref]$n)) { $t = $t.ToLowerInvariant() }
        if ($sb.Length -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append($t)
    }
    return $sb.ToString()
}

function Invoke-NvdQuery([string]$Keyword, [int]$MaxPages) {
    $all = New-Object System.Collections.Generic.List[object]
    $startIndex = 0
    $totalResults = [int]::MaxValue
    $page = 0

    while ($startIndex -lt $totalResults -and $page -lt $MaxPages) {
        $page++
        $url = "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=" +
               [uri]::EscapeDataString($Keyword) +
               "&resultsPerPage=2000&startIndex=$startIndex"

        $resp = $null
        for ($tent = 1; $tent -le 4; $tent++) {
            try {
                $resp = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 60 `
                        -Headers @{ "User-Agent" = "scan-it-ot-network-cve-updater" }
                break
            } catch {
                $code = $null
                if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
                if ($code -eq 429 -or $code -eq 403 -or $tent -eq 4) {
                    $espera = 35 * $tent
                    Write-Host "  NVD rate-limit/erro ($code) - aguardando ${espera}s..." -ForegroundColor Yellow
                    Start-Sleep -Seconds $espera
                }
                if ($tent -eq 4) { throw }
            }
        }

        $totalResults = [int]$resp.totalResults
        foreach ($v in $resp.vulnerabilities) {
            $c = $v.cve
            $desc = ""
            foreach ($d in $c.descriptions) {
                if ($d.lang -eq "en") { $desc = $d.value; break }
            }
            # Prefer CVSS v4.0, then v3.1, v3.0 and v2.0.
            $cvss = $null; $sev = "UNKNOWN"
            foreach ($mName in @("cvssMetricV40","cvssMetricV31","cvssMetricV30","cvssMetricV2")) {
                if ($c.metrics.PSObject.Properties.Name -contains $mName) {
                    $mm = $c.metrics.$mName | Select-Object -First 1
                    if ($mm -and $mm.cvssData) {
                        $bs = @($mm.cvssData.baseScore) | Select-Object -First 1
                        $cvss = if ($null -ne $bs) { [double]$bs } else { $null }
                        if ($mm.cvssData.PSObject.Properties.Name -contains "baseSeverity") {
                            $sv = @($mm.cvssData.baseSeverity) | Select-Object -First 1
                            $sev = if ($null -ne $sv) { [string]$sv } else { "UNKNOWN" }
                        } else {
                            if ($null -ne $cvss) {
                                if    ($cvss -ge 9)   { $sev = "CRITICAL" }
                                elseif ($cvss -ge 7) { $sev = "HIGH" }
                                elseif ($cvss -ge 4) { $sev = "MEDIUM" }
                                elseif ($cvss -ge 0.1) { $sev = "LOW" }
                                else { $sev = "NONE" }
                            }
                        }
                        break
                    }
                }
            }
            # Flatten all cpeMatch entries in the configurations.
            $cpeList = New-Object System.Collections.Generic.List[object]
            if ($c.configurations) {
                foreach ($cfg in $c.configurations) {
                    if (-not $cfg.nodes) { continue }
                    foreach ($node in $cfg.nodes) {
                        if (-not $node.cpeMatch) { continue }
                        foreach ($cm in $node.cpeMatch) {
                            if (-not $cm.vulnerable) { continue }
                            $crit = [uri]::UnescapeDataString([string]$cm.criteria)
                            # cpe:2.3:part:vendor:product:version:...
                            $parts = $crit -split ':'
                            if ($parts.Count -lt 6) { continue }
                            # Keep only CPEs relevant to switches/firewalls
                            # (Cisco IOS/NX-OS/Catalyst/WLC and Fortinet products).
                            $vn = ($parts[3].ToLowerInvariant() -replace '[^a-z0-9]', '')
                            $pn = ($parts[4].ToLowerInvariant() -replace '[^a-z0-9]', '')
                            if ($vn -ne 'cisco' -and $vn -ne 'fortinet') { continue }
                            if ($vn -eq 'cisco' -and $pn -notmatch '^(iosxe|ios$|ciscoios|nxos|nexus|catos|aironet|wireless|wlc|airct)') { continue }
                            if ($vn -eq 'fortinet' -and $pn -notmatch '^(fortios|fortigate|sdwan)') { continue }
                            $cpeList.Add([pscustomobject]@{
                                Part                  = $parts[2]
                                Vendor                = $parts[3]
                                Product               = $parts[4]
                                Version               = $parts[5]
                                VerTok                = Split-CveVersionTokens $parts[5]
                                SIncTok               = Split-CveVersionTokens $cm.versionStartIncluding
                                SEctTok               = Split-CveVersionTokens $cm.versionStartExcluding
                                EIncTok               = Split-CveVersionTokens $cm.versionEndIncluding
                                EExcTok               = Split-CveVersionTokens $cm.versionEndExcluding
                                HasRange              = [bool]($cm.versionStartIncluding -or $cm.versionStartExcluding -or
                                                                     $cm.versionEndIncluding -or $cm.versionEndExcluding)
                            })
                        }
                    }
                }
            }
            $all.Add([pscustomobject]@{
                Id          = $c.id
                Published   = $c.published
                Description = $desc
                Cvss        = $cvss
                Severity    = $sev
                Cpes        = $cpeList.ToArray()
            })
        }
        Write-Host ("  '{0}': pagina {1} - {2} CVEs (total {3})" -f $Keyword, $page, $resp.vulnerabilities.Count, $totalResults)
        $startIndex += 2000
        if ($startIndex -lt $totalResults) { Start-Sleep -Seconds 6 }  # rate limit sem API key
    }
    return $all
}

Write-Host "=== UPDATE-CVE-DATABASE -> $CveDbDir ===" -ForegroundColor Cyan

# ---------- 1) CISA KEV ----------
$kevPath = Join-Path $CveDbDir "kev.json"
try {
    Write-Host "Downloading CISA KEV..."
    $kev = Invoke-RestMethod -Uri "https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json" -TimeoutSec 60
    Save-JsonFile $kevPath $kev
    Write-Host ("  KEV: {0} known exploited vulnerabilities" -f $kev.vulnerabilities.Count) -ForegroundColor Green
} catch {
    Write-Host "  FALHA no KEV: $($_.Exception.Message)" -ForegroundColor Red
}

# ---------- 2) FIRST EPSS ----------
if (-not $SkipEpss) {
    $epssPath = Join-Path $CveDbDir "epss.csv"
    try {
        Write-Host "Downloading FIRST EPSS (this may take a while)..."
        $gzPath = "$epssPath.gz"
        Invoke-WebRequest -Uri "https://epss.cyentia.com/epss_scores-current.csv.gz" -OutFile $gzPath -TimeoutSec 300
        # Decompress gzip to CSV.
        $inStream  = [IO.File]::OpenRead($gzPath)
        $gzStream  = New-Object IO.Compression.GzipStream($inStream, [IO.Compression.CompressionMode]::Decompress)
        $outStream = [IO.File]::Create($epssPath)
        $gzStream.CopyTo($outStream)
        $outStream.Close(); $gzStream.Close(); $inStream.Close()
        Remove-Item $gzPath -Force
        $linhas = (Get-Content $epssPath | Measure-Object -Line).Lines
        Write-Host "  EPSS: $linhas CVEs with scores" -ForegroundColor Green
    } catch {
        Write-Host "  EPSS download failed: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# ---------- 3) NVD (keywordSearch) ----------
$nvdPath = Join-Path $CveDbDir "nvd-cves.json"
if (-not $SkipNvd) {
    $mapa = [ordered]@{}
    foreach ($q in $NvdQueries) {
        Write-Host "Consultando NVD: '$q'..."
        try {
            $res = Invoke-NvdQuery -Keyword $q -MaxPages $MaxPaginasPorQuery
            foreach ($c in $res) { $mapa[$c.Id] = $c }
        } catch {
            Write-Host "  NVD query '$q' failed: $($_.Exception.Message)" -ForegroundColor Red
        }
        Start-Sleep -Seconds 6
    }
    $lista = @($mapa.Values)
    Save-JsonFile $nvdPath $lista
    Write-Host ("  NVD: saved {0} unique CVEs to nvd-cves.json" -f $lista.Count) -ForegroundColor Green

    # Lightweight CSV for the HTML report parser (CPEs serialized as text
    # with precomputed version tokens for faster loading).
    $csvRows = foreach ($c in $lista) {
        $cpesStr = ($c.Cpes | ForEach-Object {
            "$($_.Part)|$($_.Vendor)|$($_.Product)|$($_.VerTok)|$($_.SIncTok)|$($_.SEctTok)|$($_.EIncTok)|$($_.EExcTok)|$($_.HasRange)"
        }) -join ';;'
        [pscustomobject]@{
            Id = $c.Id; Published = $c.Published; Description = $c.Description
            Cvss = $c.Cvss; Severity = $c.Severity; Cpes = $cpesStr
        }
    }
    $nvdCsv = Join-Path $CveDbDir "nvd-cves.csv"
    $csvRows | Export-Csv -LiteralPath $nvdCsv -NoTypeInformation -Encoding UTF8
    Write-Host "  NVD: also saved to nvd-cves.csv (fast format for the report)" -ForegroundColor Green

    # Filter EPSS to CVEs of interest (NVD + KEV).
    $epssFull = Join-Path $CveDbDir "epss.csv"
    $epssFilt = Join-Path $CveDbDir "epss-filtered.csv"
    if ((Test-Path -LiteralPath $epssFull) -and $lista.Count -gt 0) {
        $idsUteis = @{}
        foreach ($c in $lista) { $idsUteis[$c.Id] = $true }
        try {
            $kevTmp = Get-Content -LiteralPath $kevPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($v in @($kevTmp.vulnerabilities)) { if ($v.cveID) { $idsUteis[$v.cveID] = $true } }
        } catch {}
        $kept = 0
        $sr = [IO.File]::CreateText($epssFilt)
        try {
            $sr.WriteLine("cve,epss,percentile")
            Get-Content -LiteralPath $epssFull -Encoding UTF8 | Select-Object -Skip 1 | ForEach-Object {
                $p = $_ -split ','
                if ($p.Count -ge 2 -and $idsUteis.ContainsKey($p[0].Trim())) {
                    $sr.WriteLine($_); $kept++
                }
            }
        } finally { $sr.Close() }
        Write-Host "  Filtered EPSS: $kept CVEs -> epss-filtered.csv" -ForegroundColor Green
    }
}

# Compile the fast CveIndex.exe engine (Microsoft csc.exe + VisualBasic for CSV).
$srcCs = Join-Path $PSScriptRoot "CveIndex.cs"
$dstExe = Join-Path $CveDbDir "CveIndex.exe"
if ((Test-Path -LiteralPath $srcCs) -and -not (Test-Path -LiteralPath $dstExe)) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) {
        $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
    }
    $vbDll = Join-Path (Split-Path $csc) 'Microsoft.VisualBasic.dll'
    if ((Test-Path -LiteralPath $csc) -and (Test-Path -LiteralPath $vbDll)) {
        Write-Host "Compiling CveIndex.exe (fast matching engine)..."
        & $csc /nologo /target:exe "/out:$dstExe" "/r:$vbDll" "$srcCs" | Out-Null
        if (Test-Path -LiteralPath $dstExe) {
            Write-Host "  CveIndex.exe compiled successfully." -ForegroundColor Green
        } else {
            Write-Warning "Failed to compile CveIndex.exe; the report will use the slower PowerShell engine."
        }
    }
}

Write-Host ""
Write-Host "Done. The next HTML report will use the database automatically." -ForegroundColor Green
Write-Host "Tip: run this script periodically (weekly or monthly) to refresh CVE data." -ForegroundColor Cyan
