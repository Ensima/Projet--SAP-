# Azure – maquette SAP (rôle 2)

Partie Azure de la maquette : ressources déployées, filtrage, tunnel IPsec avec pfSense-LILLE, procédure de test et coûts.

| | |
|---|---|
| Abonnement | Azure for Students |
| Groupe de ressources | `rg-sap-maquette` |
| Région | Sweden Central (`swedencentral`) |
| État au 19/12/2026 | Réseau et VM en place, VM libérée. Passerelle VPN créée et testée le 19/12, puis supprimée. |

## 1. Contraintes et choix

- La policy de l'abonnement n'autorise que 5 régions : `swedencentral`, `polandcentral`, `spaincentral`, `belgiumcentral`, `norwayeast`. France Central est refusée.
- En Poland Central, aucune petite taille de VM n'est disponible pour l'abonnement. Tout est donc en Sweden Central.
- La cible de la partie 1 reste France Central (HDS). Le changement ne concerne que la maquette.
- pfSense-LILLE et pfSense-PARIS sortent par la même IP publique (la box). Azure refuse deux passerelles de réseau local avec la même IP.
- Choix : un seul tunnel Lille ↔ Azure. Paris passe par Lille.
- La passerelle VPN est facturée à l'heure tant qu'elle existe : on la crée pour une séance de test et on la supprime après.
- Le réseau de l'entreprise filtre UDP 500 et 4500 : le test se fait depuis un accès résidentiel.

## 2. Schéma

![Topologie de la maquette](../../proposition_logiciel_maquette/topologie_maquette.png)

Source modifiable : `proposition_logiciel_maquette/topologie_maquette.drawio`.

## 3. Ressources

| Ressource | Nom | Paramètres | Présence |
|---|---|---|---|
| Réseau virtuel | `vnet-sap` | 10.100.0.0/16 | Permanente |
| Sous-réseau | `snet-serveurs` | 10.100.1.0/24, NSG associé, pas d'accès Internet sortant | Permanente |
| Sous-réseau | `GatewaySubnet` | 10.100.255.0/27 | Permanente |
| NSG | `nsg-snet-serveurs` | Voir section 4 | Permanente |
| VM | `vm-az01` | Ubuntu 24.04, Standard_B2ats_v2 (2 vCPU, 1 Go), IP privée fixe 10.100.1.4, pas d'IP publique | Permanente, libérée hors séance |
| Disque | `osdisk-vm-az01` | HDD Standard 30 Go | Permanente |
| IP publique | `pip-vpngw-sap` | Standard, statique | Séance de test |
| Passerelle VPN | `vpngw-sap` | VpnGw1AZ, RouteBased, Generation1, sans BGP | Séance de test |
| Passerelle de réseau local | `lng-lille` | IP publique de la box, préfixes 10.1.0.0/16 et 10.2.0.0/16 | Séance de test |
| Connexion | `cn-lille-azure` | IPsec IKEv2, stratégie personnalisée | Séance de test |

L'IP publique de la passerelle change à chaque création. `vpn-creer.sh` l'affiche à la fin. Elle se reporte dans le champ Remote Gateway de pfSense-LILLE.

![Ressources du groupe rg-sap-maquette](captures/01-ressources.png)

![Sous-réseaux de vnet-sap](captures/02-sous-reseaux.png)

## 4. Filtrage : `nsg-snet-serveurs`

Associé au sous-réseau `snet-serveurs`, règles entrantes :

| Priorité | Nom | Source | Protocole / port | Action |
|---|---|---|---|---|
| 100 | Allow-ICMP-Sites | 10.1.0.0/16, 10.2.0.0/16 | ICMP | Autoriser |
| 110 | Allow-SSH-Admin-Lille | 10.1.99.0/24, 10.1.20.0/24 | TCP 22 | Autoriser |
| 120 | Allow-Monitoring-Zabbix | 10.1.20.20/32, 10.1.20.30/32 | TCP 10050 | Autoriser |
| 130 | Allow-HTTP-Sites | 10.1.0.0/16, 10.2.0.0/16 | TCP 80 | Autoriser |
| 4000 | Deny-All-Inbound | * | * | Refuser |

- La règle par défaut AllowVnetInBound laisse passer tout ce qui vient du tag VirtualNetwork, et ce tag inclut les réseaux appris par le VPN. La règle 4000 passe avant elle et limite l'accès aux flux listés.
- Règle 120 : .20 = SRV-GLPI, .30 = SRV-ZABBIX si Zabbix est séparé de GLPI (branche `GLPI-ZABBIX`). On retire l'adresse inutile quand le choix est fait.

![Règles entrantes du NSG](captures/03-nsg.png)

