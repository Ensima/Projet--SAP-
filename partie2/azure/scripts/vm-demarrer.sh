#!/usr/bin/env bash
# Démarre vm-az01 (IP privée fixe 10.100.1.4). Coût : ~0,01 €/h tant qu'elle tourne.
RG="${RG:-rg-sap-maquette}"; VM="${VM:-vm-az01}"
az vm start -g "$RG" -n "$VM" && az vm get-instance-view -g "$RG" -n "$VM" --query "instanceView.statuses[1].displayStatus" -o tsv
