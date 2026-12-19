# Partie Azure de la maquette : réseau, VM, NSG et tunnel vers Lille

Rôle 2 (pare-feu et Azure). Ce document répond aux questions posées pour relier la maquette GNS3 à Azure. Il sert aussi de fiche Azure pour le dossier final.

État au **19/12/2026** : la partie Azure est **construite et vérifiée**. La passerelle VPN a été créée pour de vrai, contrôlée, puis supprimée pour ne pas consommer le crédit. **Rien ne tourne entre deux séances.**

## Réponses rapides

| Question | Réponse |
|---|---|
| On crée vpngw-sap (VpnGw1AZ) pour un vrai test ? | **Oui, mais seulement le soir du test**, puis on la supprime. Elle a été créée le 19/12 sans erreur sur notre abonnement (il ne bloque pas ce type de passerelle). Création : environ 25 min. Coût : **0,196 €/h** (passerelle 0,191 € + IP publique 0,005 €), soit moins de 1 € pour une soirée de test de 4 h. |
| Crédit restant ? | **96,09 $ sur 100 $** au 19/12, 93,88 $ une fois les charges en cours comptées (environ 85 €). Consommé depuis le début : environ 5,50 €, dont 4,77 € pour une IP publique oubliée depuis le 5 novembre (supprimée le 19/12). |
| Deux pfSense derrière la même IP publique ? | **Non, Azure refuse.** Chaque passerelle de réseau local (site) doit avoir une IP publique différente. On fait donc **un seul tunnel, Lille ↔ Azure**, et **Paris passe par Lille** (Lille joue le hub, comme le siège dans l'architecture cible). Voir [Paris via Lille](#paris-via-lille). |
| Espace d'adresses, sous-réseaux, IP de vm-az01 ? | VNet **10.100.0.0/16**, `snet-serveurs` **10.100.1.0/24**, `GatewaySubnet` **10.100.255.0/27**, **vm-az01 = 10.100.1.4** (IP privée fixe). Tes notes sont bonnes. |
| Paramètres IPsec ? | **IKEv2, AES-256, SHA-256, DH 14 (2048 bits), PFS 14**, durée IKE 28 800 s, durée IPsec 27 000 s. Détail dans [Paramètres IPsec](#paramètres-ipsec). Clé partagée : **par KeePassXC uniquement**. |
| vm-az01 tourne en ce moment ? | **Non, elle est libérée** (*deallocated*) : le calcul n'est plus facturé, seul son disque coûte environ 1,40 €/mois. On la démarre le jour du test (1 minute). |
| Le réseau de l'entreprise bloque l'IPsec | D'accord : le test se fait **depuis chez toi**. Vérifie avant que ta box n'est pas en CGNAT (voir [Avant le test](#avant-le-test-chez-toi)). |

> **Changement par rapport à TOPOLOGIE.md : la région.** L'abonnement *Azure for Students* n'autorise que 5 régions : Sweden Central, Poland Central, Spain Central, Belgium Central et Norway East. **France Central est interdite** (capture 01). En Poland Central, aucune petite VM n'est proposée à notre abonnement. Tout est donc en **Sweden Central**. Dans l'architecture cible (partie 1), on garde France Central, certifiée HDS : ce changement ne concerne que la maquette.

## Ce qui existe dans Azure

Abonnement *Azure for Students*, groupe de ressources **`rg-sap-maquette`**, région **Sweden Central**. Toutes les ressources portent les étiquettes `projet=SAP` et `env=maquette`.

| Ressource | Nom | Détail | Permanente ? |
|---|---|---|---|
| Réseau virtuel | `vnet-sap` | 10.100.0.0/16 | Oui (gratuit) |
| Sous-réseau des serveurs | `snet-serveurs` | 10.100.1.0/24, NSG associé, **pas d'accès Internet sortant** | Oui (gratuit) |
| Sous-réseau de la passerelle | `GatewaySubnet` | 10.100.255.0/27 (nom imposé par Azure) | Oui (gratuit) |
| Groupe de sécurité réseau | `nsg-snet-serveurs` | Voir [NSG](#nsg--règles-de-filtrage) | Oui (gratuit) |
| Machine virtuelle | `vm-az01` | Ubuntu 24.04, Standard_B2ats_v2 (2 vCPU, 1 Go), **10.100.1.4 fixe, aucune IP publique** | Oui, **libérée** entre les séances |
| Disque | `osdisk-vm-az01` | HDD standard 30 Go | Oui (environ 1,40 €/mois) |
| IP publique | `pip-vpngw-sap` | Standard, statique | **Non, le soir du test seulement** |
| Passerelle VPN | `vpngw-sap` | VpnGw1AZ, route-based, Generation1 | **Non, le soir du test seulement** |
| Passerelle de réseau local | `lng-lille` | IP publique de ta box ; préfixes 10.1.0.0/16 et 10.2.0.0/16 | Non |
| Connexion | `cn-lille-azure` | IPsec IKEv2, stratégie personnalisée | Non |

> **L'IP publique de la passerelle Azure change à chaque création.** Le 19/12 c'était `20.240.135.104`, mais elle n'existe plus. Le script `vpn-creer.sh` affiche la nouvelle IP à la fin : c'est elle qu'on met dans le champ *Remote Gateway* de pfSense-LILLE. Si on veut une IP fixe, on garde `pip-vpngw-sap` entre les séances : environ 3,40 €/mois.

### vm-az01

- Elle joue le « serveur hébergé chez l'hébergeur HDS ».
- Elle sert une **page de test sur le port 80** : `http://10.100.1.4`, avec le message « Si tu lis cette page depuis PC-LILLE, le tunnel IPsec Lille ↔ Azure fonctionne ». Comme elle n'a pas d'accès Internet, la page est servie par Python, qui est déjà installé (service `sap-web`).
- **Elle ne sort pas sur Internet.** C'est le choix par défaut d'Azure pour les nouveaux sous-réseaux, et un bon argument de sécurité (capture 05).
- **Administration** : SSH avec l'utilisateur `azureadmin` et une **clé** (pas de mot de passe). La clé privée est sur le Mac d'Ernest, jamais dans GitHub. SSH n'est joignable qu'**à travers le tunnel**, depuis 10.1.99.0/24 (management) ou 10.1.20.0/24 (serveurs). Sans tunnel, on administre avec `az vm run-command`.

## NSG : règles de filtrage

`nsg-snet-serveurs` est associé au sous-réseau `snet-serveurs`, en entrée (capture 03).

| Priorité | Nom | Source | Port | Action | Pourquoi |
|---|---|---|---|---|---|
| 100 | Allow-ICMP-Sites | 10.1.0.0/16, 10.2.0.0/16 | ICMP | Autoriser | Ping depuis Lille et Paris (test du tunnel) |
| 110 | Allow-SSH-Admin-Lille | 10.1.99.0/24, 10.1.20.0/24 | TCP 22 | Autoriser | Administration depuis le VLAN management et les serveurs uniquement |
| 120 | Allow-Monitoring-Zabbix | 10.1.20.20/32 | TCP 10050 | Autoriser | Supervision par SRV-GLPI/Zabbix (si Rayan installe l'agent) |
| 130 | Allow-HTTP-Sites | 10.1.0.0/16, 10.2.0.0/16 | TCP 80 | Autoriser | Page de test (démo « accès à une ressource cloud ») |
| 4000 | Deny-All-Inbound | tout | tout | **Refuser** | Bloque tout le reste |

Pourquoi une règle 4000 « tout refuser » ? Par défaut, Azure autorise tout le trafic venant du « VirtualNetwork », et ce groupe **inclut les réseaux appris par le VPN**. Sans cette règle, tout Lille et tout Paris pourraient joindre la VM sur tous les ports. Avec elle, on applique le **moindre privilège**, comme sur les pfSense.

## Paramètres IPsec

Azure utilise une **stratégie IPsec/IKE personnalisée** sur la connexion (capture 08). Côté pfSense-LILLE, il faut mettre **exactement** les mêmes valeurs, sinon le tunnel ne monte pas.

| Paramètre | Azure (connexion `cn-lille-azure`) | pfSense-LILLE |
|---|---|---|
| Version IKE | IKEv2 | Phase 1 → *Key Exchange version* : **IKEv2** |
| Authentification | Clé partagée (PSK) | *Mutual PSK*, clé **copiée depuis KeePassXC** |
| Chiffrement phase 1 | AES256 | **AES, 256 bits** |
| Intégrité phase 1 | SHA256 | **SHA256** |
| Groupe DH | DHGroup14 | **14 (2048 bit)** |
| Durée de vie IKE | 28 800 s (fixe chez Azure) | *Life Time* : **28800** |
| Chiffrement phase 2 | AES256 | ESP, **AES 256 bits** |
| Intégrité phase 2 | SHA256 | **SHA256** |
| PFS | PFS2048 (groupe 14) | *PFS key group* : **14 (2048 bit)** |
| Durée de vie IPsec | 27 000 s, 102 400 000 Ko | *Life Time* : **27000** |
| Type de VPN | Route-based (accepte tous les sélecteurs) | Phase 2 en mode **Tunnel IPv4** |
| Qui démarre le tunnel | Azure attend | **pfSense démarre** (il est derrière 3 NAT) |

**La clé partagée** : 32 caractères aléatoires au moins, générée dans KeePassXC (entrée « SAP – IPsec Lille-Azure »). Elle ne va **jamais** dans Discord, un mail, GitHub ou un fichier. Le script la demande au clavier et ne l'enregistre pas.

### Configuration pfSense-LILLE pas à pas

*VPN → IPsec → Tunnels → Add P1*

| Champ | Valeur |
|---|---|
| Description | `Azure` |
| Key Exchange version | IKEv2 |
| Internet Protocol | IPv4 |
| Interface | WAN |
| Remote Gateway | IP publique Azure affichée par `vpn-creer.sh` |
| Authentication Method | Mutual PSK |
| My identifier | **IP address** → **l'IP publique de ta box** (pfSense est derrière des NAT : sans ça, il s'annonce en 100.64.1.2 et Azure peut refuser) |
| Peer identifier | Peer IP address |
| Pre-Shared Key | depuis KeePassXC |
| Encryption Algorithm | AES, 256 bits, SHA256, DH 14 |
| Life Time | 28800 |
| NAT Traversal | Auto (essaie **Force** si le tunnel ne monte pas) |
| Dead Peer Detection | coché (10 s, 5 essais) |
| Split connections | **coché** (Azure attend un sous-réseau par association de sécurité) |

*Show Phase 2 Entries → Add P2* (une entrée par réseau)

| Champ | P2 n°1 (Lille) | P2 n°2 (Paris via Lille) |
|---|---|---|
| Mode | Tunnel IPv4 | Tunnel IPv4 |
| Local Network | Network **10.1.0.0/16** | Network **10.2.0.0/16** |
| Remote Network | Network **10.100.0.0/16** | Network **10.100.0.0/16** |
| Protocol | ESP | ESP |
| Encryption | AES 256 bits | AES 256 bits |
| Hash | SHA256 | SHA256 |
| PFS key group | 14 | 14 |
| Life Time | 27000 | 27000 |
| Automatically ping host | **10.100.1.4** (garde le tunnel ouvert) | vide |

*Firewall → Rules → IPsec* : ajouter **Pass, source 10.100.0.0/16, destination 10.1.0.0/16** (et 10.2.0.0/16). Le trafic qui part des VLAN vers Azure est déjà autorisé par les règles des VLAN.

### Paris via Lille

Azure ne connaît qu'un site, `lng-lille`, auquel on a déclaré **10.1.0.0/16 et 10.2.0.0/16**. Il renvoie donc le trafic destiné à Paris dans le tunnel de Lille. Il reste à faire passer Paris par Lille :

1. **pfSense-LILLE** : la P2 n°2 ci-dessus (10.2.0.0/16 ↔ 10.100.0.0/16 dans le tunnel Azure).
2. **Tunnel Lille ↔ Paris**, en plus de la P2 qui existe déjà (10.1.0.0/16 ↔ 10.2.0.0/16) :
   - sur **pfSense-LILLE** : P2 *Local* **10.100.0.0/16** → *Remote* **10.2.0.0/16** ;
   - sur **pfSense-PARIS** : P2 *Local* **10.2.0.0/16** → *Remote* **10.100.0.0/16**.
3. Règles *Firewall → Rules → IPsec* sur les deux pfSense pour laisser passer 10.2.0.0/16 ↔ 10.100.0.0/16.

Test : depuis PC-PARIS, `ping 10.100.1.4`. **Commence par Lille seul.** Paris est un bonus une fois que Lille ↔ Azure marche.

## Déroulé du test (chez toi)

### Avant le test, chez toi
1. **CGNAT** : compare l'IP WAN affichée dans l'interface de ta box avec celle de https://ifconfig.me. Si elles sont différentes, ou si l'IP de la box commence par **100.64 à 100.127**, tu es en CGNAT : l'IPsec ne passera pas, et il faut passer au plan B WireGuard.
2. Note l'IP publique de ta box (`curl ifconfig.me` sur le PC maquette) et envoie-la à Ernest. Elle n'est pas secrète, mais ne la mets pas dans GitHub.
3. La maquette GNS3 tourne, et pfSense-LILLE pingue 8.8.8.8 (option 7).

### Côté Azure (Ernest, environ 50 minutes avant)
```bash
cd azure/scripts
./vm-demarrer.sh                      # vm-az01 démarre (1 min)
./vpn-creer.sh <IP_PUBLIQUE_BOX>      # environ 45 min ; demande la clé KeePassXC ; affiche l'IP Azure
```

### Côté pfSense-LILLE
Configuration ci-dessus, avec l'IP Azure donnée par le script. Ensuite, *Status → IPsec* → **Connect P1 and P2s**.

### Vérifications (une capture d'écran à chaque étape)
| # | Où | Quoi | Résultat attendu |
|---|---|---|---|
| 1 | pfSense *Status → IPsec* | Phase 1 et phase 2 | **ESTABLISHED** / **INSTALLED** |
| 2 | Portail Azure → `vpngw-sap` → *Connexions* | Statut de `cn-lille-azure` | **Connecté**, avec des octets entrants et sortants |
| 3 | VPCS-L10 | `ping 10.100.1.4` | Réponses |
| 4 | PC-LILLE (navigateur) | `http://10.100.1.4` | Page « VM-AZ01 : serveur hébergé dans Azure » |
| 5 | SRV-AD01 ou un poste du VLAN 99 | `ssh azureadmin@10.100.1.4` (clé d'Ernest) | Connexion OK |
| 6 | Un poste du VLAN 10 | `ssh 10.100.1.4` | **Refusé par le NSG** (preuve du filtrage) |
| 7 | PC-PARIS (bonus) | `ping 10.100.1.4` | Réponses (Paris via Lille) |

Statut côté Azure en ligne de commande :
`az network vpn-connection show -g rg-sap-maquette -n cn-lille-azure --query connectionStatus -o tsv` → `Connected`.

### Fin de séance (obligatoire)
```bash
./vpn-supprimer.sh   # supprime la connexion, la passerelle, son IP et lng-lille
./vm-arreter.sh      # libère vm-az01
./etat.sh            # vérifie qu'il ne reste que le VNet, le NSG, la VM libérée et son disque
```

### Si le tunnel ne monte pas
- *Status → System Logs → IPsec* sur pfSense :
  - `NO_PROPOSAL_CHOSEN` : un paramètre de la table IPsec diffère ;
  - `AUTHENTICATION_FAILED` : la clé ou le *My identifier* ne correspond pas ;
  - aucun message : le trafic ne sort pas (NAT, box).
- Vérifie que R-FAI fait bien le NAT (`show nat source translations`) et que la GNS3 VM sort sur Internet.
- Passe *NAT Traversal* sur **Force**.
- Côté Azure : `vpngw-sap` → *Réinitialiser*, ou *Connexions → cn-lille-azure → Dépanner*.
- **Toujours bloqué après une demi-journée** : plan B WireGuard (TOPOLOGIE.md, étape 6). On ajoute une petite VM WireGuard dans `snet-serveurs` à la place de la passerelle, pour quelques centimes.

## Captures

Les captures du dossier `captures/` sont des **sorties réelles de l'Azure CLI** du 19/12/2026, mises en forme. Les identifiants d'abonnement et de tenant n'y figurent pas.

| # | Capture | Ce qu'elle montre |
|---|---|---|
| 01 | [Régions autorisées](captures/01-policy-regions.png) | Pourquoi on est en Sweden Central |
| 02 | [VNet et sous-réseaux](captures/02-vnet.png) | 10.100.0.0/16, snet-serveurs, GatewaySubnet, pas de sortie Internet |
| 03 | [Règles du NSG](captures/03-nsg.png) | Moindre privilège |
| 04 | [vm-az01](captures/04-vm.png) | Taille, IP 10.100.1.4, aucune IP publique |
| 05 | [Vérification dans la VM](captures/05-vm-verif.png) | Page de test OK, Internet sortant bloqué |
| 06 | [Passerelle VPN](captures/06-vpngw.png) | VpnGw1AZ créée et opérationnelle |
| 07 | [Site local Lille](captures/07-lng.png) | Préfixes 10.1.0.0/16 et 10.2.0.0/16 |
| 08 | [Connexion et stratégie IPsec](captures/08-connexion-ipsec.png) | IKEv2, AES256, SHA256, DH14, PFS2048 |
| 09 | [Coût et crédit](captures/09-cout-credit.png) | Consommé par service, crédit restant |
| 10 | [État final](captures/10-etat-final.png) | Après la séance, plus rien de payant ne tourne |


### Les captures

**01. Régions autorisées** : Pourquoi on est en Sweden Central

![Régions autorisées](captures/01-policy-regions.png)

**02. VNet et sous-réseaux** : 10.100.0.0/16, snet-serveurs, GatewaySubnet, pas de sortie Internet

![VNet et sous-réseaux](captures/02-vnet.png)

**03. Règles du NSG** : Moindre privilège

![Règles du NSG](captures/03-nsg.png)

**04. vm-az01** : Taille, IP 10.100.1.4, aucune IP publique

![vm-az01](captures/04-vm.png)

**05. Vérification dans la VM** : Page de test OK, Internet sortant bloqué

![Vérification dans la VM](captures/05-vm-verif.png)

**06. Passerelle VPN** : VpnGw1AZ créée et opérationnelle

![Passerelle VPN](captures/06-vpngw.png)

**07. Site local Lille** : Préfixes 10.1.0.0/16 et 10.2.0.0/16

![Site local Lille](captures/07-lng.png)

**08. Connexion et stratégie IPsec** : IKEv2, AES256, SHA256, DH14, PFS2048

![Connexion et stratégie IPsec](captures/08-connexion-ipsec.png)

**09. Coût et crédit** : Consommé par service, crédit restant

![Coût et crédit](captures/09-cout-credit.png)

**10. État final** : Après la séance, plus rien de payant ne tourne

![État final](captures/10-etat-final.png)

**À ajouter le jour du test** (le portail et pfSense ne peuvent être capturés qu'à ce moment-là) : les vérifications 1 à 7 ci-dessus, plus *Cost Management → Analyse des coûts* filtré sur `rg-sap-maquette` pour la soutenance.

## Coûts Azure (pour le document de gestion)

Prix catalogue Microsoft (API *Azure Retail Prices*), en euros hors taxes, région Sweden Central, relevés le 19/12/2026. Ils sont pris sur le crédit *Azure for Students* : **aucune dépense réelle pour le groupe**.

| Élément | Prix unitaire | Facturé quand |
|---|---|---|
| Passerelle VPN VpnGw1AZ | 0,1914 €/h | Tant qu'elle existe (même sans trafic) |
| IP publique Standard (passerelle) | 0,0046 €/h | Tant qu'elle existe, même non attachée |
| Tunnels site à site | 0 € (10 inclus avec VpnGw1AZ) | |
| VM Standard_B2ats_v2 (Linux) | 0,0089 €/h | Seulement quand elle tourne |
| Disque HDD standard 30 Go (S4) | 1,40 €/mois | Toujours, même VM libérée |
| VNet, sous-réseaux, NSG | 0 € | |
| Données sortantes | 0 € (100 premiers Go par mois offerts) | |

| Scénario | Calcul | Coût |
|---|---|---|
| Une séance de test de 4 h (passerelle + IP + VM) | 4 × (0,1914 + 0,0046 + 0,0089) | **≈ 0,82 €** |
| Projet complet : 3 séances de 4 h + jour de démo de 8 h, disque 1 mois | 20 h × 0,2049 + 1,40 | **≈ 5,50 €** |
| Déjà consommé au 19/12 (dont 4,77 € d'IP oubliée) | Cost Management | **≈ 5,52 €** |
| **Total estimé de la partie Azure** | | **≈ 11 € sur environ 85 € de crédit** |
| À éviter : passerelle oubliée un mois | 730 h × 0,196 | ≈ 143 €, soit **plus que tout le crédit** |

Protections en place : **budget `Budget-sap` de 20 €/mois** avec alerte, suppression de la passerelle après chaque séance (`vpn-supprimer.sh`) et contrôle avec `etat.sh`.

Pour comparer avec la cible réelle (partie 1) : en production, un VpnGw1AZ allumé en permanence coûte environ 140 €/mois. C'est l'ordre de grandeur à prévoir si l'hébergeur HDS est Azure et qu'on n'utilise pas de pare-feu virtuel.

## Scripts

Dans `scripts/`. Ils demandent l'Azure CLI et une connexion avec **MFA** (`az login`), sans quoi Azure refuse toute modification.

| Script | Rôle |
|---|---|
| `vpn-creer.sh <IP_box>` | Crée l'IP publique, la passerelle VpnGw1AZ, `lng-lille`, la connexion et la stratégie IPsec |
| `vpn-supprimer.sh` | Supprime tout ce qui est facturé à l'heure côté VPN |
| `vm-demarrer.sh` / `vm-arreter.sh` | Démarre ou libère vm-az01 |
| `etat.sh` | Montre ce qui existe et ce qui coûte |
