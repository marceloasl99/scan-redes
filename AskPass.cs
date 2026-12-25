// AskPass.exe - helper para SSH_ASKPASS do OpenSSH no Windows.
// Compilado em tempo de execucao pelo csc.exe do .NET Framework (nativo do Windows).
// Unica funcao: imprimir o conteudo da variavel de ambiente SN_SSH_PASS.
// Codigo 100% auditavel - nao faz nada alem disso.
using System;

internal static class AskPass
{
    private static int Main(string[] args)
    {
        string pass = Environment.GetEnvironmentVariable("SN_SSH_PASS");
        if (pass != null)
        {
            Console.Out.Write(pass);
        }
        return 0;
    }
}
