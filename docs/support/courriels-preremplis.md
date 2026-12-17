# Courriels préremplis au support

Sur les pages et bandeaux du [catalogue des pages d'erreur](pages-erreur.md), le lien vers le support ouvre un courriel déjà rempli. L'agent le relit avant de l'envoyer. Voici le texte de chacun, avec des données fictives.

Les lignes « [REMPLIR] » viennent en tête : seul l'agent peut les compléter. Les autres n'apparaissent que si le portail connaît la donnée : l'adresse et l'organisation viennent de l'agent connecté, la référence est celle de la requête, à rechercher dans les journaux.

## 1. Connexion

### Accès refusé

Sur les pages « Accès refusé ». La ligne « Message affiché » reprend le titre de la page.

```text
Objet : Connexion refusée au portail HubEE

Bonjour,

Je n'arrive pas à me connecter au portail HubEE.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Message affiché : Votre compte n'est pas reconnu
Motif technique : unknown_agent
Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : Mairie de Démo
SIRET : 21750056000016
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000001
```

### La connexion a échoué

```text
Objet : Échec de la connexion au portail HubEE

Bonjour,

Ma connexion au portail HubEE a échoué.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000002
```

## 2. Abonnements

### Identifiants d'API non fournis

```text
Objet : Identifiants d'API non fournis

Bonjour,

Le portail ne me fournit pas les identifiants de connexion à l'API de cet abonnement.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Démarche : Certificat de décès – CERTDC
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000003
```

### Identifiants d'API indisponibles

```text
Objet : Identifiants d'API indisponibles

Bonjour,

Je n'arrive pas à obtenir les identifiants de connexion à l'API de cet abonnement.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Démarche : Certificat de décès – CERTDC
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000004
```

### Copie des identifiants impossible

```text
Objet : Copie des identifiants d'API impossible

Bonjour,

Je n'arrive pas à copier les identifiants de connexion à l'API de cet abonnement.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Démarche : Certificat de décès – CERTDC
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000005
```

### Changement d'éditeur

Sur le formulaire des réglages de l'abonnement : ce n'est pas une erreur, l'agent demande le renouvellement de ses identifiants.

```text
Objet : Renouvellement des identifiants d'API après un changement d'éditeur

Bonjour,

J'ai changé l'éditeur de cet abonnement et je souhaite renouveler les identifiants de connexion à l'API de ma structure.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Démarche : État civil – EtatCivil
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000006
```

### Éditeur inconnu

```text
Objet : Éditeur inconnu de HubEE

Bonjour,

L'éditeur que j'ai choisi pour cet abonnement n'est pas connu de HubEE.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Démarche : État civil – EtatCivil
Éditeur choisi : Éditeur Démo Logiciels
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000007
```

## 3. Télédossiers

### Cette pièce n'a pas pu être remise

```text
Objet : Pièce d'un télédossier indisponible

Bonjour,

Je n'arrive pas à télécharger une pièce de ce télédossier.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Télédossier : DGS-CERTDC-0000000000001-01
Pièce : acte-de-deces.pdf
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000008
```

### L'archive n'a pas pu être remise

```text
Objet : Archive d'un télédossier indisponible

Bonjour,

Je n'arrive pas à télécharger l'archive des pièces de ce télédossier.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Télédossier : DGS-CERTDC-0000000000001-01
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000009
```

### Limite d'événements atteinte

Pour une pièce, le courriel porte aussi la ligne « Pièce ». Le bandeau d'un changement d'état ouvre le même courriel, sans pièce.

```text
Objet : Télédossier bloqué, limite d'événements atteinte

Bonjour,

Je ne peux plus agir sur ce télédossier : il ne peut plus enregistrer d'événement.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Télédossier : DGS-CERTDC-0000000000001-01
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000010
```

### Compte sans prénom ni nom

Sans la ligne « Pièce » pour l'archive et pour un changement d'état.

```text
Objet : Compte sans prénom ni nom

Bonjour,

Mon compte ne porte ni prénom ni nom : je ne peux pas agir sur ce télédossier.

Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
Capture d'écran : [REMPLIR]

Adresse de connexion : alex.martin@exemple.gouv.fr
Organisation : SIRET 21750056000016, code guichet 75056
Télédossier : DGS-CERTDC-0000000000001-01
Pièce : acte-de-deces.pdf
Date et heure : 14/12/2026 à 15:42:07
Référence : a3f1c2e4-7b9d-4c1a-9e2f-000000000011
```
