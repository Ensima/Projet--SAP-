# Partie 2 — Infrastructure Azure et interconnexion IPsec (Maquette SAP)

Périmètre : Rôle 2 (pare-feu et Azure), maquette du projet fil rouge SAP.  
Groupe de ressources : `rg-sap-maquette` (région `swedencentral`, étiquettes `projet=SAP` et `env=maquette`).  
État vérifié le 19/12/2026 : le socle réseau et la machine `vm-az01` sont déployés (VM libérée). La passerelle VPN `vpngw-sap`, la passerelle locale `lng-lille` et la connexion `cn-lille-azure` ont été testées en création le 19/12/2026 puis supprimées afin d'éviter toute facturation horaire hors séance.

## 1. Architecture déployée et choix techniques

![Architecture Azure et tunnel IPsec](captures/01-schema-azure-ipsec.png)

Trois contraintes d'exploitation structurent cette maquette :

1. **Région `swedencentral` plutôt que `francecentral`**  
   L'abonnement *Azure for Students* applique une Azure Policy limitant les déploiements à 5 régions : `swedencentral`, `polandcentral`, `spaincentral`, `belgiumcentral` et `norwayeast`. `francecentral` est refusée par cette politique. `polandcentral` ne proposant pas de petit gabarit de VM disponible sur l'abonnement, les ressources de la maquette ont été placées en `swedencentral`. L'architecture cible de production (partie 1) reste prévue en `France Central`, certifiée HDS.

2. **Passerelle VPN `VpnGw1AZ` déployée à la demande**  
   La passerelle `vpngw-sap` (SKU `VpnGw1AZ`, route-based, génération 1) est acceptée par l'abonnement et se crée en environ 25 minutes. Comme elle est facturée à l'heure dès qu'elle existe, elle est créée uniquement avant une séance de test via `scripts/vpn-creer.sh` puis supprimée à la fin via `scripts/vpn-supprimer.sh`.

3. **Tunnel unique Lille ↔ Azure, Paris relayé par Lille**  
   Azure n'accepte pas deux passerelles de réseau local (*Local Network Gateways*) partageant la même adresse IP publique. Les deux pare-feu de la maquette (`pfSense-LILLE` et `pfSense-PARIS`) sortant par l'unique IP publique de la box du PC maquette, seul Lille établit le tunnel IPsec vers Azure. L'objet `lng-lille` déclare les deux préfixes `10.1.0.0/16` et `10.2.0.0/16`, et le trafic entre Paris et Azure transite par le tunnel Lille ↔ Paris existant.

## 2. Inventaire des ressources Azure (`rg-sap-maquette`)

| Ressource | Nom | Paramètres principaux | Cycle de vie |
|---|---|---|---|
| Réseau virtuel | `vnet-sap` | `10.100.0.0/16`, région `swedencentral` | Permanent (gratuit) |
| Sous-réseau serveurs | `snet-serveurs` | `10.100.1.0/24`, NSG associé, accès sortant par défaut désactivé (`False`) | Permanent (gratuit) |
| Sous-réseau passerelle | `GatewaySubnet` | `10.100.255.0/27` (nom imposé par Azure) | Permanent (gratuit) |
| Groupe de sécurité réseau | `nsg-snet-serveurs` | Filtrage entrant appliqué à `snet-serveurs` | Permanent (gratuit) |
| Machine virtuelle | `vm-az01` | Ubuntu 24.04 LTS, `Standard_B2ats_v2` (2 vCPU, 1 Go RAM), IP privée fixe `10.100.1.4`, aucune IP publique | Permanente, libérée hors séance |
| Disque OS | `osdisk-vm-az01` | HDD Standard 30 Go (S4) | Permanent |
| IP publique passerelle | `pip-vpngw-sap` | Standard, statique | À la demande |
| Passerelle VPN | `vpngw-sap` | `VpnGw1AZ`, `RouteBased`, `Generation1`, actif-passif, sans BGP | À la demande |
| Passerelle de réseau local | `lng-lille` | IP publique de la box ; préfixes `10.1.0.0/16` et `10.2.0.0/16` | À la demande |
| Connexion site-à-site | `cn-lille-azure` | IPsec IKEv2, stratégie personnalisée | À la demande |

