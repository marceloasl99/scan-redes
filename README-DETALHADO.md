# scan-redes — Documentacao Detalhada

> Documento completo do projeto: objetivo, restricoes, arquitetura, decisoes
> tecnicas, uso, seguranca e limitacoes. Leia antes de operar em producao.

---

## 1. Objetivo do projeto

Mapear e inventariar **redes industriais e de TI (IT/OT)** de plantas/filiais de
uma empresa, de forma **automatizada e somente-leitura**, com switches
**Cisco** e firewalls **FortiGate**.

O produto final de cada filial e:

- `Inventario_<PLANTA>.txt` — relatorio completo com todas as saidas de
  comandos `show` de todos os switches, organizado por dispositivo
- `MapaRede_<PLANTA>.html` — mapa 2D semi-pronto (cards por switch, VLANs,
  alertas, topologia SVG) para ser refinado no Copilot
- `Switches_Alive_<PLANTA>.csv` — resultado do scan (ping + login SSH por IP)

Esses arquivos servem de entrada para o **Copilot** gerar o diagrama 3D final
da rede (topologia, VLANs, trunks, IPs, dependencias IT/OT), complementado com
os dados manuais do FortiGate.

---

## 2. Restricoes e requisitos do ambiente

Requisitos levantados ao longo do projeto — **todos obrigatorios**:

| # | Restricao | Como foi atendida |
|---|---|---|
| 1 | Login nos switches Cisco e por **usuario + senha** | Senha pedida 1x via `Read-Host -AsSecureString`, nunca salva em arquivo |
| 2 | **Nao pode instalar nada** no Windows Server (jump host) | Nenhum modulo/programa instalado; usa so binarios nativos do Windows |
| 3 | **Nao pode usar DLL/binario de terceiros** (risco com Defender) | SSH.NET/Posh-SSH removidos; usa apenas `ssh.exe` e `csc.exe` Microsoft |
| 4 | Tudo precisa ser **read-only**, inclusive no Windows | Apenas comandos `show`/`display` nos switches; nada e gravado fora da pasta do projeto |
| 5 | Coleta precisa ser **paralela** (4 switches por vez) | Runspace pool com 4 workers simultaneos |
| 6 | Scripts copiados **1x** para o computador, **1 pasta por filial** | `filiais\<NOME>\config.ps1` por planta; saidas dentro de cada pasta |
| 7 | Um unico `.bat` que pede usuario/senha e faz tudo | `Rodar-Coleta.bat` → `Coletar-Rede.ps1` |
| 8 | Customizavel para qualquer rede | Bloco `CONFIGURACAO` / `config.ps1` por filial |
| 9 | Usuario pre-definido, so digitar senha | `$SshUser` na config; senha pedida interativamente |

---

## 3. Arquitetura

```
Rodar-Coleta.bat
      |
      v
Coletar-Rede.ps1  (orquestrador)
  |-- le filiais\*\config.ps1  (planta, range de IPs, porta)
  |-- pede usuario + senha SSH UMA vez
  |-- para cada filial:
  |     ETAPA 1 - scan paralelo: ping + login SSH por IP  -> Switches_Alive_<P>.csv
  |     ETAPA 2 - coleta paralela (4 workers): ~45 'show' -> Inventario_<P>.txt
  |     ETAPA 3 - Gerar-MapaHtml.ps1                    -> MapaRede_<P>.html
  |
  v
SshHelper.ps1  (funcoes SSH)
  |-- ssh.exe nativo (System32\OpenSSH)
  |-- AskPass.exe compilado na 1a execucao pelo csc.exe (.NET Framework)
  |     a partir de AskPass.cs (15 linhas, aberto no repo)
  |-- autenticacao: password via SSH_ASKPASS_REQUIRE=force
```

### Fluxo alternativo (scripts individuais)

`Scan-Switches.ps1` (Etapa 1) → `Collect-SwitchInfo.ps1` (Etapa 2) →
`Gerar-MapaHtml.ps1` (automático). Mesmo motor SSH, execucao sequencial,
util para testar uma filial isolada.

---

## 4. Arquivos do projeto

