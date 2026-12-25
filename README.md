# scan-redes

Ferramentas PowerShell para inventario e mapeamento de redes industriais/IT com switches Cisco.

## Estrutura

| Script | Etapa | Descricao |
|---|---|---|
| `Scan-Switches.ps1` | 1 | Varre range de IPs: ping + teste de handshake SSH com chave |
| `Collect-SwitchInfo.ps1` | 2 | Coleta inventario completo via SSH (show vlans, interfaces, trunks, STP, logs, alarmes...) em um unico `.txt` |
| `Gerar-MapaHtml.ps1` | auto | Gera `MapaRede_<PLANTA>.html` (2D semi-pronto) para refinar com Copilot e dados do FortiGate |

## Uso

1. Edite o bloco `CONFIGURACAO` em cada script (nome da planta, range de IPs, usuario SSH, caminho da chave).
2. Rode a etapa 1:

```powershell
powershell -ExecutionPolicy Bypass -File .\Scan-Switches.ps1
```

3. Rode a etapa 2 (gera o `.txt` e o `.html` automaticamente):

```powershell
powershell -ExecutionPolicy Bypass -File .\Collect-SwitchInfo.ps1
```

## Requisitos

- Windows Server 2025 (ou Windows com OpenSSH Client)
- Chave SSH publica ja instalada nos switches
- Conta com permissao de leitura na rede