L'adresse IP publique associée à `pip-vpngw-sap` change à chaque recréation de la passerelle (lors du test de provisionnement du 19/12, l'IP attribuée puis libérée était `20.240.135.104`). Le script `vpn-creer.sh` affiche la nouvelle adresse en fin d'exécution : c'est cette valeur qu'il faut reporter dans le champ *Remote Gateway* de `pfSense-LILLE`. Conserver `pip-vpngw-sap` entre deux séances pour figer l'IP représenterait environ 3,40 €/mois.

## 3. Filtrage réseau (`nsg-snet-serveurs`) et serveur `vm-az01`

### Règles entrantes du NSG

Le NSG `nsg-snet-serveurs` est associé au sous-réseau `snet-serveurs` selon le principe du moindre privilège :

| Priorité | Nom | Protocole / Port | Source | Action | Usage |
|---|---|---|---|---|---|
| 100 | `Allow-ICMP-Sites` | ICMP / `*` | `10.1.0.0/16`, `10.2.0.0/16` | Autoriser | Tests de joignabilité depuis Lille et Paris |
| 110 | `Allow-SSH-Admin-Lille` | TCP / `22` | `10.1.99.0/24`, `10.1.20.0/24` | Autoriser | Administration SSH depuis les VLAN management et serveurs |
| 120 | `Allow-Monitoring-Zabbix` | TCP / `10050` | `10.1.20.20/32` | Autoriser | Collecte agent Zabbix depuis le serveur de supervision |
| 130 | `Allow-HTTP-Sites` | TCP / `80` | `10.1.0.0/16`, `10.2.0.0/16` | Autoriser | Accès à la page HTTP de vérification |
| 4000 | `Deny-All-Inbound` | `*` / `*` | `*` | Refuser | Blocage explicite de tout autre flux entrant |

La règle `4000` est indispensable : par défaut, Azure inclut la règle `AllowVnetInBound`, dont l'étiquette `VirtualNetwork` englobe également les réseaux appris par la passerelle VPN. Sans ce refus explicite, tous les postes de Lille et Paris pourraient joindre `vm-az01` sur l'ensemble des ports.  
Note d'exploitation : si le service Zabbix est déployé sur une VM dédiée distincte de GLPI (`10.1.20.30`), il faudra mettre à jour la source de la règle `120` vers `10.1.20.30/32`.

![Régions autorisées, réseau virtuel vnet-sap et règles NSG](captures/02-azure-reseau-nsg.png)

### Configuration de `vm-az01`

La machine `vm-az01` simule un serveur applicatif hébergé côté cloud HDS :

- **Réseau** : IP privée statique `10.100.1.4`, aucune IP publique, aucune sortie Internet par défaut (`defaultOutboundAccess: False`).
- **Service de test** : service systemd `sap-web` (serveur HTTP Python, aucun paquet externe requis) répondant sur `http://10.100.1.4` (port 80) afin de valider le passage des flux applicatifs dans le tunnel.
- **Administration** : compte `azureadmin` authentifié par clé SSH uniquement (clé privée conservée hors du dépôt Git). L'accès SSH n'est ouvert qu'à travers le tunnel depuis `10.1.99.0/24` ou `10.1.20.0/24`. Hors tunnel, la maintenance s'effectue via `az vm run-command`.

![Caractéristiques de vm-az01 et vérification interne](captures/03-azure-vm-az01.png)

## 4. Interconnexion IPsec (`cn-lille-azure` ↔ `pfSense-LILLE`)

### Correspondance des paramètres IPsec/IKE

La connexion `cn-lille-azure` utilise une stratégie personnalisée. Les paramètres doivent être strictement identiques des deux côtés pour éviter un rejet en phase 1 ou phase 2.

