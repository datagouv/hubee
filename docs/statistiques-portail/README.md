# Statistiques d'usage du portail

Combien d'organisations abonnées aux démarches d'un producteur (DGS, DILA) utilisent le portail, et combien ne s'y sont jamais connectées. Le script croise trois exports CSV et prépare un message par producteur.

> **Dépôt public.** Les exports et les chiffres produits ne se commitent pas. Le dossier `exports/` est ignoré par git.

## 1. Exporter les données

Les trois exports se font le même jour, dans l'outil d'analyse interne, et s'enregistrent dans `docs/statistiques-portail/exports/`.

| Fichier | Contenu | Requête |
|---|---|---|
| `v1.csv` | une ligne par abonnement actif | hors dépôt, conservée dans la documentation interne (colonnes ci-dessous) |
| `orgs.csv` | une ligne par organisation du portail | [`organisations-v2.sql`](organisations-v2.sql) |
| `tentatives.csv` | une ligne par SIRET ayant essuyé un refus de connexion | [`tentatives-v2.sql`](tentatives-v2.sql) |

- Télécharger le résultat complet : le tableau affiché à l'écran est tronqué.
- Choisir le CSV **non formaté**. Le script lit aussi les dates formatées (« décembre 31, 2026, 11:00 PM »), mais des nombres formatés avec un séparateur de milliers seraient mal lus.

Colonnes attendues dans `v1.csv` :

| Colonne | Valeur |
|---|---|
| `producteur` | code du producteur, par exemple `DGS` |
| `code_demarche` | code de la démarche, par exemple `CERTDC` |
| `siret`, `code_guichet` | identifiants de l'organisation abonnée ; `code_guichet` correspond à `insee_code` en V2 |
| `mode_acces` | `portail`, `API` ou vide |
| `statut` | seules les lignes `Actif` sont comptées |
| `date_activation` | date d'ouverture de l'abonnement |
| `activation_a_venir` | `true` si cette date n'est pas encore passée |

Les autres colonnes sont ignorées.

## 2. Lancer le script

Ruby suffit, sans démarrer l'application.

```bash
cd docs/statistiques-portail
ruby stats.rb exports/v1.csv exports/orgs.csv exports/tentatives.csv
```

| Option | Effet |
|---|---|
| `--date AAAA-MM-JJ` | date affichée dans le message ; à préciser si les exports ne sont pas du jour |
| `--par-demarche` | une ligne de chiffres par démarche, à la place des messages |
| `--exclure CODE,CODE` | démarches à écarter, codes exacts (majuscules comprises) |

Le script s'arrête si une colonne manque dans un export.

## 3. Relire, puis envoyer

Pour chaque producteur, le script affiche :

- un **message** à envoyer tel quel ;
- des **contrôles** à garder pour soi : abonnements pris en compte, organisations présentes dans les deux blocs, organisations inconnues de la V2, refus par motif, volume par démarche.

À regarder avant l'envoi :

- un nombre élevé d'organisations inconnues de la V2 : elles comptent comme « aucune connexion » ;
- des refus en « autre motif » : un motif a été ajouté au code et manque dans `tentatives-v2.sql` et dans `stats.rb` ;
- un écart important avec le relevé précédent.

Une fois les chiffres transmis, supprimer les trois CSV du poste, corbeille comprise.

## Règles de comptage

Une organisation est un couple (SIRET, code guichet), comptée une seule fois par producteur.

**Mode portail** : l'organisation a au moins un abonnement en mode portail chez ce producteur. Elle est classée dans le premier cas qui s'applique :

1. abonnement pas encore ouvert : tous ses abonnements en mode portail attendent leur date d'activation ;
2. au moins un agent connecté ;
3. au moins une tentative : un refus de connexion sur son SIRET ;
4. ni connexion ni tentative.

**Mode API ou sans mode d'accès** : même principe, en regardant seulement si un administrateur local s'est connecté.

Une organisation qui a des abonnements des deux sortes compte dans les deux blocs.

## Limites

- Une tentative ne connaît que le SIRET : elle compte pour toutes les organisations qui le partagent.
- Les refus sont conservés un an. La dernière connexion d'un rattachement n'est enregistrée que depuis le 2 novembre 2026.
- Un agent qui abandonne chez ProConnect ne laisse aucune trace dans le portail.
- Un agent connecté compte pour son organisation, quelles que soient ses habilitations.
- Les dates d'activation avec une heure sont lues en UTC.
