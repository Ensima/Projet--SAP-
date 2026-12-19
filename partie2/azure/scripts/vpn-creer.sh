#!/usr/bin/env bash
# Crée la passerelle VPN Azure et le tunnel vers pfSense-LILLE.
# À lancer le jour du test, depuis chez toi. Coût : ~0,20 €/h tant que la passerelle existe.
# Usage : ./vpn-creer.sh <IP_PUBLIQUE_DE_LA_BOX>
# La clé partagée est demandée au clavier (copiée depuis KeePassXC), jamais écrite dans un fichier.
set -euo pipefail

RG="${RG:-rg-sap-maquette}"
LOC="${LOC:-swedencentral}"   # France Central interdit sur Azure for Students
VNET="${VNET:-vnet-sap}"
GW="vpngw-sap"
PIP="pip-vpngw-sap"
LNG="lng-lille"
CONN="cn-lille-azure"
SITE_PREFIXES="10.1.0.0/16 10.2.0.0/16"   # Lille + Paris (Paris passe par Lille)

if [ $# -lt 1 ]; then echo "Usage : ./vpn-creer.sh <IP publique de la box>"; exit 1; fi
BOX_IP="$1"
read -r -s -p "Clé partagée IPsec (collée depuis KeePassXC) : " PSK; echo
[ ${#PSK} -ge 20 ] || { echo "Clé trop courte (20 caractères minimum)"; exit 1; }

echo "1/5 GatewaySubnet (10.100.255.0/27)"
az network vnet subnet show -g "$RG" --vnet-name "$VNET" -n GatewaySubnet -o none 2>/dev/null || \
  az network vnet subnet create -g "$RG" --vnet-name "$VNET" -n GatewaySubnet --address-prefixes 10.100.255.0/27 -o none

echo "2/5 IP publique Standard"
az network public-ip create -g "$RG" -n "$PIP" -l "$LOC" --sku Standard --allocation-method Static -o none

echo "3/5 Passerelle VpnGw1AZ (25 à 35 min, ne ferme pas le terminal)"
az network vnet-gateway create -g "$RG" -n "$GW" -l "$LOC" --vnet "$VNET" --public-ip-addresses "$PIP" \
  --gateway-type Vpn --vpn-type RouteBased --sku VpnGw1AZ --vpn-gateway-generation Generation1 -o none

echo "4/5 Passerelle de réseau local (le site Lille vu par Azure)"
az network local-gateway create -g "$RG" -n "$LNG" -l "$LOC" --gateway-ip-address "$BOX_IP" \
  --local-address-prefixes $SITE_PREFIXES -o none

echo "5/5 Connexion IPsec + stratégie IKEv2 personnalisée"
az network vpn-connection create -g "$RG" -n "$CONN" -l "$LOC" --vnet-gateway1 "$GW" --local-gateway2 "$LNG" \
  --shared-key "$PSK" -o none
az network vpn-connection ipsec-policy add -g "$RG" --connection-name "$CONN" \
  --ike-encryption AES256 --ike-integrity SHA256 --dh-group DHGroup14 \
  --ipsec-encryption AES256 --ipsec-integrity SHA256 --pfs-group PFS2048 \
  --sa-lifetime 27000 --sa-max-size 102400000 -o none
unset PSK

echo
echo "IP publique de la passerelle Azure (à mettre comme Remote Gateway dans pfSense-LILLE) :"
az network public-ip show -g "$RG" -n "$PIP" --query ipAddress -o tsv
echo "Pense à lancer ./vpn-supprimer.sh après le test."
