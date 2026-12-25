# ============================================================
# CONFIG DA FILIAL - copie esta pasta para cada nova filial
# e ajuste os valores abaixo.
# ============================================================

# Nome da filial/planta - usado nos nomes dos arquivos gerados
$Planta = "EXEMPLO_A"            # <<< PREENCHER

# Range de IPs dos switches Cisco desta filial
$IpInicio = "192.168.10.1"       # <<< PREENCHER (primeiro IP)
$IpFim    = "192.168.10.50"      # <<< PREENCHER (ultimo IP)

# Porta SSH dos switches
$SshPort = 22

# OPCIONAL: coletar apenas alguns switches (comente se quiser todos)
# $IpsColetar = @("192.168.10.2", "192.168.10.5")

# OPCIONAL: lista customizada de comandos (comente para usar o padrao)
# $Comandos = @("show version", "show vlan brief", "show cdp neighbors detail")
