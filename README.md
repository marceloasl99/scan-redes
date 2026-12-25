# scan-redes

Ferramenta em PowerShell para **inventario, diagnostico e mapeamento 2D de redes industriais e de TI (IT/OT)** em plantas/filiais, focada em switches **Cisco** e firewalls **FortiGate**.

De forma **100% somente-leitura** e **sem instalar nada no Windows**, coleta todas as saidas `show` dos switches e gera:
- `Switches_Alive_<PLANTA>.csv` — resultado do scan (ping + login SSH por IP)
- `Inventario_<PLANTA>.txt` — relatorio consolidado organizado por switch
- `MapaRede_<PLANTA>.html` — **mapa 2D interativo offline e bilingue (`PT-BR | EN`)** com 6 temas, 10 abas filtraveis, tooltip 2x grande no mouse-over e grafo JSON (`#topo-data`) pronto para o **Copilot** refinar em um diagrama 3D final.

---

## Preview do Mapa 2D Interativo

> Screenshots gerados a partir do cenario de exemplo ficticio (`2` FortiGates HA + `30` switches Cisco IT/OT + `15` VLANs + `36` interligacoes porta-a-porta).

### 1. Visao geral hierarquica — Tema Azul Escuro (NOC)
Camadas automaticas (`Firewalls/Gateways → Core → Distribuicao IT/OT → Acesso IT/OT → APs/Endpoints`), zero sobreposicao entre caixas e cabos/portas distribuidos em leque (`fan-out`).

![Mapa 2D - Tema Azul Escuro NOC](docs/screenshots/01-mapa-2d-navy.png)

### 2. Zoom nas interligacoes (Porta ↔ Porta + VLAN) — Tema Claro Branco
Cada cabo mostra as duas portas normalizadas (`port1 ↔ Gi1/0/1`, `Te1/1/2 ↔ Te1/1/1`, `Po1`), o modo (`TRUNK`/`ACCESS`), a `Native VLAN` e as VLANs permitidas, com resolvedor anti-sobreposicao de rotulos.

![Mapa 2D - Tema Claro Branco com zoom nas portas e VLANs](docs/screenshots/02-mapa-2d-light.png)

### 3. Tooltip ampliado (2x) no mouse-over — Tema Escuro Preto (OLED)
Ideal para uso em **Tela Cheia / F11** com o painel direito oculto: basta passear o mouse sobre qualquer switch ou cabo para ler modelo, serial, CPU/memoria, todas as interligacoes e portas locais/alertas.

![Tooltip 2x maior no mouse-over em tema OLED](docs/screenshots/03-tooltip-mouseover.png)

### 4. Aba Erros & Alertas com filtros e severidade
Consolida automaticamente portas `err-disabled`, contadores de erro > 0 (CRC/FCS/Rcv), STP `Root Inconsistent`, falhas de hardware/ambiente (PSU/temperatura), EtherChannels down e logs Cisco de severidade 0–3.

![Aba Erros e Alertas filtrada](docs/screenshots/04-aba-erros-alertas.png)

---

## Recursos principais do Relatorio HTML (`MapaRede_<PLANTA>.html`)

- **Layout 2D sem sobreposicao:** organizacao hierarquica automatica + anti-colisao geometrica (`enforceNoOverlap`) + ancoras em leque (`fan-out`) + posicionamento exato na curva de Bezier com `resolvePillOverlaps` para portas e VLANs.
- **Navegacao fluida (foco em F11 / Tela Cheia):**
  - **Zoom In / Out com o scroll do mouse** ancorado na posicao do cursor (`25%–280%`).
  - **Pan** arrastando o fundo + **Drag & Drop** individual de qualquer switch/firewall para os lados.
  - Sliders **`Espaco Lados (X)`** e **`Espaco Vertical (Y)`** para abrir o desenho em tempo real.
  - Botao **`Ocultar Painel` / `×`** para esconder o menu lateral direito e usar 100% da tela.
  - Botao **`Tela Cheia`** (API Fullscreen nativa do navegador).
- **Tooltip 2x maior no mouse-over:** mostra dados do switch, interligacoes (porta ↔ vizinho + VLANs) e portas locais/erros sem precisar abrir paineis.
- **Destaque de caminho por VLAN e filtro por zona:** filtre `IT`, `OT`, `Core/FW` ou destaque todas as caixas e cabos onde uma VLAN especifica trafega.
- **6 temas completos** (adaptando pagina, fundo do mapa, caixas SVG, badges e tooltip):
  `Azul Escuro (NOC)` · `Escuro Preto (OLED)` · `Escuro Cinza (Grafite)` · `Escuro Industrial (OT)` · `Claro Branco` · `Claro Cinza Suave`
