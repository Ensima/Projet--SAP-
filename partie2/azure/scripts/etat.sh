#!/usr/bin/env bash
# Affiche ce qui existe dans le groupe et ce qui coûte à l'heure.
RG="${RG:-rg-sap-maquette}"
echo "== Ressources"; az resource list -g "$RG" --query "[].{Nom:name,Type:type}" -o table
echo "== VM"; az vm list -g "$RG" -d --query "[].{Nom:name,Etat:powerState,IP:privateIps}" -o table
echo "== Passerelle VPN (0,19 €/h si présente)"; az network vnet-gateway list -g "$RG" --query "[].{Nom:name,SKU:sku.name,Etat:provisioningState}" -o table
echo "== Tunnel"; az network vpn-connection list -g "$RG" --query "[].{Nom:name,Statut:connectionStatus}" -o table 2>/dev/null
