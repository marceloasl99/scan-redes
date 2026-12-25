<#
================================================================================
 SSHHELPER.PS1 - funcoes auxiliares de SSH usando SOMENTE binarios Microsoft
================================================================================
 - ssh.exe   : OpenSSH nativo do Windows (System32\OpenSSH)
 - AskPass.exe: compilado em runtime pelo csc.exe do .NET Framework a partir
                do AskPass.cs (codigo aberto, na raiz do projeto)
 - Nenhuma DLL ou programa de terceiros e usado.

 Variaveis de ambiente usadas por processo (nunca globais):
   SN_SSH_PASS          : senha (passada apenas ao processo ssh.exe)
   SSH_ASKPASS          : caminho do AskPass.exe
   SSH_ASKPASS_REQUIRE  : force  (forca uso do askpass mesmo com TTY)
   DISPLAY              : dummy, exigido pelo OpenSSH para ativar askpass
================================================================================
#>

function Get-SshExePath {
    $p = "$env:WINDIR\System32\OpenSSH\ssh.exe"
    if (Test-Path $p) { return $p }
    return 'ssh.exe'
}

# Compila AskPass.exe se ainda nao existir. Retorna o caminho do exe.
function Initialize-AskPass {
    param([string]$WorkDir)
    $exe = Join-Path $WorkDir 'AskPass.exe'
    if (Test-Path $exe) { return $exe }

    $src = Join-Path $WorkDir 'AskPass.cs'
    if (-not (Test-Path $src)) { throw "AskPass.cs nao encontrado em $WorkDir" }

    $csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    if (-not (Test-Path $csc)) { $csc = "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
    if (-not (Test-Path $csc)) { throw "csc.exe do .NET Framework nao encontrado neste Windows" }

    & $csc /nologo /target:exe "/out:$exe" "$src" | Out-Null
    if (-not (Test-Path $exe)) { throw "Falha ao compilar AskPass.exe" }
    return $exe
}

# Executa UM comando remoto via ssh.exe e retorna saida + exit code.
# Nao deixa a senha em variavel de ambiente global - apenas no processo filho.
function Invoke-SshCommand {
    param(
        [string]$Ip,
        [string]$User,
        [string]$Pass,
        [int]$Port = 22,
        [string]$Command = '',
        [int]$TimeoutSec = 30,
        [string]$AskPassExe,
        [string]$SshExe
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $SshExe
    $psi.Arguments = "-p $Port -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 " +
                    "-o NumberOfPasswordPrompts=1 -o LogLevel=ERROR " +
                    "`"${User}@${Ip}`" `"$Command`""
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    # Variaveis de ambiente somente neste processo
    $psi.EnvironmentVariables['SN_SSH_PASS']         = $Pass
    $psi.EnvironmentVariables['SSH_ASKPASS']         = $AskPassExe
    $psi.EnvironmentVariables['SSH_ASKPASS_REQUIRE'] = 'force'
    $psi.EnvironmentVariables['DISPLAY']             = 'localhost:0'

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    [void]$p.Start()

    # Le saida de forma assincrona para evitar deadlock de buffer
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()

    $timedOut = -not $p.WaitForExit($TimeoutSec * 1000)
    if ($timedOut) {
        try { $p.Kill() } catch {}
        try { $p.WaitForExit(3000) } catch {}
    } else {
        # garante que as tasks de leitura terminem
        try { [void]$outTask.Wait(3000); [void]$errTask.Wait(3000) } catch {}
    }

    $out = ''
    $err = ''
    try { $out = $outTask.Result } catch {}
    try { $err = $errTask.Result } catch {}

    return [pscustomobject]@{
        Output   = ($out + $err)
        ExitCode = if ($timedOut) { -1 } else { $p.ExitCode }
        TimedOut = $timedOut
    }
}