- **Bilingue (`PT-BR | EN`):** troca instantanea de toda a interface pelo seletor no cabecalho (ou parametro `-Lang pt|en`).
- **10 abas filtraveis:**
  1. `Mapa 2D & Interligacoes` (Canvas 2D + Inspetor + Matriz Porta-a-Porta + Cards)
  2. `Caminhos, Rotas & STP` (`show ip route`, `spanning-tree root`, vizinhos CDP/LLDP)
  3. `VLANs` (mapa consolidado na planta + detalhamento por switch)
  4. `Trunks & EtherChannel` (4 subtabelas de trunk mescladas + LACP/PAgP)
  5. `Portas` (`show interfaces status` + `show interfaces description`)
  6. `Erros & Alertas` (`err-disabled`, CRC/FCS, STP inconsistente, PSU/temp, logs 0–3, SSH)
  7. `Logs` (severidade Cisco 0–7, facility, deduplicados)
  8. `IPs, ARP & Seguranca` (SVIs/L3, tabela ARP, SSH, port-security, ACLs, 802.1X, AAA)
  9. `Inventario & HW` (chassi, modulos e SFPs com PID/VID/SN)
  10. `Dados Brutos (show)` (todos os blocos coletados, pesquisaveis)
- **Pronto para o Copilot (3D):** bloco `<script type="application/json" id="topo-data">` embutido com nos, camadas, zonas IT/OT, portas e VLANs.

---

## Como usar (Quickstart)

### Fluxo recomendado: coletor unico (todas as filiais)

```
scan-redes\
  Rodar-Coleta.bat          <- duplo-clique aqui
  Coletar-Rede.ps1          <- orquestrador (login 1x, 4 switches em paralelo)
  SshHelper.ps1             <- motor SSH nativo + guardrails read-only
  AskPass.cs                <- fonte do helper de senha (18 linhas, auditavel)
  AskPass.exe               <- gerado mediante confirmacao (gitignored)
  Gerar-MapaHtml.ps1        <- gerador do mapa 2D interativo (PT-BR / EN)
  FortiGate-CLI-Comandos.txt<- 111 comandos CLI puros read-only (manual)
  filiais\
    EXEMPLO_A\config.ps1    <- copie esta pasta para cada filial
    FILIAL_SP\config.ps1
```

1. Copie `filiais\EXEMPLO_A\` para `filiais\<NOME_DA_FILIAL>\` e edite `config.ps1` (`$Planta`, `$IpInicio`, `$IpFim`, `$SshPort`; opcionais `$IpsColetar` e `$Comandos`).
2. De duplo-clique em **`Rodar-Coleta.bat`** (ou rode `powershell -ExecutionPolicy Bypass -File .\Coletar-Rede.ps1`).
3. Informe usuario (ou pre-defina `$SshUserPadrao` no topo de `Coletar-Rede.ps1`) e senha SSH **uma unica vez**.
4. Abra `filiais\<NOME>\MapaRede_<PLANTA>.html` no navegador.

### Fluxo alternativo: scripts individuais

```powershell
powershell -ExecutionPolicy Bypass -File .\Scan-Switches.ps1       # Etapa 1 -> CSV
powershell -ExecutionPolicy Bypass -File .\Collect-SwitchInfo.ps1  # Etapa 2 -> TXT + HTML
```

### Gerar o HTML separadamente (inclusive em ingles)

```powershell
powershell -File .\Gerar-MapaHtml.ps1 -Planta "MATRIZ" -TxtPath ".\filiais\MATRIZ\Inventario_MATRIZ.txt" -Lang pt
powershell -File .\Gerar-MapaHtml.ps1 -Planta "MATRIZ" -TxtPath ".\filiais\MATRIZ\Inventario_MATRIZ.txt" -Lang en
```

### Coleta do FortiGate (manual)

Em [FortiGate-CLI-Comandos.txt](FortiGate-CLI-Comandos.txt), **todo o texto explicativo fica no inicio** e, abaixo da linha `COMANDOS`, ha **111 comandos somente-leitura puros** (`get`/`show`/`diagnose`, sem `config`, sem `debug`, sem comentarios ou placeholders) — prontos para copiar e colar no CLI com logging de sessao ativado no cliente SSH.

---

## Seguranca, Somente-Leitura e Isolamento no Windows

- **Nada e instalado** — usa apenas binarios nativos Microsoft (`ssh.exe` e `csc.exe`) com **assinatura Authenticode verificada** (`Test-MicrosoftSigned`).
- **Somente-leitura nos switches (allowlist estrita):** `Test-ReadOnlyCommand` bloqueia qualquer comando que nao seja exatamente `exit` ou um unico `show ...` sem metacaracteres (`;`, `|`, `&`, `` ` ``, `$`, `>`, `<`, quebras de linha, aspas).
- **47 comandos `show` padrao** (identidade, VLANs, portas, trunks, EtherChannel, STP root/inconsistent, CDP/LLDP, logs, ambiente, CPU/memoria, erros de interface, ACLs, port-security, 802.1X, AAA, SSH, QoS).
- **Validacao rigorosa de entradas:** IPv4 valido (`ConvertFrom-IpRange` com trava de 1024 IPs), usuario validado (evita injecao de flags SSH), porta `1–65535`, timeout `1–300` e separador `--`.
- **Isolamento no Windows:**
  - Usa `known_hosts` **local na pasta da filial** (nunca altera `%USERPROFILE%\.ssh\known_hosts`).
  - `PubkeyAuthentication=no` (nunca le chaves privadas do usuario) e `GlobalKnownHostsFile=NUL`.
  - Nenhuma variavel de ambiente global/usuario/maquina e alterada.
  - Senha descartada da memoria em bloco `try/finally`.
