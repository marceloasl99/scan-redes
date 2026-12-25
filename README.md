# scan-redes

Ferramenta em PowerShell para **inventario e mapeamento de redes industriais e de TI (IT/OT)** em plantas/filiais, focada em switches **Cisco** e firewalls **FortiGate**.

O objetivo e gerar, de forma automatizada e somente-leitura, um relatorio completo da rede (texto + mapa HTML 2D semi-pronto) que serve de base para o Copilot refinar em um diagrama 3D final com topologia, VLANs, trunks, IPs e dependencias IT/OT.

## Por que existe

- Mapear switches Cisco de uma filial/planta sem acesso CLI manual em cada equipamento
- Padronizar a coleta: mesmos comandos `show` em todos os dispositivos
- Produzir um `.txt` unico e organizado + um `.html` navegavel
- Ser **customizavel para qualquer rede**: basta ajustar o bloco `CONFIGURACAO` (nome da planta, range de IPs, credenciais SSH)

## Arquitetura do projeto

```
Etapa 1                          Etapa 2                         Pos-processamento
┌──────────────────┐   CSV    ┌──────────────────────┐   TXT   ┌──────────────────┐
│ Scan-Switches    │ ──────►  │ Collect-SwitchInfo   │ ─────► │ Gerar-MapaHtml   │
│ (ping + SSH ok?) │ Switches│ (show ... via SSH)    │ Invent│ (HTML 2D + cards)│
│ _Alive_<P>.csv   │  _Alive  │ _<P>.txt             │ ario  │ MapaRede_<P>.html│
└──────────────────┘          └──────────────────────┘        └──────────────────┘
```

| Arquivo | Funcao |
|---|---|
| `Scan-Switches.ps1` | Etapa 1 — varre o range de IPs, testa ping (ICMP) e handshake SSH com autenticacao por chave. Gera `Switches_Alive_<PLANTA>.csv` |
| `Collect-SwitchInfo.ps1` | Etapa 2 — conecta via SSH em cada switch vivo e executa ~45 comandos `show` somente-leitura. Consolida tudo em `Inventario_<PLANTA>.txt` e chama o gerador de HTML ao final |
| `Gerar-MapaHtml.ps1` | Pos-processamento — le o `.txt` e gera `MapaRede_<PLANTA>.html` com cards por dispositivo, contagem de VLANs, alertas de log e um SVG 2D de topologia |

## Como usar

### Pre-requisitos

- Windows Server 2025 (ou Windows 10/11) com **OpenSSH Client** — verifique com `Get-Command ssh`
- Chave SSH publica **ja instalada** nos switches (o script nao copia chaves, apenas testa)
- Usuario SSH com permissao de leitura (idealmente privilege level 15)
- Permissao de leitura na rede (o trafego passa por firewalls/ACLs)

### Passo a passo

1. **Clone o repositorio** e abra um PowerShell na pasta do projeto.

2. **Edite o bloco `CONFIGURACAO`** no topo de cada script:

```powershell
$Planta  = "MATRIZ"                    # nome da filial/planta -> nome dos arquivos
$IpInicio = "192.168.10.1"             # primeiro IP do range
$IpFim    = "192.168.10.50"            # ultimo IP do range
$SshUser  = "seu_usuario"              # usuario SSH nos switches
$SshPort  = 22
$ChaveSsh = "C:\caminho\para\id_rsa"   # chave privada ("" = chave padrao do usuario)
```

> O `$Planta` deve ser **identico** nos dois scripts — e ele que nomeia todos os arquivos gerados.

3. **Etapa 1 — descobrir os switches vivos:**

```powershell
powershell -ExecutionPolicy Bypass -File .\Scan-Switches.ps1
```

Saida: `Switches_Alive_<PLANTA>.csv` com colunas `Ip`, `Ping`, `SshOk`, `SshDetalhe`, `Timestamp`.

4. **Etapa 2 — coletar o inventario:**

```powershell
powershell -ExecutionPolicy Bypass -File .\Collect-SwitchInfo.ps1
```

Saidas:
- `Inventario_<PLANTA>.txt` — relatorio completo, organizado por dispositivo
- `MapaRede_<PLANTA>.html` — mapa 2D semi-pronto (gerado automaticamente)

5. **Refinamento com Copilot:** envie o `.txt` + o `.html` para o Copilot e peca para refinar o diagrama. Inclua tambem os dados do **FortiGate** (firewall) e o detalhamento de enderecos IP para gerar o **diagrama 3D final** com topologia IT/OT.

## O que e coletado de cada switch

Comandos `show` executados (todos somente-leitura):

- **Versao/identidade:** `show version`, `show inventory`, `show boot`, `show license all`, `show redundancy`
- **VLANs/IPs:** `show vlan brief`, `show vlan`, `show interfaces status`, `show ip interface brief`, `show ip route`, `show ip arp`
- **Portas/trunks/EtherChannel:** `show interfaces description`, `show interfaces trunk`, `show interfaces switchport`, `show etherchannel summary`, `show lacp neighbor`, `show port-channel summary`
- **Spanning Tree:** `show spanning-tree summary`, `show spanning-tree detail`, `show spanning-tree inconsistentports`, `show spanning-tree mst configuration`
- **Topologia (CDP/LLDP):** `show cdp neighbors detail`, `show lldp neighbors detail`
- **Saude/alarmes:** `show logging`, `show environment`, `show memory statistics`, `show processes cpu`, `show interfaces counters errors`
- **Seguranca (leitura):** `show ip access-lists`, `show port-security`, `show aaa sessions`, `show ip ssh`
- **QoS:** `show mls qos interface`, `show policy-map interface`

Comandos invalidos para um IOS especifico geram erro no log **sem interromper** a coleta. Ajuste a lista `$Comandos` no script conforme seu parque (IOS, NX-OS, IOS-XR).

## Personalizacao para outra rede

- **Novo range de IPs:** altere `$IpInicio`/`$IpFim` (hoje aceita IP inicial e final; para CIDR como `192.168.10.0/24`, expanda a lista antes)
- **Nova planta:** altere `$Planta` — todos os arquivos de saida usam esse nome
- **Subconjunto de switches:** na Etapa 2, troque `$IpsAlvo = "TODOS"` por `$IpsAlvo = @("192.168.10.2", "192.168.10.5")`
- **Mais/menos comandos:** edite o array `$Comandos`
- **Paralelismo:** o scan e sequencial; para ranges grandes, converta o loop para `ForEach-Object -Parallel` (PowerShell 7+)

## Solucao de problemas

| Sintoma | Provavel causa |
|---|---|
| `SshOk = False` em todos | Chave nao instalada no switch; usuario sem permissao; ACL/firewall bloqueando porta 22 |
| Ping OK mas SSH falha | Verifique `show ip ssh` no switch e logs de autenticacao |
| Script "trava" pedindo senha | `BatchMode=yes` deveria impedir; confira se `$ChaveSsh` aponta para a chave correta |
| Bloco de dispositivo veio vazio | Timeout de 30s por dispositivo — aumente `$TimeoutComando` ou verifique latencia |
| Comandos com erro no `.txt` | IOS diferente — ajuste a lista `$Comandos` |

## Roadmap / ideias

- Suporte a range em notacao CIDR (`10.0.0.0/24`)
- Coleta do **FortiGate** via API REST (hoje manual)
- Exportacao dos dados para JSON/YAML para alimentar o diagrama 3D
- Geracao automatica do diagrama 3D (ex.: Three.js / mermaid)
- Testes em NX-OS / IOS-XR (`show` -> `show interface status`, etc.)
