# scan-redes

Ferramenta em PowerShell para **inventario e mapeamento de redes industriais e de TI (IT/OT)** em plantas/filiais, focada em switches **Cisco** e firewalls **FortiGate**.

O objetivo e gerar, de forma automatizada e somente-leitura, um relatorio completo da rede (texto + mapa HTML 2D semi-pronto) que serve de base para o Copilot refinar em um diagrama 3D final com topologia, VLANs, trunks, IPs e dependencias IT/OT.

---

## Comandos (sequencia de execucao)

### Fluxo recomendado: coletor unico (todas as filiais)

Copie a pasta do projeto para o computador uma unica vez. Estrutura:

```
scan-redes\
  Rodar-Coleta.bat      <- duplo-clique aqui
  Coletar-Rede.ps1
  SshHelper.ps1         <- funcoes SSH (nao apagar)
  AskPass.cs            <- fonte do helper de senha (nao apagar)
  AskPass.exe           <- gerado automaticamente na 1a execucao
  Gerar-MapaHtml.ps1
  filiais\
    FILIAL_01\config.ps1   <- uma pasta por filial
    FILIAL_02\config.ps1
```

```powershell
# 1) NAO precisa instalar NADA - o SSH usa o ssh.exe nativo do Windows
#    (System32\OpenSSH) + AskPass.exe compilado na hora pelo csc.exe
#    do .NET Framework (binario Microsoft, ja presente no Server 2025)

# 2) Criar uma pasta por filial em .\filiais\, cada uma com um config.ps1
#    (copie filiais\EXEMPLO_A\config.ps1 e ajuste Planta, IpInicio, IpFim)

# 3) Executar o coletor - duplo-clique em Rodar-Coleta.bat
#    ou manualmente:
powershell -ExecutionPolicy Bypass -File .\Coletar-Rede.ps1
```

O coletor pede **usuario e senha SSH uma unica vez** e processa todas as filiais: scan (ping + login) e coleta dos `show` com **4 switches em paralelo**. Saidas (`Inventario_<PLANTA>.txt`, `MapaRede_<PLANTA>.html`, `Switches_Alive_<PLANTA>.csv`) sao gravadas dentro da pasta de cada filial.

### Fluxo alternativo: scripts individuais por filial

```powershell
powershell -ExecutionPolicy Bypass -File .\Scan-Switches.ps1      # Etapa 1
powershell -ExecutionPolicy Bypass -File .\Collect-SwitchInfo.ps1 # Etapa 2
```

> **Antes de rodar:** no fluxo do coletor, configure cada filial em `filiais\<NOME>\config.ps1` (`$Planta`, `$IpInicio`, `$IpFim`, `$SshPort`). Nos scripts individuais, edite o bloco `CONFIGURACAO` — o `$Planta` deve ser identico entre Etapa 1 e 2.
>
> Na execucao, o script pede a **senha SSH** — no coletor, uma vez para todas as filiais; nos scripts individuais, uma vez por script. A senha nao fica salva em arquivo.

### O que cada passo gera

| Passo | Arquivo gerado | Conteudo |
|---|---|---|
| Etapa 1 | `Switches_Alive_<PLANTA>.csv` | IP, ping OK/FAIL, login SSH OK/FAIL de cada IP do range |
| Etapa 2 | `Inventario_<PLANTA>.txt` | Todos os comandos `show` de todos os switches, organizados por dispositivo |
| Etapa 2 (auto) | `MapaRede_<PLANTA>.html` | Relatorio 2D interativo offline e **bilingue (PT-BR / EN)** com 10 abas filtraveis (Topologia SVG CDP/LLDP, Caminhos/Rotas/STP, VLANs, Trunks/EtherChannel, Portas, Erros/Alertas, Logs, IPs/ARP/Seguranca, Inventario HW e Dados Brutos `show`) |
| Manual | FortiGate `.txt` / `.conf` | Saida dos comandos de `FortiGate-CLI-Comandos.txt` |

### Proximo passo (fora do script)