| Paramètre | Azure (`cn-lille-azure`) | `pfSense-LILLE` |
|---|---|---|
| Version IKE | `IKEv2` | Phase 1 — *Key Exchange version* : `IKEv2` |
| Authentification | Clé partagée (PSK) | *Mutual PSK* (≥ 32 caractères, transmise via KeePassXC uniquement) |
| Chiffrement phase 1 | `AES256` | `AES` / `256 bits` |
| Intégrité phase 1 | `SHA256` | `SHA256` |
| Groupe DH phase 1 | `DHGroup14` | `14 (2048 bit)` |
| Durée de vie IKE (SA P1) | `28 800 s` (valeur fixe Azure) | *Life Time* : `28800` |
| Chiffrement phase 2 | `AES256` | `ESP` / `AES 256 bits` |
| Intégrité phase 2 | `SHA256` | `SHA256` |
| PFS phase 2 | `PFS2048` | *PFS key group* : `14 (2048 bit)` |
| Durée de vie IPsec (SA P2) | `27 000 s` / `102 400 000 Ko` | *Life Time* : `27000` |
| Mode VPN | `RouteBased` | Phase 2 en mode `Tunnel IPv4` |
| Initiation du tunnel | Attente (répondeur) | `pfSense-LILLE` initie (situé derrière les NAT) |

La clé partagée (entrée KeePassXC « SAP – IPsec Lille-Azure ») n'est stockée dans aucun fichier, script ou message. `scripts/vpn-creer.sh` la lit en saisie masquée sur le terminal.

![Validation de vpngw-sap, lng-lille et stratégie IPsec](captures/04-azure-vpn-ipsec.png)

### Paramétrage sur `pfSense-LILLE`

**Phase 1** (*VPN → IPsec → Tunnels → Add P1*) :

