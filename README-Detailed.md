# scan-redes — Documentacao Detalhada

> Documento completo do projeto: objetivo, restricoes, arquitetura, decisoes
> tecnicas, uso, seguranca e limitacoes. Leia antes de operar em producao.

---

## 1. Objetivo do projeto

Mapear e inventariar **redes industriais e de TI (IT/OT)** de plantas/filiais de
uma empresa, de forma **automatizada e somente-leitura**, com switches
**Cisco** e firewalls **FortiGate**.

O produto final de cada filial e:

- `Inventory_<SITE>.txt` — relatorio completo com todas as saidas de
  comandos `show` de todos os switches, organizado por dispositivo
- `NetworkMap_<SITE>.html` — mapa 2D semi-pronto (cards por switch, VLANs,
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
| 4 | Tudo precisa ser **read-only**, inclusive no Windows | Allowlist estrita (`exit` / `show ...`) no codigo; `known_hosts` local na pasta do projeto/filial (nao toca em `~/.ssh`); `PubkeyAuthentication=no`; nao altera env vars globais |
| 5 | Coleta precisa ser **paralela** (4 switches por vez) | Runspace pool com 4 workers simultaneos |
| 6 | Scripts copiados **1x** para o computador, **1 pasta por filial** | `sites\<NOME>\config.ps1` por planta; saidas e `known_hosts` dentro de cada pasta |
| 7 | Um unico `.bat` que pede usuario/senha e faz tudo | `Run-Collection.bat` → `Collect-Network.ps1` |
| 8 | Customizavel para qualquer rede | Bloco `CONFIGURACAO` / `config.ps1` por filial |
| 9 | Usuario pre-definido, so digitar senha | `$SshUserPadrao` opcional no topo de `Collect-Network.ps1` (ou `$SshUser` nos scripts individuais); senha sempre pedida interativamente |

---

## 3. Arquitetura

```
Run-Collection.bat
      |
      v
Collect-Network.ps1  (orquestrador)
  |-- le sites\*\config.ps1  (planta, range de IPs, porta)
  |-- pede usuario + senha SSH UMA vez
  |-- para cada filial:
  |     ETAPA 1 - scan paralelo: ping + login SSH por IP  -> Switches_Alive_<P>.csv
  |     ETAPA 2 - coleta paralela (4 workers): ~45 'show' -> Inventory_<P>.txt
  |     ETAPA 3 - Generate-NetworkMap.ps1                    -> NetworkMap_<P>.html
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
`Generate-NetworkMap.ps1` (automático). Mesmo motor SSH, execucao sequencial,
util para testar uma filial isolada.

---

## 4. Arquivos do projeto

| Arquivo | Papel |
|---|---|
| `Run-Collection.bat` | Atalho de duplo-clique que chama o orquestrador |
| `Collect-Network.ps1` | Orquestrador: loop de filiais, login unico (limpo em `finally`), paralelismo 4, trava de 1024 IPs, timeouts, gera HTML in-process |
| `SshHelper.ps1` | Verificacao de assinatura Microsoft (`ssh.exe`/`csc.exe`), validacao IPv4/usuario/porta, allowlist read-only, `ConvertFrom-IpRange`, `Initialize-AskPass` (com confirmacao), `Invoke-SshCommand` com `known_hosts` local e `PubkeyAuthentication=no` |
| `AskPass.cs` | Fonte do helper de senha (18 linhas) — unica funcao: imprimir `SN_SSH_PASS` |
| `AskPass.exe` | **Gerado** mediante confirmacao (gitignored); executavel local NAO assinado, compilado pelo `csc.exe` Microsoft |
| `Scan-Switches.ps1` | Etapa 1 individual: ping + handshake SSH por IP → CSV |
| `Collect-SwitchInfo.ps1` | Etapa 2 individual: coleta sequencial (allowlist read-only) → TXT + HTML in-process |
| `Generate-NetworkMap.ps1` | Parseia o TXT e gera o HTML 2D interativo offline e **bilingue (PT-BR / EN)** na pasta da filial (`-OutputDir`, `-Lang pt\|en`): canvas 2D hierarquico **sem sobreposicao** com **6 temas** (Azul Escuro, Escuro Preto OLED, Escuro Cinza, Escuro Industrial OT, Claro Branco e Claro Cinza Suave), zoom no scroll do mouse centrado no cursor, tooltip flutuante no mouse-over (dados do switch + portas + VLANs), opcao de ocultar o painel direito p/ tela cheia (F11), drag-and-drop lateral, destaque por VLAN, JSON `#topo-data` p/ Copilot e 10 abas filtraveis |
| `FortiGate-CLI-Commands.txt` | Comandos CLI somente-leitura do FortiGate para coleta **manual** (sem `config`/`debug`) |
| `known_hosts` | **Gerado** localmente em cada pasta de filial (gitignored); evita alterar `%USERPROFILE%\.ssh\known_hosts` |
| `sites\<NOME>\config.ps1` | Config por filial: `$Planta`, `$IpInicio`, `$IpFim`, `$SshPort`, opcionais `$IpsColetar`/`$Comandos` |
| `README.md` | Documentacao resumida (quickstart) |
| `README-Detailed.md` | Este documento |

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
4. Flags usadas: `-T`, `StrictHostKeyChecking=accept-new`, `UserKnownHostsFile=<pasta_da_filial>\known_hosts`, `GlobalKnownHostsFile=NUL`, `PubkeyAuthentication=no`, `NumberOfPasswordPrompts=1`, `ConnectTimeout=10`, `ServerAliveInterval=15`, `ServerAliveCountMax=2`, `LogLevel=ERROR`, e `--` antes de `user@ip`.
5. **Validacoes antes de executar:** `Test-MicrosoftSigned` em `ssh.exe` e `csc.exe`; `Test-ValidIpv4` no IP; `Test-ValidSshUser` no usuario (bloqueia injecao de flags); porta em `1..65535`; `Test-ReadOnlyCommand` no comando (somente `exit` ou `show ...` sem metacaracteres).
6. **Confirmacao antes de compilar:** se `AskPass.exe` nao existir, o script pede confirmacao explicita (`S/N`) antes de rodar `csc.exe` e exibe o SHA-256 apos a compilacao (ou ao reutilizar um `AskPass.exe` existente).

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

- `$Paralelismo = 4` no topo do `Collect-Network.ps1` → 4 switches simultaneos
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

47 comandos `show` por switch, agrupados:

- **Versao/identidade:** `show version`, `show inventory`, `show boot`,
  `show license all`, `show redundancy`
- **VLANs/IPs:** `show vlan brief`, `show vlan`, `show interfaces status`,
  `show ip interface brief`, `show ip route`, `show ip arp`,
  `show spanning-tree root`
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

Sem automacao — o usuario executa `FortiGate-CLI-Commands.txt` no CLI do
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
- `diagnose` somente-leitura (sem `diagnose debug` nem `diagnose test`)
- Wireless, DNS/web filter, AV, SSL inspection (se licenciado)
- Secao opcional de backup (nao read-only basico): recomenda GUI em vez de senha em CLI

---

## 9. Seguranca e visibilidade — declaracao honesta

**O que este projeto NAO faz:**

- Nao instala nada no Windows nem nos switches
- Nao usa DLL/exe de terceiros (apenas binarios Microsoft com assinatura validada + `AskPass.cs` aberto)
- Nao executa nenhum comando de configuracao — allowlist estrita bloqueia tudo que nao for `exit` ou `show ...` sem metacaracteres
- Nao altera `%USERPROFILE%\.ssh\known_hosts` (usa `known_hosts` local na pasta da filial) e nao le chaves privadas (`PubkeyAuthentication=no`)
- Nao altera variaveis de ambiente globais/usuario/maquina no Windows
- Nao salva senha em arquivo ou log; limpa a senha da memoria em bloco `finally`
- O HTML gerado e 100% offline, inclui Content-Security-Policy sem rede (`default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline';`), `HtmlEncode` em todos os campos e JS local sem `innerHTML` (apenas troca de abas e filtros)
- Nao se esconde: nao ha ofuscacao, packing, ou tecnicas de evasao

**O que este projeto FAZ (e e visivel):**

- Abre sessoes SSH nos switches — aparecem em `show ip ssh`, `show logging`,
  e em sistemas AAA/RADIUS do ambiente
- Faz ping em ranges de IP (com trava padrao de 1024 IPs) — visivel em NetFlow/IDS se houver
- Grava arquivos `.txt`/`.csv`/`.html`/`known_hosts` dentro das pastas de filial
- Se `AskPass.exe` ainda nao existir (e voce confirmar `S`), chama `csc.exe` para compilar um executavel local **nao assinado** (`AskPass.exe`) na pasta do projeto
- `Run-Collection.bat` usa `powershell -ExecutionPolicy Bypass` apenas no processo atual

**Implicacao pratica:** se houver monitoramento (SIEM, EDR, NetFlow), a
atividade **sera registrada**. Para trabalho autorizado, o correto e alinhar
com o time de seguranca/SOC — nao ha como (nem deve haver) invisibilidade.

**Sobre antivirus/EDR (Windows Defender e corporativos):** **nenhum script
pode garantir 0 alertas** em todo ambiente EDR. Em particular, chamar `csc.exe`
via PowerShell para gerar um `.exe` nao assinado (mesmo a partir de 18 linhas
auditaveis) e uma heuristica classica de EDR (MITRE T1027.004), assim como
varredura de IPs seguida de autenticacao SSH. Por isso o projeto exige
confirmacao antes de compilar, exibe o SHA-256 do `AskPass.exe` (para
auditoria/allowlist junto ao SOC) e recomenda testar primeiro em um range pequeno.

---

## 10. Uso passo a passo

### Setup unico (na VM/jump host)

```powershell
# 1. Copiar a pasta scan-redes\ para o computador (uma vez)
# 2. Criar uma pasta por filial dentro de .\sites\
#    Ex: sites\FILIAL_SP\config.ps1  (copie de sites\EXAMPLE_A\)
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
Duplo-clique em Run-Collection.bat
  -> pede Usuario SSH
  -> pede Senha SSH (1x, vale para todas as filiais)
  -> processa cada filial: scan -> coleta (4 paralelo) -> txt + html
```

### Saidas por filial (dentro de `sites\<NOME>\`)

- `Switches_Alive_<PLANTA>.csv`
- `Inventory_<SITE>.txt`
- `NetworkMap_<SITE>.html`

### Proximo passo (fora do script)

Enviar ao Copilot: `Inventory_<SITE>.txt` + `NetworkMap_<SITE>.html` +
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

- **Nova filial:** copiar `sites\EXAMPLE_A\` → renomear → editar `config.ps1`
- **Novo range:** `$IpInicio`/`$IpFim` no `config.ps1`
- **Subconjunto:** `$IpsColetar = @("ip1","ip2")` no `config.ps1`
- **Comandos custom:** `$Comandos = @(...)` no `config.ps1` (sobrescreve o padrao)
- **Paralelismo:** `$Paralelismo = 4` no topo do `Collect-Network.ps1`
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
7. **`AskPass.exe` nao e assinado digitalmente** — depende de `csc.exe` do .NET
   Framework na primeira compilacao (mediante confirmacao do usuario). Por ser
   um `.exe` nao assinado, pode exigir excecao/aprovacao do time de seguranca
   em ambientes com AppLocker, WDAC ou EDR restritivo.

---

## 14. Roadmap / ideias futuras

- Suporte a range CIDR (`10.0.0.0/24`)
- Multiplexacao SSH (`ControlMaster`/`ControlPath`) para 1 login por switch
- Exportacao dos dados para JSON/YAML estruturado
- Geracao automatica do diagrama 3D (Three.js/mermaid)
- Suporte a NX-OS / IOS-XR (`show interface status`, `show vlan brief` etc.)
- Teste de conectividade SSH antes da coleta completa (dry-run)
- Relatorio de diff entre coletas (o que mudou desde a ultima vez)
