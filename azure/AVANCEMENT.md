# Azure : avancement (Ernest, rôle 2 Pare-feu et Azure)

Ce fichier dit où en est la partie Azure : ce qui est fait, ce qui reste à faire, et dans quel ordre. Le pas-à-pas détaillé (champs du portail, paramètres IPsec) est dans le doc Azure du projet Claude.

## Organisation choisie

- **Deux tenants.** L'abonnement Azure for Students est dans le tenant de CESI et ne peut pas en sortir. Les ressources Azure (réseau, VM, VPN) y sont créées. L'identité (utilisateurs, MFA, synchro de l'AD) va dans un tenant à nous, `SAP Maquette`, où nous sommes administrateurs. Entra ID y est gratuit, sans abonnement.
- **Région** : Poland Central.
- **Méthode** : tout est fait une première fois à la main dans le portail, pour comprendre chaque élément. Ensuite, la VM et le VPN passent en Terraform, pour les créer et les supprimer en une commande et ne payer que pendant les tests.
- **Domaines** : `sap.local` pour l'AD de la maquette, `sapmaquetteernest.onmicrosoft.com` pour Entra ID.

## Les noms utilisés

| Élément | Nom | Valeur |
|---|---|---|
| Tenant identité | SAP Maquette | sapmaquetteernest.onmicrosoft.com |
| Groupe de ressources | rg-sap-maquette | Poland Central |
| Réseau virtuel | vnet-sap | 10.100.0.0/16 |
| Sous-réseau des VM | snet-serveurs | 10.100.1.0/24 |
| Sous-réseau de la passerelle | GatewaySubnet | 10.100.255.0/27 |
| VM de test | vm-az01 | Ubuntu 24.04, B1s, 10.100.1.4, sans IP publique |
| Passerelle de réseau local | lng-lille | IP publique du site ; 10.1.0.0/16 et 10.2.0.0/16 |
| IP publique de la passerelle | pip-vpngw-sap | Standard, statique |
| Passerelle VPN | vpngw-sap | VpnGw1AZ |
| Connexion | cn-lille-azure | Site-to-site IPsec, IKEv2, AES256 / SHA256 / DH14 |

## Fait

- [x] Tenant `SAP Maquette` créé (Entra ID).
- [x] Groupe de ressources `rg-sap-maquette` créé dans le portail (Poland Central).
- [x] Réseau virtuel `vnet-sap` créé dans le portail, avec `snet-serveurs` et `GatewaySubnet`.

## En cours

- [ ] Test du VPN site à site Lille ↔ Azure dans le portail : `vpngw-sap`, `lng-lille`, `cn-lille-azure`. Fini quand la connexion affiche Connected, que les phases 1 et 2 sont « Established » dans pfSense et que PC-LILLE pingue 10.100.1.4.

## À faire

| Séance | Où | Quoi | Coût |
|---|---|---|---|
| Identités | Portail, tenant SAP Maquette | Groupes GRP-EDUCATEURS, GRP-ADMINISTRATIFS, GRP-DIRECTION ; utilisateurs de test ; MFA par les security defaults | gratuit |
| pfSense | Maquette GNS3 | Phases 1 et 2 IPsec sur pfSense-LILLE, règles IPsec, redirection UDP 500 et 4500 | gratuit |
| VM | Portail, tenant CESI | `vm-az01` sans IP publique, IP fixe 10.100.1.4, arrêtée (« deallocated ») après chaque séance | quelques centimes |
| VPN | Portail, tenant CESI | Passerelle, réseau local, connexion, puis les tests et les captures | 1 à 2 € par séance |
| Synchro AD | Portail, tenant SAP Maquette + SRV-AD01 | Agent Microsoft Entra Cloud Sync, avec Matthieu (rôle 3) | gratuit |
| Terraform | Cloud Shell | Recréer la VM et le VPN en Terraform (`terraform apply` en début de séance, `terraform destroy` en partant), en réutilisant le groupe et le VNet du portail | 1 à 2 € par séance VPN |

Tout est pris sur le crédit Azure for Students, sans carte bancaire.

## Règles

- La passerelle VPN est payée à l'heure tant qu'elle existe : elle est supprimée le soir de chaque séance.
- Aucune clé de tunnel, aucun mot de passe et aucun fichier `terraform.tfstate` ou `terraform.tfvars` sur GitHub.
- Personne ne crée de ressource Azure sans prévenir Ernest : le crédit est commun.