| Champ | Valeur |
|---|---|
| Description | `Azure` |
| Key Exchange version | `IKEv2` |
| Internet Protocol | `IPv4` |
| Interface | `WAN` |
| Remote Gateway | IP publique Azure affichée par `vpn-creer.sh` |
| Authentication Method | `Mutual PSK` |
| My identifier | `IP address` → IP publique de la box (évite que pfSense s'identifie avec son IP WAN simulée `100.64.1.2`) |
| Peer identifier | `Peer IP address` |
| Pre-Shared Key | Copiée depuis KeePassXC |
| Encryption Algorithm | `AES` / `256 bits` / `SHA256` / DH `14` |
| Life Time | `28800` |
| NAT Traversal | `Auto` (passer à `Force` en cas de blocage NAT) |
| Dead Peer Detection | Activé (`10 s`, `5` essais) |
| Split connections | Coché (une association de sécurité par sous-réseau) |

**Phase 2** (*Show Phase 2 Entries → Add P2*) — créer une entrée par site :

| Champ | P2 n°1 — Lille | P2 n°2 — Paris via Lille |
|---|---|---|
| Mode | `Tunnel IPv4` | `Tunnel IPv4` |
| Local Network | `10.1.0.0/16` | `10.2.0.0/16` |
| Remote Network | `10.100.0.0/16` | `10.100.0.0/16` |
| Protocol | `ESP` | `ESP` |
| Encryption / Hash | `AES 256 bits` / `SHA256` | `AES 256 bits` / `SHA256` |
| PFS key group | `14` | `14` |
| Life Time | `27000` | `27000` |
| Automatically ping host | `10.100.1.4` | Vide |

**Règles pare-feu** (*Firewall → Rules → IPsec*) : autoriser le trafic entrant depuis `10.100.0.0/16` vers `10.1.0.0/16` et `10.2.0.0/16` (les flux sortants depuis les VLAN vers Azure suivent les règles de filtrage des VLAN).

### Relais du site Paris via Lille

Une fois la liaison Lille ↔ Azure opérationnelle, l'accès depuis Paris s'appuie sur le tunnel Lille ↔ Paris existant :

1. Conserver la P2 n°2 ci-dessus sur le tunnel Azure de `pfSense-LILLE` (`10.2.0.0/16 ↔ 10.100.0.0/16`).
2. Sur le tunnel Lille ↔ Paris, ajouter une phase 2 supplémentaire :
   - `pfSense-LILLE` : *Local* `10.100.0.0/16` → *Remote* `10.2.0.0/16` ;
   - `pfSense-PARIS` : *Local* `10.2.0.0/16` → *Remote* `10.100.0.0/16`.
3. Ajouter sur les deux pare-feu les règles *Firewall → Rules → IPsec* autorisant `10.2.0.0/16 ↔ 10.100.0.0/16`.

## 5. Procédure de test et d'exploitation

### Prérequis avant la séance

- Réaliser le test depuis un accès résidentiel (le réseau d'entreprise bloque UDP 500 et 4500).
- Vérifier l'absence de CGNAT : comparer l'adresse IP WAN affichée dans l'interface de la box avec celle retournée par `curl ifconfig.me`. Une différence, ou une adresse dans `100.64.0.0/10`, indique un CGNAT incompatible avec IPsec site-à-site (basculer alors sur le plan B WireGuard).
- Transmettre l'IP publique de la box hors GitHub pour l'exécution de `vpn-creer.sh`.
- Vérifier que la maquette GNS3 est démarrée et que `pfSense-LILLE` atteint `8.8.8.8`.

### Démarrage côté Azure (~35 minutes avant le test)

Nécessite Azure CLI authentifié avec validation MFA (`az login`), sans quoi Azure refuse toute écriture.

```bash
cd azure/scripts
./vm-demarrer.sh                   # Démarre vm-az01 (~1 min)
./vpn-creer.sh <IP_PUBLIQUE_BOX>   # Provisionne le VPN (~25 à 35 min), lit la PSK au clavier
```

Après configuration sur `pfSense-LILLE` avec l'IP Azure affichée par le script, lancer *Status → IPsec → Connect P1 and P2s*.

### Plan de validation et captures à réaliser

Lors du test réel avec la maquette raccordée, capturer l'écran à chaque étape validée :

| # | Emplacement | Action / Vérification | Résultat attendu |
|---|---|---|---|
| 1 | `pfSense-LILLE` — *Status → IPsec* | État phases 1 et 2 | `ESTABLISHED` / `INSTALLED` |
| 2 | Portail Azure — `vpngw-sap` → *Connexions* | Statut de `cn-lille-azure` | `Connecté` avec compteurs Tx/Rx actifs |
| 3 | VPCS / poste VLAN 10 (Lille) | `ping 10.100.1.4` | Réponses ICMP |
| 4 | PC-LILLE (navigateur) | `http://10.100.1.4` | Page servie par `sap-web` |
| 5 | VLAN 99 ou VLAN 20 (Lille) | `ssh azureadmin@10.100.1.4` | Session ouverte par clé SSH |
| 6 | Poste VLAN 10 (Lille) | `ssh 10.100.1.4` | Refusé par le NSG (contrôle du filtrage) |
| 7 | PC-PARIS | `ping 10.100.1.4` | Réponses ICMP (transit Paris → Lille → Azure) |

Vérification équivalente du statut en ligne de commande :

```bash
az network vpn-connection show -g rg-sap-maquette -n cn-lille-azure --query connectionStatus -o tsv
```

Ajouter également pour le dossier final une capture *Cost Management → Analyse des coûts* filtrée sur le groupe `rg-sap-maquette`.

### Arrêt obligatoire en fin de séance

```bash
./vpn-supprimer.sh   # Supprime connexion, passerelle, IP publique et lng-lille
./vm-arreter.sh      # Libère vm-az01 (arrêt de la facturation compute)
./etat.sh            # Vérifie qu'il ne reste que le socle permanent
```

![État des ressources hors séance](captures/05-azure-etat-hors-seance.png)

### Dépannage rapide

Consulter en priorité *Status → System Logs → IPsec* sur `pfSense-LILLE` :

- `NO_PROPOSAL_CHOSEN` : divergence sur un paramètre de chiffrement, intégrité, DH ou PFS entre le tableau de la section 4 et la configuration pfSense.
- `AUTHENTICATION_FAILED` : clé partagée erronée ou *My identifier* non renseigné avec l'IP publique de la box.
- Aucun message dans les logs : trafic bloqué en amont (vérifier les règles NAT sur `R-FAI` via `show nat source translations`, la sortie Internet de la GNS3 VM et le pare-feu de la box).
- Échec de négociation derrière le double/triple NAT : forcer *NAT Traversal* à `Force`, puis réinitialiser `vpngw-sap` ou lancer l'outil *Dépanner* sur `cn-lille-azure` côté Azure.
- Blocage persistant : déployer le plan B décrit dans `TOPOLOGIE.md` (petite VM Linux WireGuard dans `snet-serveurs` à la place de la passerelle managée).

## 6. Estimation des coûts Azure (contexte projet SAP)

Tarifs catalogue HT relevés le 19/12/2026 via l'API *Azure Retail Prices* pour la région `swedencentral`. Les ressources de la maquette sont imputées sur le crédit étudiant *Azure for Students* (100 $), sans dépense directe pour le groupe.

| Ressource | Tarif unitaire HT | Facturation |
|---|---|---|
| Passerelle VPN `VpnGw1AZ` | 0,1914 €/h | Tant qu'elle existe (inclut 10 tunnels S2S) |
| IP publique Standard (`pip-vpngw-sap`) | 0,0046 €/h | Tant qu'elle existe |
| VM `Standard_B2ats_v2` (Linux) | 0,0089 €/h | Uniquement à l'état *running* |
| Disque HDD Standard 30 Go (S4) | 1,40 €/mois | Permanent (y compris VM libérée) |
| VNet, sous-réseaux, NSG, `lng-lille`, trafic sortant (< 100 Go/mois) | 0 € | — |

| Poste (projet SAP) | Hypothèse / calcul | Estimation HT |
|---|---|---|
| Séance de test unitaire (4 h) | `4 × (0,1914 + 0,0046 + 0,0089)` | **≈ 0,82 €** |
| Maquette complète sur 1 mois | 3 séances de 4 h + démo 8 h (20 h) + disque 1 mois | **≈ 5,50 €** (0 € déboursé sur crédit étudiant) |
| Risque si passerelle laissée active 1 mois | `730 × (0,1914 + 0,0046)` | ≈ 143 € (dépasse le crédit étudiant) |
| Référence production 24/7 (document de gestion) | `VpnGw1AZ` + IP statique sur `France Central` HDS | **≈ 143 €/mois** (~1 720 €/an) |

En production, une passerelle `VpnGw1AZ` supporte jusqu'à 10 tunnels site-à-site simultanés, ce qui couvre les 5 sites SAP. Cette estimation constitue la ligne de référence à intégrer au document de gestion si l'interconnexion vers le cloud HDS repose sur une passerelle managée plutôt que sur une appliance pare-feu virtuelle (NVA).

Garde-fous en place sur `rg-sap-maquette` : budget mensuel `Budget-sap` configuré avec alerte à **20 €/mois**, suppression de la passerelle après chaque test (`vpn-supprimer.sh`), libération de la VM (`vm-arreter.sh`) et contrôle final par `etat.sh`.

## 7. Scripts d'automatisation (`scripts/`)

| Script | Fonction |
|---|---|
| `vpn-creer.sh <IP_box>` | Vérifie `GatewaySubnet`, crée `pip-vpngw-sap`, `vpngw-sap`, `lng-lille`, `cn-lille-azure` et la stratégie IPsec, puis affiche l'IP Azure |
| `vpn-supprimer.sh` | Supprime les 4 ressources VPN facturées à l'heure en conservant le VNet, le NSG et la VM |
| `vm-demarrer.sh` | Démarre `vm-az01` (conserve l'IP privée `10.100.1.4`) |
| `vm-arreter.sh` | Libère `vm-az01` (`deallocated`) |
| `etat.sh` | Liste les ressources présentes dans `rg-sap-maquette`, l'état de la VM, la présence éventuelle de la passerelle et le statut du tunnel |
