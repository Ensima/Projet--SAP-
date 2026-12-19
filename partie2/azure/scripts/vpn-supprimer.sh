#!/usr/bin/env bash
# Supprime tout ce qui coûte à l'heure côté VPN. Garde le VNet et la VM.
set -euo pipefail
RG="${RG:-rg-sap-maquette}"
az network vpn-connection delete -g "$RG" -n cn-lille-azure 2>/dev/null || true
az network vnet-gateway delete -g "$RG" -n vpngw-sap 2>/dev/null || true
az network public-ip delete -g "$RG" -n pip-vpngw-sap 2>/dev/null || true
az network local-gateway delete -g "$RG" -n lng-lille 2>/dev/null || true
echo "Reste dans $RG :"; az resource list -g "$RG" --query "[].{Nom:name,Type:type}" -o table