| Arquivo | Papel |
|---|---|
| `Rodar-Coleta.bat` | Atalho de duplo-clique que chama o orquestrador |
| `Coletar-Rede.ps1` | Orquestrador: loop de filiais, login unico, paralelismo 4, timeouts |
| `SshHelper.ps1` | `Get-SshExePath`, `Initialize-AskPass` (compila c/ csc.exe), `Invoke-SshCommand` (Process + askpass + timeout) |
| `AskPass.cs` | Fonte do helper de senha — unica funcao: imprimir `SN_SSH_PASS` |
| `AskPass.exe` | **Gerado** na 1a execucao (gitignored); compilado pelo csc.exe nativo |
| `Scan-Switches.ps1` | Etapa 1 individual: ping + handshake SSH por IP → CSV |
| `Collect-SwitchInfo.ps1` | Etapa 2 individual: coleta sequencial → TXT + HTML |
| `Gerar-MapaHtml.ps1` | Parseia o TXT e gera o HTML 2D (cards, VLANs, alertas, SVG) |
| `FortiGate-CLI-Comandos.txt` | ~90 comandos CLI do FortiGate para coleta **manual** |
| `filiais\<NOME>\config.ps1` | Config por filial: `$Planta`, `$IpInicio`, `$IpFim`, `$SshPort`, opcionais `$IpsColetar`/`$Comandos` |
| `README.md` | Documentacao resumida (quickstart) |
| `README-DETALHADO.md` | Este documento |

---

## 5. Como o SSH funciona (e por que assim)

### O problema

`ssh.exe` nativo **nao aceita senha por stdin/argumento** — ele le a senha do
console interativamente. Isso impede automacao com usuario+senha.

### Solucoes descartadas

| Abordagem | Motivo da rejeicao |
|---|---|
| Posh-SSH (modulo PowerShell) | Requer `Install-Module` — proibido instalar |
| SSH.NET / Renci.SshNet.dll | DLL de terceiros — risco com Defender/EDR |
| plink.exe (PuTTY) | Binario de terceiros — idem |
| sshpass | Nao existe nativo no Windows |
| Chave SSH | Usuario so tem usuario/senha; nao pode instalar chave nos switches (read-only) |

### Solucao adotada: SSH_ASKPASS + helper compilado

OpenSSH suporta o mecanismo `SSH_ASKPASS`: quando a senha e necessaria, o
`ssh.exe` **executa um programa auxiliar** que imprime a senha.

1. `AskPass.cs` — programa C# de 15 linhas cuja unica funcao e imprimir o
   conteudo da variavel de ambiente `SN_SSH_PASS`.
2. Na 1a execucao, `csc.exe` (compilador do .NET Framework, **binario Microsoft
   ja presente no Windows**) compila `AskPass.cs` → `AskPass.exe`.
3. Para cada chamada, `Invoke-SshCommand` cria um processo `ssh.exe` com
   variaveis de ambiente **somente naquele processo**:
   - `SSH_ASKPASS` = caminho do AskPass.exe
   - `SSH_ASKPASS_REQUIRE` = `force` (forca askpass mesmo com TTY)
   - `DISPLAY` = `localhost:0` (dummy, exigido pelo OpenSSH)
   - `SN_SSH_PASS` = a senha
4. Flags usadas: `StrictHostKeyChecking=accept-new` (aceita a chave do host
   automaticamente), `NumberOfPasswordPrompts=1` (nao fica em loop pedindo
   senha), `ConnectTimeout`, `LogLevel=ERROR`.

**Resultado:** autenticacao usuario/senha 100% automatizada, sem digitacao,
sem instalar nada, sem DLL de terceiros. O `AskPass.exe` e auditavel — o
codigo-fonte esta no repositorio.

### Limitacao conhecida

Cada comando `show` abre uma **sessao SSH nova** (~45 conexoes por switch).
Motivos: simplicidade e robustez (sem sessao persistente para vazar/travar).
Desvantagens: mais lento e gera mais registros de login nos switches
(`show ip ssh`, logs AAA). Se o AAA limitar logins ou a coleta ficar lenta,
das opcoes:

- Reduzir a lista `$Comandos`
- Aumentar `$Paralelismo` (ate o limite de sessoes do AAA)
- Implementar multiplexacao (`ControlMaster`/`ControlPath` — OpenSSH 10.x no
  Windows suporta, mas nao foi implementado por complexidade)

---

## 6. Paralelismo

`Invoke-EmParalelo` usa **runspace pool** do PowerShell:

- `$Paralelismo = 4` no topo do `Coletar-Rede.ps1` → 4 switches simultaneos
  (tanto no scan quanto na coleta)
- Cada runspace e um processo PowerShell leve dentro do mesmo processo —
  nao e `Start-Job` (que seria mais pesado)
- Resultados voltam **na ordem de submissao** (rastreavel por IP)
- **Timeout por item**: `$MaxSegundosPorItem` — se um switch travar,
  `$pipe.Stop()` interrompe e a coleta segue
- Dentro de cada runspace, o scriptblock faz `. SshHelper.ps1` para ter
  acesso as funcoes (runspaces nao herdam funcoes do script pai)

---

## 7. Comandos coletados (somente leitura)

~45 comandos `show` por switch, agrupados:

- **Versao/identidade:** `show version`, `show inventory`, `show boot`,
  `show license all`, `show redundancy`
- **VLANs/IPs:** `show vlan brief`, `show vlan`, `show interfaces status`,
  `show ip interface brief`, `show ip route`, `show ip arp`,
  `show spanning-tree vlan`
- **Portas/trunks/EtherChannel:** `show interfaces description`,
  `show interfaces trunk`, `show interfaces switchport`,
  `show etherchannel summary`, `show lacp neighbor`,
  `show port-channel summary`
- **Spanning Tree:** `show spanning-tree summary`, `show spanning-tree detail`,
  `show spanning-tree inconsistentports`, `show spanning-tree mst configuration`
- **Topologia:** `show cdp neighbors detail`, `show cdp traffic`,
  `show lldp neighbors detail`, `show lldp traffic`
- **Saude/alarmes:** `show logging`, `show logging last 200`, `show environment`,
  `show environment temperature`, `show memory statistics`,
  `show processes cpu sorted`, `show processes memory sorted`,
  `show interfaces counters errors`, `show interfaces counters protocol`,
  `show platform`, `show diagnostic result`
- **Seguranca:** `show ip access-lists`, `show port-security`,
  `show dot1x summary`, `show aaa sessions`, `show ip ssh`,
  `show crypto pki certificates`
- **QoS:** `show mls qos interface`, `show policy-map interface`,
  `show class-map`, `show policy-map`

Comandos invalidos para um IOS especifico geram `[ERRO ao executar: ...]` no
TXT **sem interromper** a coleta.

---

## 8. FortiGate (coleta manual)

Sem automacao — o usuario executa `FortiGate-CLI-Comandos.txt` no CLI do
FortiGate (SSH ou console) e exporta as saidas manualmente. O arquivo cobre:

- Identidade/status, HA, hardware
- Interfaces, IPs, VLANs, ARP
- Rotas, BGP, OSPF
- DHCP, DNS, NTP
- Objetos de politica (enderecos, servicos, grupos, VIPs)
- Policies de firewall e NAT
- VPN IPsec/SSL
- Usuarios/admins, autenticacao
- Logs, alarmes, SNMP
- Diagnostico geral
- Wireless, DNS/web filter, AV, SSL inspection (se licenciado)
- `execute backup full-config` para backup completo `.conf`

---

## 9. Seguranca e visibilidade — declaracao honesta

**O que este projeto NAO faz:**

- Nao instala nada no Windows nem nos switches
- Nao usa DLL/exe de terceiros (apenas Microsoft-signed + AskPass.cs aberto)
- Nao executa nenhum comando de configuracao — apenas `show`/`display`/`get`
- Nao salva senha em arquivo, variavel global ou log
- Nao se esconde: nao ha ofuscacao, packing, ou tecnicas de evasao

**O que este projeto FAZ (e e visivel):**

- Abre sessoes SSH nos switches — aparecem em `show ip ssh`, `show logging`,
  e em sistemas AAA/RADIUS do ambiente
- Faz ping em ranges de IP — visivel em NetFlow/IDS se houver
- Grava arquivos `.txt`/`.csv`/`.html` dentro das pastas de filial
- Compila `AskPass.exe` na primeira execucao (csc.exe → exe na pasta do projeto)

**Implicacao pratica:** se houver monitoramento (SIEM, EDR, NetFlow), a
atividade **sera registrada**. Para trabalho autorizado, o correto e alinhar
com o time de seguranca/SOC — nao ha como (nem deve haver) invisibilidade.

**Sobre o Windows Defender:** o codigo usa apenas binarios Microsoft
assinados (`ssh.exe`, `csc.exe`, `powershell.exe`) e scripts PowerShell
legiveis sem ofuscacao. O risco de falso positivo e baixo, mas **nao ha
garantia** — EDRs corporativos podem sinalizar comportamentos como
"varredura de IPs + autenticacao SSH" independentemente da implementacao.
Recomenda-se teste em range pequeno primeiro.

---

## 10. Uso passo a passo

### Setup unico (na VM/jump host)

```powershell
# 1. Copiar a pasta scan-redes\ para o computador (uma vez)
# 2. Criar uma pasta por filial dentro de .\filiais\
#    Ex: filiais\FILIAL_SP\config.ps1  (copie de filiais\EXEMPLO_A\)
# 3. Editar cada config.ps1:
#      $Planta    = "FILIAL_SP"
#      $IpInicio  = "192.168.10.1"
#      $IpFim     = "192.168.10.50"
#      $SshPort   = 22
#      (opcional) $IpsColetar = @("192.168.10.2","192.168.10.5")
#      (opcional) $Comandos   = @("show version", ...)
```