## 5. `vm-az01`

- Joue le serveur hébergé chez l'hébergeur HDS.
- IP privée fixe 10.100.1.4. Pas d'IP publique, pas de sortie Internet.
- Service `sap-web` (serveur HTTP Python, port 80) : page de test pour vérifier le passage dans le tunnel.
- Compte `azureadmin`, authentification par clé SSH uniquement. La clé privée n'est pas dans le dépôt.
- SSH joignable seulement à travers le tunnel, depuis 10.1.99.0/24 et 10.1.20.0/24. Sans tunnel : `az vm run-command`.

![vm-az01 : réseau](captures/04-vm-az01.png)

## 6. Tunnel IPsec

### Paramètres

| Paramètre | Azure (`cn-lille-azure`) | pfSense-LILLE |
|---|---|---|
| Version IKE | IKEv2 | IKEv2 |
| Authentification | Clé partagée | Mutual PSK |
| Phase 1 chiffrement / intégrité | AES256 / SHA256 | AES 256 bits / SHA256 |
| Groupe DH | DHGroup14 | 14 (2048 bit) |
| Durée de vie phase 1 | 28 800 s (fixe côté Azure) | 28800 |
| Phase 2 chiffrement / intégrité | AES256 / SHA256 | ESP, AES 256 bits / SHA256 |
| PFS | PFS2048 | 14 (2048 bit) |
| Durée de vie phase 2 | 27 000 s, 102 400 000 Ko | 27000 |
| Type | RouteBased | Tunnel IPv4 |
| Initiateur | Répondeur | pfSense-LILLE (derrière les NAT) |

Clé partagée : 32 caractères minimum, stockée dans KeePassXC (entrée « SAP – IPsec Lille-Azure »). Elle ne passe ni par un message, ni par un fichier, ni par le dépôt. `vpn-creer.sh` la lit en saisie masquée.

![Passerelle vpngw-sap](captures/05-vpngw-sap.png)

![Stratégie IPsec/IKE de cn-lille-azure](captures/06-cn-lille-azure.png)

### pfSense-LILLE, phase 1

VPN → IPsec → Tunnels → Add P1