Envie ao Copilot: `Inventario_<PLANTA>.txt` + `MapaRede_<PLANTA>.html` + saidas do FortiGate e peca para refinar o diagrama 3D com IPs, VLANs e topologia IT/OT.

---

## Explicacao detalhada

### Arquitetura

```
Etapa 1                          Etapa 2                         Pos-processamento
┌──────────────────┐   CSV    ┌──────────────────────┐   TXT   ┌──────────────────┐
│ Scan-Switches    │ ──────►  │ Collect-SwitchInfo   │ ─────► │ Gerar-MapaHtml   │
│ ping + login SSH │ Switches│ ~45 comandos 'show'  │ Invent│ HTML 2D + cards  │
│ _Alive_<P>.csv   │  _Alive  │ _<P>.txt             │ ario  │ MapaRede_<P>.html│
└──────────────────┘          └──────────────────────┘        └──────────────────┘
```

| Arquivo | Funcao |
|---|---|
| `Scan-Switches.ps1` | Varre o range de IPs: ping (ICMP) + teste de login SSH usuario/senha. Gera `Switches_Alive_<PLANTA>.csv` |
| `Collect-SwitchInfo.ps1` | Conecta via SSH em cada switch vivo e executa ~45 comandos `show` somente-leitura. Consolida em `Inventario_<PLANTA>.txt` e chama o gerador de HTML |
| `Gerar-MapaHtml.ps1` | Le o `.txt` e gera `MapaRede_<PLANTA>.html` offline e bilingue (`PT-BR` / `EN`, parametro opcional `-Lang pt\|en`) com 10 abas e filtros por switch, severidade, status, erros, logs, VLANs, trunks, caminhos/rotas, ARP e dados brutos `show` |
| `FortiGate-CLI-Comandos.txt` | Lista de comandos CLI do FortiGate para coleta manual (usuario/senha no proprio equipamento) |

### Pre-requisitos

