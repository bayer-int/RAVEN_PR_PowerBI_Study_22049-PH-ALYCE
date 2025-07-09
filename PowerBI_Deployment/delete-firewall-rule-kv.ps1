Param(
    [string] $kv,
	[string] $rg,
	[string] $file	
)
if($psboundparameters.count -lt 2) {
write-host("Invalid argument: Please check your command line")
write-host("Usage: delete-firewall-rule-kv.ps1 -kv <KeyVault Name> -rg <resource-group> -file(Optional) <CSV File containing IP/CIDR>")
exit 1
}
if($psboundparameters.count -eq 2) {
write-host("Fetching the IP Address for the DevOps Pipeline Agent")
$agentIp = (Invoke-WebRequest -uri "https://ifconfig.me/ip").Content
write-host("deleting the firewall rule for agent IP - $agentIp")
az keyvault network-rule remove --name $kv --ip-address "$agentIp/32" --resource-group $rg
}
if($psboundparameters.count -eq 3) {
$csv = import-csv $file
foreach ($item in $csv) {
$ruleName = $item.Name
$ipadd = $item.CIDR
write-host("deleting the firewall rule for -- $ruleName with  the provided IP/CIDR- $ipadd")
az keyvault network-rule remove --name $kv --ip-address $ipadd --resource-group $rg
}
}

