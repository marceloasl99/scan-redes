<#
================================================================================
 SSHHELPER.PS1 - Funcoes SSH + guardrails de seguranca (somente nativo Windows)
================================================================================
 - ssh.exe     : OpenSSH nativo do Windows (System32\OpenSSH), assinatura
                 Microsoft verificada antes do uso.
 - AskPass.exe : helper minimo compilado a partir de AskPass.cs (18 linhas).
                 Se nao existir, pede confirmacao explicita antes de rodar
                 csc.exe (tambem com assinatura Microsoft verificada).
 - known_hosts : salvo localmente na pasta do projeto/filial - NUNCA altera
                 %USERPROFILE%\.ssh\known_hosts.
 - PubkeyAuth  : desabilitada (-o PubkeyAuthentication=no) - NUNCA le chaves
                 privadas do usuario no Windows.
 - Allowlist   : apenas 'exit' ou comandos 'show ...' sem metacaracteres.
 - Nenhuma DLL ou programa de terceiros e usado.
 - Nenhuma variavel de ambiente global/usuario/maquina e modificada.
================================================================================
#>

function Test-MicrosoftSigned {
    param([Parameter(Mandatory)][string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath)) { return $false }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $FilePath -ErrorAction Stop
        return ($sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'O=Microsoft Corporation')
    } catch {
        return $false
    }
}

function Get-SshExePath {
    $p = Join-Path $env:WINDIR 'System32\OpenSSH\ssh.exe'
    if (-not (Test-Path -LiteralPath $p)) {
        throw "ssh.exe nativo nao encontrado em '$p'. Habilite o recurso 'OpenSSH Client' do Windows."
    }
    if (-not (Test-MicrosoftSigned -FilePath $p)) {
        throw "ssh.exe em '$p' nao possui assinatura Microsoft valida. Execucao abortada por seguranca."
    }
    return $p
}

function Test-ValidIpv4 {
    param([string]$Ip)
    if ([string]::IsNullOrWhiteSpace($Ip)) { return $false }
    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Ip.Trim(), [ref]$parsed)) { return $false }
    return ($parsed.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork -and $parsed.ToString() -eq $Ip.Trim())
}

function Test-ValidSshUser {
    param([string]$User)
    if ([string]::IsNullOrWhiteSpace($User)) { return $false }
    # Evita injecao de flags SSH (ex: -o ProxyCommand=...) e espacos/aspas
    if ($User.StartsWith('-')) { return $false }
    return ($User -match '^[A-Za-z0-9._\\@\-]{1,128}$')
}

function Test-ReadOnlyCommand {
    param([string]$Command)
    if ([string]::IsNullOrWhiteSpace($Command)) { return $false }
    $cmd = $Command.Trim()
    # Bloqueia qualquer metacaractere de shell/CLI ou quebra de linha
    if ($cmd -match '[;|&`$><\r\n"''(){}\\]') { return $false }
    if ($cmd -ceq 'exit') { return $true }
    # Allowlist estrita: somente um unico comando 'show ...'
    return ($cmd -match '^show\s+[A-Za-z0-9][A-Za-z0-9 _.,:/\-]*$')
}

function ConvertTo-SafeFileName {
    param([Parameter(Mandatory)][string]$Name)
    $clean = ($Name.Trim() -replace '[^A-Za-z0-9._\-]', '_') -replace '\.{2,}', '_'
    if ([string]::IsNullOrWhiteSpace($clean)) { return 'PLANTA' }
    return $clean
}

function ConvertFrom-IpRange {
    param(
        [Parameter(Mandatory)][string]$Inicio,
        [Parameter(Mandatory)][string]$Fim,
        [int]$MaxIps = 1024
    )
    if (-not (Test-ValidIpv4 $Inicio)) { throw "IpInicio invalido (esperado IPv4): '$Inicio'" }
    if (-not (Test-ValidIpv4 $Fim))    { throw "IpFim invalido (esperado IPv4): '$Fim'" }

    # GetAddressBytes() retorna big-endian; Windows/BitConverter usa little-endian
    $iniBytes = ([System.Net.IPAddress]::Parse($Inicio.Trim())).GetAddressBytes()
    $fimBytes = ([System.Net.IPAddress]::Parse($Fim.Trim())).GetAddressBytes()
    [array]::Reverse($iniBytes)
    [array]::Reverse($fimBytes)

    [uint64]$iniNum = [BitConverter]::ToUInt32($iniBytes, 0)
    [uint64]$fimNum = [BitConverter]::ToUInt32($fimBytes, 0)

    if ($fimNum -lt $iniNum) {
        throw "IpFim ($Fim) e menor que IpInicio ($Inicio)."
    }
    [uint64]$total = ($fimNum - $iniNum) + 1
    if ($total -gt [uint64]$MaxIps) {
        throw "Range muito grande ($total IPs). Limite de seguranca: $MaxIps IPs."
    }

    $ips = New-Object System.Collections.Generic.List[string]
    for ([uint64]$i = $iniNum; $i -le $fimNum; $i++) {
        $b = [BitConverter]::GetBytes([uint32]$i)
        [array]::Reverse($b)
        $ips.Add([System.Net.IPAddress]::new($b).ToString())
    }
    return $ips.ToArray()
}