- Windows Server 2025 (ou Windows 10/11) com PowerShell 5.1+ e .NET Framework
- **Nada precisa ser instalado** — usa somente binarios Microsoft nativos com assinatura verificada: `ssh.exe` (OpenSSH inbox) e `csc.exe` (.NET Framework, mediante confirmacao) para compilar o `AskPass.exe`
- O `AskPass.exe` (nao assinado) e gerado a partir do `AskPass.cs` (18 linhas, codigo aberto no repo) e tem seu SHA-256 exibido para auditoria/allowlist com SecOps
- A coleta e **100% somente-leitura**: allowlist estrita bloqueia qualquer comando que nao seja `exit` ou `show ...` sem metacaracteres nos switches; no FortiGate, somente comandos `get`/`show`/`diagnose` de leitura
- **Isolamento no Windows:** usa `known_hosts` local na pasta da filial (nao toca em `%USERPROFILE%\.ssh\`), desabilita chaves privadas (`PubkeyAuthentication=no`), nao altera variaveis de ambiente globais e limpa a senha em `finally`
- **Visibilidade / EDR:** nenhum script pode garantir 0 alertas em EDRs corporativos (varredura de IPs, SSH e compilacao via `csc.exe` podem gerar alertas). Alinhe com o SOC/seguranca antes de rodar em producao
- Usuario SSH valido nos switches com privilegio de leitura
- `ip ssh` habilitado nos switches e porta 22 liberada na rede
- Permissao de leitura na rede (trafego passa por firewalls/ACLs)

### O que e coletado de cada switch

Comandos `show` executados (todos somente-leitura):

- **Versao/identidade:** `show version`, `show inventory`, `show boot`, `show license all`, `show redundancy`
- **VLANs/IPs:** `show vlan brief`, `show vlan`, `show interfaces status`, `show ip interface brief`, `show ip route`, `show ip arp`
- **Portas/trunks/EtherChannel:** `show interfaces description`, `show interfaces trunk`, `show interfaces switchport`, `show etherchannel summary`, `show lacp neighbor`, `show port-channel summary`
- **Spanning Tree:** `show spanning-tree summary`, `show spanning-tree detail`, `show spanning-tree inconsistentports`, `show spanning-tree mst configuration`
- **Topologia (CDP/LLDP):** `show cdp neighbors detail`, `show cdp traffic`, `show lldp neighbors detail`, `show lldp traffic`
- **Saude/alarmes:** `show logging`, `show logging last 200`, `show environment`, `show environment temperature`, `show memory statistics`, `show processes cpu sorted`, `show processes memory sorted`, `show interfaces counters errors`, `show interfaces counters protocol`, `show platform`, `show diagnostic result`
- **Seguranca (leitura):** `show ip access-lists`, `show port-security`, `show dot1x summary`, `show aaa sessions`, `show ip ssh`, `show crypto pki certificates`
- **QoS:** `show mls qos interface`, `show policy-map interface`, `show class-map`, `show policy-map`

Comandos invalidos para um IOS especifico geram erro no log **sem interromper** a coleta. Ajuste a lista `$Comandos` no script conforme seu parque (IOS, NX-OS, IOS-XR).

### Personalizacao para outra rede

- **Novo range de IPs:** altere `$IpInicio`/`$IpFim` (aceita IP inicial e final; para CIDR como `192.168.10.0/24`, expanda a lista antes)
- **Nova planta:** altere `$Planta` — todos os arquivos de saida usam esse nome
- **Subconjunto de switches:** na Etapa 2, troque `$IpsAlvo = "TODOS"` por `$IpsAlvo = @("192.168.10.2", "192.168.10.5")`
- **Mais/menos comandos:** edite o array `$Comandos`
- **Timeouts:** no coletor, o timeout por comando e 30s fixo em `Coletar-Rede.ps1` (`$coletaArgs`); nos scripts individuais, `$TimeoutSshSeg` (Etapa 1), `$TimeoutComando` e `$DelayEntreSwitches` (Etapa 2)
- **Paralelismo:** `$Paralelismo = 4` no topo de `Coletar-Rede.ps1` controla quantos switches sao testados/coletados simultaneamente (runspace pool — vale para scan e coleta)

### Coleta do FortiGate (manual)

Nao ha automacao — voce executa os comandos de `FortiGate-CLI-Comandos.txt` direto no CLI do FortiGate (SSH ou console) e exporta as saidas manualmente. O arquivo inclui secoes somente-leitura de identidade, interfaces, rotas/BGP/OSPF, DHCP/DNS, politicas, VPN, usuarios, logs e diagnostico (sem comandos `config` ou `diagnose debug`).

### Solucao de problemas

| Sintoma | Provavel causa |
|---|---|
| `SshOk = False` em todos | Usuario/senha invalidos; `ip ssh` desabilitado; ACL/firewall bloqueando porta 22 |
| Ping OK mas SSH falha | Verifique `show ip ssh` no switch e logs de autenticacao |
| `ssh.exe`/`AskPass.exe nao encontrado` | OpenSSH Client ausente no Windows — em Server 2025 ja vem; verifique `C:\Windows\System32\OpenSSH\ssh.exe` |
| `AskPass.exe` nao compila | `csc.exe` do .NET Framework ausente — improvavel no Server 2025; verifique `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` |
| `Runspace falhou para 'x.x.x.x'` | Falha interna no worker paralelo — veja a mensagem de erro; geralmente sessao SSH caiu |
| Switch coleta mas vem vazio/parcial | Comandos invalidos naquele IOS — ajuste `$Comandos` no `config.ps1` ou `$ComandosPadrao` |
| Switch "trava" na coleta | Timeout automatico por dispositivo (`$MaxMinPorSwitch`, padrao 20 min) interrompe e segue para o proximo |
| Senha pedida duas vezes (fluxo individual) | Normal: uma na Etapa 1 e outra na Etapa 2 (nao fica salva por seguranca) |
| No coletor, senha pedida 1x | Correto — vale para todas as filiais |

### Roadmap / ideias

- Suporte a range em notacao CIDR (`10.0.0.0/24`)
- Exportacao dos dados para JSON/YAML para alimentar o diagrama 3D
- Geracao automatica do diagrama 3D (ex.: Three.js / mermaid)
- Testes em NX-OS / IOS-XR (`show` -> `show interface status`, etc.)
