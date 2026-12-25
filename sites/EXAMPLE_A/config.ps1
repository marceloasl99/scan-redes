# ============================================================
# SITE CONFIG - copy this folder for each new site
# and adjust the values below.
# ============================================================

# Site/plant name - used in the generated file names
$Planta = "EXAMPLE_A"            # <<< FILL IN

# IPv4 range of this site's Cisco switches (default limit: 1024 IPs)
$IpInicio = "192.168.10.1"       # <<< FILL IN (first IP)
$IpFim    = "192.168.10.50"      # <<< FILL IN (last IP)

# SSH port of the switches
$SshPort = 22

# OPTIONAL: collect only some switches (comment out to collect all)
# $IpsColetar = @("192.168.10.2", "192.168.10.5")

# OPTIONAL: custom read-only command list.
# WARNING: for security, only 'show ...' commands without metacharacters are accepted.
# $Comandos = @("show version", "show vlan brief", "show cdp neighbors detail")