- **HTML 100% offline e seguro:** `Content-Security-Policy` bloqueia qualquer conexao externa (`default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline';`), `HtmlEncode` em todos os campos, escape seguro no JSON e JS sem `innerHTML`/`outerHTML`/`document.write`/`eval`.
- **Transparencia sobre EDR / antivirus:** nenhum script pode garantir 0 alertas em todo ambiente corporativo. Se `AskPass.exe` ainda nao existir, o script pede **confirmacao explicita (`S/N`)** antes de rodar `csc.exe` e exibe o **SHA-256** para auditoria/allowlist com o SOC/SecOps.

---

## Arquivos do projeto

| Arquivo | Funcao |
|---|---|
| [Rodar-Coleta.bat](Rodar-Coleta.bat) | Atalho de duplo-clique que executa o orquestrador |
| [Coletar-Rede.ps1](Coletar-Rede.ps1) | Orquestrador: loop de filiais, login unico, paralelismo 4, trava 1024 IPs, HTML in-process |
| [SshHelper.ps1](SshHelper.ps1) | Motor SSH nativo, verificacao de assinatura Microsoft, allowlist read-only e validacoes |
| [AskPass.cs](AskPass.cs) | Fonte aberta (18 linhas) do helper `SSH_ASKPASS` (apenas imprime `SN_SSH_PASS`) |
| [Scan-Switches.ps1](Scan-Switches.ps1) | Etapa 1 individual: ping + teste SSH → `Switches_Alive_<PLANTA>.csv` |
| [Collect-SwitchInfo.ps1](Collect-SwitchInfo.ps1) | Etapa 2 individual: coleta sequencial → `Inventario_<PLANTA>.txt` + HTML |
| [Gerar-MapaHtml.ps1](Gerar-MapaHtml.ps1) | Gerador do mapa 2D interativo offline (`PT-BR / EN`, 6 temas, 10 abas, tooltip 2x) |
| [FortiGate-CLI-Comandos.txt](FortiGate-CLI-Comandos.txt) | 111 comandos CLI read-only puros para coleta manual no FortiGate |
| [filiais/EXEMPLO_A/config.ps1](filiais/EXEMPLO_A/config.ps1) | Modelo de configuracao por filial |
| [README-DETALHADO.md](README-DETALHADO.md) | Documentacao tecnica completa (14 secoes: decisoes, restricoes, arquitetura, troubleshooting, roadmap) |

---

## Documentacao completa

Para todos os detalhes tecnicos, decisoes arquiteturais (ex.: por que `SSH_ASKPASS` em vez de Posh-SSH/SSH.NET/plink), tabela completa de troubleshooting, limitacoes conhecidas e roadmap, leia **[README-DETALHADO.md](README-DETALHADO.md)**.