# Verifica/compila AskPass.exe. NUNCA compila silenciosamente sem confirmacao
# (chamar csc.exe a partir do PowerShell pode gerar alerta em EDRs corporativos).
function Initialize-AskPass {
    param(
        [Parameter(Mandatory)][string]$WorkDir,
        [switch]$AutoConfirm
    )
    $exe = Join-Path $WorkDir 'AskPass.exe'
    $src = Join-Path $WorkDir 'AskPass.cs'

    if (Test-Path -LiteralPath $exe) {
        $hash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
        Write-Host "AskPass.exe existente (nao assinado, SHA256: $hash)" -ForegroundColor DarkGray
        return $exe
    }

    if (-not (Test-Path -LiteralPath $src)) {
        throw "AskPass.cs nao encontrado em '$WorkDir'."
    }

    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) {
        $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
    }
    if (-not (Test-Path -LiteralPath $csc)) {
        throw "csc.exe do .NET Framework nao encontrado neste Windows."
    }
    if (-not (Test-MicrosoftSigned -FilePath $csc)) {
        throw "csc.exe em '$csc' nao possui assinatura Microsoft valida. Compilacao abortada."
    }

    if (-not $AutoConfirm) {
        Write-Host ""
        Write-Host "AVISO: AskPass.exe ainda nao existe." -ForegroundColor Yellow
        Write-Host "Para autenticar no ssh.exe sem instalar programas, e preciso compilar:"
        Write-Host "  Fonte      : $src (18 linhas - apenas imprime SN_SSH_PASS)"
        Write-Host "  Compilador : $csc (assinatura Microsoft validada)"
        Write-Host "  Saida      : $exe (executavel local NAO assinado)"
        Write-Host "Nota: compilar .exe via PowerShell pode gerar alerta em EDR/antivirus." -ForegroundColor Yellow
        $resp = Read-Host "Deseja compilar AskPass.exe agora? (S/N)"
        if ($resp -notmatch '^[Ss]$') {
            throw "Compilacao de AskPass.exe cancelada pelo usuario."
        }
    }

    & $csc /nologo /target:exe "/out:$exe" "$src" | Out-Null
    if (-not (Test-Path -LiteralPath $exe)) {
        throw "Falha ao compilar AskPass.exe."
    }
    $hash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
    Write-Host "AskPass.exe compilado (SHA256: $hash)" -ForegroundColor Green
    return $exe
}

# Executa UM comando somente-leitura via ssh.exe e retorna saida + exit code.
# Nao altera variaveis de ambiente globais nem ~/.ssh/known_hosts do Windows.
function Invoke-SshCommand {
    param(
        [Parameter(Mandatory)][string]$Ip,
        [Parameter(Mandatory)][string]$User,
        [Parameter(Mandatory)][string]$Pass,
        [int]$Port = 22,
        [Parameter(Mandatory)][string]$Command,
        [int]$TimeoutSec = 30,
        [Parameter(Mandatory)][string]$AskPassExe,
        [Parameter(Mandatory)][string]$SshExe,
        [string]$KnownHostsPath = ''
    )

    if (-not (Test-ValidIpv4 $Ip)) {
        throw "IP invalido ou nao-IPv4: '$Ip'"
    }
    if (-not (Test-ValidSshUser $User)) {
        throw "Usuario SSH invalido (caracteres nao permitidos ou inicia com '-'): '$User'"
    }
    if ($Port -lt 1 -or $Port -gt 65535) {
        throw "Porta SSH invalida: $Port"
    }
    if (-not (Test-ReadOnlyCommand $Command)) {
        throw "Comando bloqueado pela politica read-only: '$Command'"
    }
    if ($TimeoutSec -lt 1 -or $TimeoutSec -gt 300) {
        throw "TimeoutSec fora do intervalo seguro (1-300): $TimeoutSec"
    }
    if (-not $KnownHostsPath) {
        $KnownHostsPath = Join-Path (Split-Path -Parent $AskPassExe) 'known_hosts'
    }
    if ($KnownHostsPath -match '["\r\n]') {
        throw "Caminho de known_hosts invalido."
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $SshExe
    $psi.Arguments = "-p $Port -T -o StrictHostKeyChecking=accept-new " +
                     "-o UserKnownHostsFile=`"$KnownHostsPath`" " +
                     "-o GlobalKnownHostsFile=NUL " +
                     "-o PubkeyAuthentication=no " +
                     "-o ConnectTimeout=10 " +
                     "-o ServerAliveInterval=15 -o ServerAliveCountMax=2 " +
                     "-o NumberOfPasswordPrompts=1 -o LogLevel=ERROR " +
                     "-- `"${User}@${Ip}`" `"$Command`""
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    # Variaveis de ambiente somente neste processo filho (nunca globais)
    $psi.EnvironmentVariables['SN_SSH_PASS']         = $Pass
    $psi.EnvironmentVariables['SSH_ASKPASS']         = $AskPassExe
    $psi.EnvironmentVariables['SSH_ASKPASS_REQUIRE'] = 'force'
    $psi.EnvironmentVariables['DISPLAY']             = 'localhost:0'

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $timedOut = $false
    $out = ''
    $err = ''
    $exitCode = -1

    try {
        [void]$p.Start()
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()

        $timedOut = -not $p.WaitForExit($TimeoutSec * 1000)
        if ($timedOut) {
            try { $p.Kill() } catch {}
            try { [void]$p.WaitForExit(3000) } catch {}
        } else {
            try { [void]$outTask.Wait(3000); [void]$errTask.Wait(3000) } catch {}
            $exitCode = $p.ExitCode
        }

        try { if ($outTask.IsCompleted) { $out = $outTask.Result } } catch {}
        try { if ($errTask.IsCompleted) { $err = $errTask.Result } } catch {}
    } finally {
        $p.Dispose()
    }

    return [pscustomobject]@{
        Output   = ($out + $err)
        ExitCode = if ($timedOut) { -1 } else { $exitCode }
        TimedOut = $timedOut
    }
}