| Champ | Valeur |
|---|---|
| Key Exchange version | IKEv2 |
| Internet Protocol | IPv4 |
| Interface | WAN |
| Remote Gateway | IP publique de `vpngw-sap` |
| Authentication Method | Mutual PSK |
| My identifier | IP address : IP publique de la box (sinon pfSense s'annonce en 100.64.1.2) |
| Peer identifier | Peer IP address |
| Encryption | AES 256 bits, SHA256, DH 14 |
| Life Time | 28800 |
| NAT Traversal | Auto (Force si le tunnel ne monte pas) |
| Dead Peer Detection | Activé, 10 s, 5 essais |
| Split connections | Coché |

### pfSense-LILLE, phase 2

| Champ | P2 Lille | P2 Paris via Lille |
|---|---|---|
| Mode | Tunnel IPv4 | Tunnel IPv4 |
| Local Network | 10.1.0.0/16 | 10.2.0.0/16 |
| Remote Network | 10.100.0.0/16 | 10.100.0.0/16 |
| Protocol | ESP | ESP |
| Encryption / Hash | AES 256 bits / SHA256 | AES 256 bits / SHA256 |
| PFS key group | 14 | 14 |
| Life Time | 27000 | 27000 |
| Automatically ping host | 10.100.1.4 | (vide) |

Firewall → Rules → IPsec : autoriser 10.100.0.0/16 vers 10.1.0.0/16 et 10.2.0.0/16.

### Paris via Lille

1. P2 « Paris via Lille » ci-dessus sur le tunnel Azure de pfSense-LILLE.
2. Tunnel Lille ↔ Paris, nouvelle P2 :
   - pfSense-LILLE : local 10.100.0.0/16, remote 10.2.0.0/16 ;
   - pfSense-PARIS : local 10.2.0.0/16, remote 10.100.0.0/16.
3. Règles IPsec sur les deux pfSense pour 10.2.0.0/16 ↔ 10.100.0.0/16.

À faire après validation de Lille seul.

## 7. Procédure de test

### Avant la séance

- Vérifier l'absence de CGNAT : IP WAN affichée par la box = résultat de `curl ifconfig.me`. Une IP WAN en 100.64.0.0/10 ou différente = CGNAT, l'IPsec ne passera pas (plan B WireGuard).
- Communiquer l'IP publique de la box (hors GitHub).
- Maquette GNS3 démarrée, pfSense-LILLE joint 8.8.8.8.

### Côté Azure (environ 35 min avant)

`az login` avec validation MFA (sans MFA, Azure refuse les modifications).

```bash
cd azure/scripts
./vm-demarrer.sh
./vpn-creer.sh <IP_PUBLIQUE_BOX>
```

Puis sur pfSense-LILLE : configuration de la section 6, Status → IPsec → Connect P1 and P2s.

### Vérifications

| # | Où | Commande / écran | Attendu |
|---|---|---|---|
| 1 | pfSense-LILLE, Status → IPsec | Phases 1 et 2 | ESTABLISHED / INSTALLED |
| 2 | Portail, `vpngw-sap` → Connexions | `cn-lille-azure` | Connecté, compteurs entrée/sortie |
| 3 | VPCS VLAN 10 Lille | `ping 10.100.1.4` | Réponses |
| 4 | PC-LILLE, navigateur | `http://10.100.1.4` | Page de test `sap-web` |
| 5 | Poste VLAN 99 ou 20 | `ssh azureadmin@10.100.1.4` | Connexion par clé |
| 6 | Poste VLAN 10 | `ssh 10.100.1.4` | Refusé (NSG) |
| 7 | PC-PARIS | `ping 10.100.1.4` | Réponses (via Lille) |

Statut en ligne de commande :

```bash
az network vpn-connection show -g rg-sap-maquette -n cn-lille-azure --query connectionStatus -o tsv
```

Une capture par vérification réussie.

### Fin de séance

```bash
./vpn-supprimer.sh
./vm-arreter.sh
./etat.sh
```

Après `etat.sh`, il ne doit rester que `vnet-sap`, `nsg-snet-serveurs`, la carte réseau et le disque de `vm-az01`, et la VM à l'état « libérée ».

### Dépannage

| Symptôme (pfSense, System Logs → IPsec) | Piste |
|---|---|
| NO_PROPOSAL_CHOSEN | Un paramètre diffère du tableau de la section 6 |
| AUTHENTICATION_FAILED | Clé partagée ou My identifier |
| Aucun log | Le trafic ne sort pas : NAT de R-FAI (`show nat source translations`), sortie Internet de la GNS3 VM, box |
| Négociation qui échoue derrière les NAT | NAT Traversal sur Force, puis Réinitialiser sur `vpngw-sap` |
| Toujours bloqué | Plan B : VM WireGuard dans `snet-serveurs` (TOPOLOGIE.md, étape 6) |

## 8. Coûts

Prix catalogue Azure HT, Sweden Central, relevés le 19/12/2026. La maquette consomme le crédit Azure for Students : rien n'est payé par le groupe.

| Ressource | Prix | Facturé |
|---|---|---|
| Passerelle VpnGw1AZ | 0,1914 €/h | Tant qu'elle existe (10 tunnels S2S inclus) |
| IP publique Standard | 0,0046 €/h | Tant qu'elle existe |
| VM Standard_B2ats_v2 Linux | 0,0089 €/h | VM démarrée |
| Disque HDD Standard 30 Go | 1,40 €/mois | Toujours |
| VNet, NSG, passerelle de réseau local, trafic sortant < 100 Go/mois | 0 € | |

| Poste | Calcul | Montant HT |
|---|---|---|
| Une séance de test de 4 h | 4 × (0,1914 + 0,0046 + 0,0089) | 0,82 € |
| Maquette sur un mois : 3 séances de 4 h + démo de 8 h | 20 h × 0,2049 + 1,40 | 5,50 € |
| Passerelle oubliée un mois | 730 × (0,1914 + 0,0046) | 143 € |
| Production : passerelle VpnGw1AZ 24/7 (référence pour le budget) | 730 × 0,196 | 143 €/mois, environ 1 720 €/an |

En production, une VpnGw1AZ accepte jusqu'à 10 tunnels site à site, assez pour les 5 sites. Cette ligne vaut si l'interconnexion vers l'hébergeur passe par une passerelle Azure et non par un pare-feu virtuel.

Garde-fous : budget `Budget-sap` avec alerte à 20 €/mois, `vpn-supprimer.sh` et `vm-arreter.sh` en fin de séance, contrôle par `etat.sh`.

## 9. Scripts

| Script | Rôle |
|---|---|
| `vpn-creer.sh <IP_box>` | Crée `pip-vpngw-sap`, `vpngw-sap`, `lng-lille`, `cn-lille-azure` et la stratégie IPsec, affiche l'IP de la passerelle |
| `vpn-supprimer.sh` | Supprime ces 4 ressources |
| `vm-demarrer.sh` / `vm-arreter.sh` | Démarre / libère `vm-az01` |
| `etat.sh` | Ressources présentes, état de la VM, passerelle et tunnel |