### Execucao

```
Duplo-clique em Rodar-Coleta.bat
  -> pede Usuario SSH
  -> pede Senha SSH (1x, vale para todas as filiais)
  -> processa cada filial: scan -> coleta (4 paralelo) -> txt + html
```

### Saidas por filial (dentro de `filiais\<NOME>\`)

- `Switches_Alive_<PLANTA>.csv`
- `Inventario_<PLANTA>.txt`
- `MapaRede_<PLANTA>.html`

### Proximo passo (fora do script)

Enviar ao Copilot: `Inventario_<PLANTA>.txt` + `MapaRede_<PLANTA>.html` +
saidas do FortiGate → pedir diagrama 3D refinado com IPs/VLANs/topologia.

---

## 11. Troubleshooting

| Sintoma | Provavel causa / acao |
|---|---|
| `SshOk = False` em todos | Usuario/senha invalidos; `ip ssh` desabilitado; ACL/firewall na porta 22; verifique `show ip ssh` no switch |
| Ping OK mas SSH falha | Auth AAA/RADIUS negando; usuario sem privilegio de leitura |
| `AskPass.exe nao compila` | `csc.exe` ausente — improvavel no Server 2025; verifique `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` |
| `ssh.exe nao encontrado` | OpenSSH Client ausente — em Server 2025 ja vem; verifique `C:\Windows\System32\OpenSSH\ssh.exe` |
| Switch coleta parcial | Comandos invalidos naquele IOS — ajuste `$Comandos` no `config.ps1` |
| Switch "trava" | Timeout automatico (`$MaxMinPorSwitch`, padrao 20 min) interrompe e segue |
| Lentidao na coleta | ~45 sessoes SSH por switch; reduza `$Comandos` ou aumente `$Paralelismo` (ate limite do AAA) |
| `Runspace falhou para 'x.x.x.x'` | Falha interna no worker — veja a mensagem; geralmente sessao SSH caiu |
| Senha pedida 2x (fluxo individual) | Normal: uma na Etapa 1, outra na Etapa 2 |
| No coletor, senha pedida 1x | Correto — vale para todas as filiais |

---

## 12. Personalizacao

- **Nova filial:** copiar `filiais\EXEMPLO_A\` → renomear → editar `config.ps1`
- **Novo range:** `$IpInicio`/`$IpFim` no `config.ps1`
- **Subconjunto:** `$IpsColetar = @("ip1","ip2")` no `config.ps1`
- **Comandos custom:** `$Comandos = @(...)` no `config.ps1` (sobrescreve o padrao)
- **Paralelismo:** `$Paralelismo = 4` no topo do `Coletar-Rede.ps1`
- **Timeouts:** `$TimeoutCmd` (30s/comando), `$TimeoutConexao` (10s),
  `$MaxMinPorSwitch` (20 min/dispositivo)
- **Range CIDR** (`10.0.0.0/24`): nao suportado nativamente — expandir antes
  ou adaptar `ConvertFrom-IpRange`

---

## 13. Limitacoes conhecidas

1. **Sem teste real em Cisco** — a logica foi validada (parse, runspaces,
   askpass, geracao HTML), mas o primeiro contato com um switch real pode
   exigir ajustes (ex.: IOS muito antigo com algoritmos SSH legados,
   banners/MOTD grandes, AAA com rate-limit de logins).
2. **Uma sessao SSH por comando** — ~45 logins por switch; pode ser lento
   em switches com AAA rigoroso.
3. **Sem multiplexacao de conexao** — `ControlMaster` existe no OpenSSH
   mas nao foi implementado (complexidade vs. beneficio).
4. **Range apenas IP-inicial/IP-final** — sem notacao CIDR.
5. **FortiGate manual** — sem automacao (decisao do usuario).
6. **HTML 2D e semi-pronto** — o refinamento para 3D e feito no Copilot.
7. **AskPass.exe e compilado localmente** — depende de `csc.exe` do .NET
   Framework (presente em todo Windows com .NET 4.x, ou seja, todo Server
   2025). Se ausente, o script falha com mensagem clara.

---

## 14. Roadmap / ideias futuras

- Suporte a range CIDR (`10.0.0.0/24`)
- Multiplexacao SSH (`ControlMaster`/`ControlPath`) para 1 login por switch
- Exportacao dos dados para JSON/YAML estruturado
- Geracao automatica do diagrama 3D (Three.js/mermaid)
- Suporte a NX-OS / IOS-XR (`show interface status`, `show vlan brief` etc.)
- Teste de conectividade SSH antes da coleta completa (dry-run)
- Relatorio de diff entre coletas (o que mudou desde a ultima vez)
