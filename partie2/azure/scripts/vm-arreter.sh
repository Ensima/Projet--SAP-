#!/usr/bin/env bash
# Libère vm-az01 (plus de facturation du calcul ; le disque reste facturé, quelques centimes/jour).
RG="${RG:-rg-sap-maquette}"; VM="${VM:-vm-az01}"
az vm deallocate -g "$RG" -n "$VM" && az vm get-instance-view -g "$RG" -n "$VM" --query "instanceView.statuses[1].displayStatus" -o tsv
