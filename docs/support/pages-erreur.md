# Pages d'erreur du portail

Ce catalogue recense les pages d'erreur et les bandeaux d'alerte qu'un agent peut rencontrer sur le portail HubEE. Pour chacun, il indique la cause et ce que le support peut répondre.

Les données visibles sur les captures sont fictives.

**Courriel prérempli :** sur ces pages et bandeaux, le lien vers le support ouvre un courriel déjà rempli, que l'agent relit avant l'envoi. Il porte la date et l'heure à la seconde, une référence de la requête en échec, l'adresse et l'organisation (SIRET, code guichet) de l'agent connecté, et ce que la page sait de la situation, précisé sous chaque entrée. L'agent est invité à décrire ce qu'il faisait et à joindre une capture d'écran. Le texte de chaque courriel : [courriels préremplis](courriels-preremplis.md).

**Réflexe :** demander à l'agent l'heure de sa tentative et, sur une page de refus, l'adresse affichée sous « Adresse utilisée », si son courriel ne les porte pas. La référence et le motif technique, en petit sous chaque entrée, permettent de retrouver la tentative dans les journaux.

Les phrases « **À voir avec le support** » signalent un message qui ne correspond pas exactement au cas qui le déclenche.

1. [Connexion](#1-connexion)
2. [Membre : télédossiers](#2-membre--télédossiers)
3. [Administrateur local : vérification d'identité](#3-administrateur-local--vérification-didentité)
4. [Administrateur local : agents](#4-administrateur-local--agents)
5. [Administrateur local : abonnements](#5-administrateur-local--abonnements)
6. [Plateforme et pannes](#6-plateforme-et-pannes)

## 1. Connexion

### La connexion a échoué

![Page « La connexion a échoué »](captures/connexion-echec.png)

**Quand :** l'aller-retour avec ProConnect n'a pas abouti. Cette page regroupe des causes que l'agent ne peut pas distinguer :

- l'agent a abandonné ou refusé la connexion chez ProConnect ;
- le retour de ProConnect n'est pas reconnu : page de retour rechargée, ancien onglet, bouton « précédent », double clic ;
- le jeton remis par ProConnect est invalide ;
- ProConnect ne répond pas ;
- deux connexions simultanées du même agent, lors de sa première connexion.

**Que répondre :** réessayer depuis l'accueil, dans un seul onglet. Si l'échec persiste, transmettre l'heure de la tentative à l'équipe HubEE.

**Courriel prérempli :** la référence de la tentative, quand l'agent écrit depuis la page affichée juste après l'échec. Une page rechargée ne la porte plus.

**À voir avec le support :** un abandon ou un refus de l'agent chez ProConnect affiche aussi cette page, qui parle d'une erreur.

<sub>Motifs : `invalid_token`, `provider_unavailable`, `sign_in_conflict` (ou aucun, pour un abandon ou un retour non reconnu) · HTTP 401</sub>

### Page blanche au retour de ProConnect

**Quand :** plus de 50 connexions en une minute depuis le même accès réseau.

**Que répondre :** réessayer une minute plus tard.

**À voir avec le support :** l'agent ne voit aucun message, seulement une page blanche.

<sub>HTTP 429</sub>

### Pages « Accès refusé »

L'agent s'est bien identifié chez ProConnect, mais HubEE refuse l'entrée. Chaque page affiche l'adresse utilisée et propose deux boutons :

- « Essayer avec un autre compte » déconnecte l'agent de ProConnect, donc de tous les services qu'il y a ouverts, puis le renvoie à l'accueil ;
- « Retour à l'accueil » le laisse connecté à ProConnect : tant que la cause n'est pas corrigée, un nouveau clic sur « S'identifier avec ProConnect » le ramène au même refus, sans saisie.

**Courriel prérempli :** le message affiché, le motif technique, l'adresse utilisée, l'organisation choisie chez ProConnect et l'heure du refus. Juste après le refus, il porte aussi le SIRET présenté et la référence de la tentative ; une page rechargée ne les porte plus.

#### Votre compte n'est pas reconnu

![Page « Votre compte n'est pas reconnu »](captures/connexion-refus-compte-inconnu.png)

**Quand :** aucun agent HubEE ne porte l'adresse utilisée. La connexion ne crée jamais de compte.

**Que répondre :** vérifier d'abord que l'adresse affichée est bien celle sous laquelle l'agent a été déclaré (alias, autre adresse). Sinon, l'administrateur local de la structure doit ajouter l'agent (menu « Agents », « Ajouter un agent »).

<sub>Motif : `unknown_agent` · HTTP 403</sub>

#### Votre connexion n'a pas atteint le niveau demandé

![Page « Votre connexion n'a pas atteint le niveau demandé »](captures/connexion-refus-niveau-insuffisant.png)

**Quand :** ProConnect a authentifié l'agent à un niveau que HubEE n'accepte pas.

**Que répondre :** se reconnecter et aller au bout de l'étape de double authentification proposée par ProConnect. Si le refus persiste, le fournisseur d'identité de l'agent ne fournit peut-être pas ce niveau : transmettre l'heure à l'équipe HubEE.

<sub>Motif : `insufficient_authentication_level` · HTTP 403</sub>

#### Un second facteur d'authentification est obligatoire

![Page « Un second facteur d'authentification est obligatoire »](captures/connexion-refus-second-facteur.png)

**Quand :** la connexion n'a pas été protégée par un second facteur, obligatoire pour tous les agents.

**Que répondre :** se reconnecter et suivre l'étape proposée par ProConnect, qui guide l'installation du second facteur (application d'authentification).

<sub>Motif : `second_factor_required` · HTTP 403</sub>

#### Vous n'êtes pas autorisé au titre de cette organisation

![Page « Vous n'êtes pas autorisé au titre de cette organisation »](captures/connexion-refus-organisation.png)

**Quand :** deux causes affichent ce même texte, et seuls les journaux permettent de les distinguer :

- l'organisation choisie chez ProConnect (nommée dans le texte) n'est pas une organisation à laquelle l'agent est rattaché dans HubEE ;
- le rattachement de l'agent à cette organisation a été désactivé.

**Que répondre :** si l'agent appartient à plusieurs organisations, il doit choisir la bonne chez ProConnect. Si le rattachement est absent, l'administrateur local de cette organisation doit l'ajouter. S'il est désactivé, l'administrateur local de cette organisation peut le réactiver : menu « Agents », nom de l'agent, puis « Modifier » sur sa fiche, section « Accès au portail ». Un administrateur local ne modifie pas son propre accès : un administrateur local désactivé est réactivé par un autre administrateur local de la structure ; s'il n'en reste aucun d'actif, remonter à l'équipe HubEE.

**À voir avec le support :** pour un rattachement désactivé, le texte ne dit pas qu'il est désactivé : il parle d'un rattachement absent.

<sub>Motifs : `organization_mismatch`, `deactivated_membership` · HTTP 403</sub>

#### Votre adresse ne correspond pas à votre compte

![Page « Votre adresse ne correspond pas à votre compte »](captures/connexion-refus-adresse-changee.png)

**Quand :** l'agent est reconnu par son compte ProConnect, mais l'adresse de ce compte n'est plus celle enregistrée dans HubEE (changement d'adresse, de nom de domaine). L'accès est bloqué par précaution.

**Que répondre :** remonter l'ancienne et la nouvelle adresse à l'équipe HubEE : l'administrateur local ne peut pas modifier l'adresse dans le portail.

**À voir avec le support :** le texte renvoie vers « votre administration », qui ne peut pas corriger l'adresse dans le portail ; la consigne de remonter à l'équipe HubEE est à confirmer.

<sub>Motif : `email_mismatch` · HTTP 403</sub>

### Fin de session

Ces messages s'affichent en haut de la page d'accueil. L'agent est déconnecté du portail et peut se reconnecter.

#### Votre session a expiré

![Bandeau « Votre session a expiré »](captures/connexion-bandeau-session-expiree.png)

> Votre session a expiré, reconnectez-vous pour continuer.

**Quand :** 30 minutes sans activité, ou 12 heures après la connexion, même en cas d'activité.

<sub>Clé : `portail.sessions.expired`</sub>

#### Votre adresse électronique a changé

![Bandeau « Votre adresse électronique a changé »](captures/connexion-bandeau-adresse-changee.png)

> Votre adresse électronique a changé, reconnectez-vous avec la nouvelle adresse.

**Quand :** l'adresse de l'agent a été modifiée dans HubEE pendant sa session.

**Que répondre :** se reconnecter avec un compte ProConnect qui porte la nouvelle adresse. Avec l'ancienne, il obtiendrait le refus « Votre adresse ne correspond pas à votre compte ».

<sub>Clé : `portail.sessions.email_changed`</sub>

#### Déconnexion, ProConnect indisponible

![Bandeau de déconnexion sans ProConnect](captures/connexion-bandeau-deconnexion-proconnect-indisponible.png)

> Vous êtes déconnecté du portail. ProConnect étant momentanément indisponible, votre session ProConnect reste ouverte.

**Quand :** l'agent a cliqué sur « Se déconnecter » alors que ProConnect ne répondait pas.

**Que répondre :** sa session est bien fermée sur HubEE. Sur un poste partagé, il doit fermer son navigateur pour fermer aussi sa session ProConnect.

<sub>Clé : `portail.sessions.destroy.provider_unavailable`</sub>

#### Retour à l'accueil sans message

**Quand :** le rattachement de l'agent a été désactivé pendant sa session. À la connexion suivante, il obtient le refus « Vous n'êtes pas autorisé au titre de cette organisation ».

**À voir avec le support :** l'agent est déconnecté sans aucun message.

## 2. Membre : télédossiers

Un télédossier d'un flux sur lequel l'agent n'est pas habilité affiche la [page introuvable](#page-introuvable).

### Aucun télédossier dans la liste

La liste ne montre que les télédossiers des flux qui remplissent deux conditions :

- la structure les reçoit **par le portail**, au titre d'un abonnement **actif** ;
- l'agent y est **habilité**. Un administrateur local sans habilitation voit tous les flux reçus par le portail.

Ce rappel s'affiche en permanence en haut de la liste :

> Seuls les télédossiers des abonnements actifs reçus par le portail s'affichent ici. Ceux des abonnements reçus par l'API sont traités dans le logiciel métier de votre structure.

Quand aucun flux ne remplit ces deux conditions, la liste est remplacée par un message, différent pour le membre et pour l'administrateur local.

#### Vous n'êtes habilité sur aucun flux consultable dans le portail

![Message « Vous n'êtes habilité sur aucun flux consultable dans le portail »](captures/teledossiers-liste-sans-flux-membre.png)

> Vous n'êtes habilité sur aucun flux consultable dans le portail ; aucun télédossier ne peut vous être présenté. Rapprochez-vous de l'administrateur local de votre structure.

**Quand :** un **membre** ouvre « Télédossiers », et aucun des flux sur lesquels il est habilité n'arrive au portail : la structure ne reçoit ces flux que par l'API, leur abonnement est inactif ou pas encore activé, ou elle n'y est pas abonnée (structure sans aucun abonnement comprise).

**Que répondre :** l'administrateur local de la structure peut en voir la cause. Menu « Agents », colonne « Flux habilités » : un flux marqué « · par l'API » ou « · non abonné ». Menu « Abonnements » : colonnes « Accès » et « État ». Un flux reçu par l'API est normal : ses télédossiers sont traités dans le logiciel métier de la structure. Une habilitation à corriger : l'administrateur local la modifie, menu « Agents », nom de l'agent, puis « Modifier » sur sa fiche. Un abonnement absent ou inactif : remonter à l'équipe HubEE.

**À voir avec le support :** le texte dit que l'agent n'est habilité sur aucun flux, alors qu'il l'est le plus souvent : ce sont les abonnements de la structure qui ne passent pas par le portail.

**À voir avec le support :** le texte renvoie vers l'administrateur local, qui peut corriger les habilitations dans le portail, mais pas un abonnement absent ou inactif.

<sub>Clé : `portail.deliveries.index.failures.no_habilitation` · HTTP 200</sub>

#### Aucun flux de votre périmètre n'est reçu par le portail

![Message « Aucun flux de votre périmètre n'est reçu par le portail »](captures/teledossiers-liste-sans-flux-admin-local.png)

> Aucun flux de votre périmètre n'est reçu par le portail ; aucun télédossier ne peut vous être présenté.

**Quand :** même cause, pour un **administrateur local**, avec ou sans habilitation : aucun flux de son périmètre (ses habilitations, ou à défaut tous les flux de la structure) n'arrive au portail par un abonnement actif. Le message est suivi du lien « Voir les abonnements de ma structure », que seul l'administrateur local voit.

À la connexion, si la structure ne reçoit aucun flux par le portail, l'administrateur local arrive directement sur « Abonnements » plutôt que sur la liste des télédossiers. Sans aucun abonnement, cette page affiche « Votre structure n'a aucun abonnement. »

**Que répondre :** le lien mène aux abonnements de la structure : la colonne « Accès » dit si chacun est reçu par le portail ou par l'API, la colonne « État » s'il est actif. Des abonnements par l'API sont normaux : leurs télédossiers sont traités dans le logiciel métier de la structure. Des habilitations qui excluent les flux reçus par le portail (menu « Agents », colonne « Flux habilités ») : l'administrateur local peut modifier les siennes, ou un autre administrateur local de la structure. Aucun abonnement ou un abonnement inactif : remonter à l'équipe HubEE.

<sub>Clés : `portail.deliveries.index.failures.no_portal_data_stream`, `portail.subscriptions.index.empty` · HTTP 200</sub>

#### Aucun télédossier dans cet état pour votre structure

![Message « Aucun télédossier dans cet état pour votre structure »](captures/teledossiers-liste-vide.png)

**Quand :** l'agent a au moins un flux, mais aucun télédossier n'est dans l'état affiché. La liste s'ouvre sur l'état « Nouveau ». Avec des critères de recherche, le texte devient « Aucun télédossier ne correspond à vos critères dans cet état. »

**Que répondre :** regarder les compteurs du menu des états, à gauche : le télédossier attendu est peut-être dans un autre état (« Reçu », « Traité »…). Avec des critères, les retirer par le lien « Tout effacer », au-dessus de la liste. S'il manque encore, il relève d'un flux sur lequel l'agent n'est pas habilité, ou que la structure ne reçoit pas par le portail : un collègue habilité sur ce flux peut le voir, et l'administrateur local peut vérifier les habilitations (menu « Agents ») et les abonnements (menu « Abonnements »).

**À voir avec le support :** le texte, comme le titre « Les télédossiers de ma structure », parle de la structure, alors que la liste ne montre que les flux sur lesquels l'agent est habilité.

<sub>Clés : `portail.deliveries.index.empty`, `portail.deliveries.index.empty_filtered`, `portail.deliveries.index.scope_hint` · HTTP 200</sub>

### Cette pièce n'a pas pu être remise

![Page « Cette pièce n'a pas pu être remise »](captures/teledossier-piece-indisponible.png)

**Quand :** le télédossier référence la pièce, mais son contenu n'a pas pu être fourni par le service amont (fichier purgé, stockage indisponible, transfert interrompu).

**Courriel prérempli :** le numéro du télédossier et le nom de la pièce.

**Que répondre :** réessayer plus tard. Si le problème persiste, transmettre à l'équipe HubEE le numéro du télédossier, le nom de la pièce et l'heure.

<sub>Clé : `portail.errors.attachment_content_unavailable.attachment` · HTTP 503</sub>

### L'archive n'a pas pu être remise

![Page « L'archive n'a pas pu être remise »](captures/teledossier-archive-indisponible.png)

**Quand :** même cause pour l'archive ZIP : l'archive n'est remise que si toutes les pièces reçues sont disponibles.

**Courriel prérempli :** le numéro du télédossier.

**Que répondre :** télécharger les pièces une à une pour identifier celle qui manque, puis procéder comme ci-dessus.

<sub>Clé : `portail.errors.attachment_content_unavailable.archive` · HTTP 503</sub>

### Cette pièce ne peut pas être remise

![Page « Cette pièce ne peut pas être remise »](captures/teledossier-limite-evenements.png)

**Quand :** le télédossier a atteint le nombre maximal d'événements de son historique. Chaque téléchargement et chaque changement d'état y ajoute un événement : plus rien ne peut y être enregistré. Le blocage est **définitif**. La même page existe pour l'archive (titre « L'archive ne peut pas être remise »), et un changement d'état affiche le bandeau « Ce télédossier ne peut plus enregistrer d'événement. Contactez le support. », suivi du lien « Écrire au support ».

**Courriel prérempli :** le numéro du télédossier et, pour une pièce, son nom.

**Que répondre :** réessayer ne changera rien. Transmettre le numéro du télédossier à l'équipe HubEE.

<sub>Clés : `portail.errors.delivery_event_limit_reached.*`, `portail.deliveries.states.errors.event_limit_reached` · HTTP 409</sub>

### Votre compte ne porte ni prénom ni nom

![Bandeau « Votre compte ne porte ni prénom ni nom »](captures/teledossier-compte-sans-nom.png)

> Votre compte ne porte ni prénom ni nom. Contactez le support : l'émetteur du dossier doit pouvoir identifier qui a retiré la pièce.

**Quand :** chaque téléchargement et chaque changement d'état est signé du nom de l'agent, visible par l'émetteur du télédossier. Le compte de l'agent n'a ni prénom ni nom, donc rien n'est remis. Le même message existe pour l'archive et pour un changement d'état.

**Courriel prérempli :** le lien « Écrire au support », sous le bandeau, donne le numéro du télédossier et, pour une pièce, son nom.

**Que répondre :** le prénom et le nom viennent de ProConnect et sont repris à chaque connexion. L'agent doit les renseigner dans son compte ProConnect (ou auprès de son fournisseur d'identité), puis se reconnecter.

<sub>Clés : `portail.deliveries.attachments.unknown_author`, `portail.deliveries.archives.unknown_author`, `portail.deliveries.states.errors.unknown_author`</sub>

## 3. Administrateur local : vérification d'identité

Un membre qui ouvre une page réservée à l'administrateur local voit la [page introuvable](#page-introuvable). Un administrateur local qui ne voit aucun télédossier : voir [Aucun flux de votre périmètre n'est reçu par le portail](#aucun-flux-de-votre-périmètre-nest-reçu-par-le-portail).

Quatre actions de l'administrateur local demandent de confirmer son identité avec ProConnect, même s'il est déjà connecté : ajouter un agent, modifier un agent, obtenir les identifiants d'un abonnement API, modifier les réglages d'un abonnement. Pour modifier un agent, la confirmation se fait sur sa fiche (menu « Agents », nom de l'agent). Pour les agents, une confirmation vaut 15 minutes, pour plusieurs agents à la suite : celle faite pour ajouter un agent permet aussi d'en modifier, et inversement. La première activation d'un abonnement CERTDC (aucun mode d'accès encore choisi) se contente du même second facteur, pour 15 minutes, et partage cette confirmation avec les agents ; tout autre réglage d'abonnement demande une identité vérifiée. Le portail le déconnecte de ProConnect, puis le reconnecte. Il doit se reconnecter avec **le même compte et la même organisation** que sa session.

### La vérification de votre identité n'a pas abouti

![Bandeau « La vérification de votre identité n'a pas abouti »](captures/reauthentification-echec.png)

> La vérification de votre identité n'a pas abouti. Réessayez.

**Quand :** ProConnect ne répond pas, ou l'agent a abandonné ou refusé chez ProConnect. Il reste connecté et retrouve sa page.

**Que répondre :** réessayer. Si l'échec se répète, transmettre l'heure à l'équipe HubEE.

**À voir avec le support :** pour la première activation d'un abonnement CERTDC, une reconnexion sans second facteur affiche aussi ce message, qui ne dit pas que le second facteur manque.

<sub>Clé : `portail.reauthentications.failed`</sub>

### Second facteur manquant pour ajouter un agent

![Bandeau « Ajouter un agent exige une connexion avec un second facteur »](captures/reauthentification-ajout-agent-second-facteur.png)

> Ajouter un agent exige une connexion avec un second facteur. Recommencez en le validant dans ProConnect.

**Quand :** la reconnexion n'a pas été protégée par un second facteur, ou n'a pas atteint le niveau demandé.

**Que répondre :** recommencer en allant au bout de la double authentification chez ProConnect.

<sub>Clés : `portail.reauthentications.refused.agent_addition.second_factor_required`, `…agent_addition.insufficient_authentication_level`</sub>

### Second facteur manquant pour modifier un agent

![Bandeau « Modifier un agent exige une connexion avec un second facteur »](captures/reauthentification-modification-agent-second-facteur.png)

> Modifier un agent exige une connexion avec un second facteur. Recommencez en le validant dans ProConnect.

**Quand :** la reconnexion demandée pour modifier un agent n'a pas été protégée par un second facteur, ou n'a pas atteint le niveau demandé. Demandée depuis la fiche de l'agent, ou à l'envoi du formulaire si la confirmation a expiré entre-temps, elle ramène sur la fiche de l'agent, qui reste verrouillée.

**Que répondre :** recommencer depuis la fiche de l'agent en allant au bout de la double authentification chez ProConnect.

<sub>Clés : `portail.reauthentications.refused.agent_update.second_factor_required`, `…agent_update.insufficient_authentication_level`</sub>

### Identité vérifiée exigée

![Bandeau « Consulter les identifiants exige une identité vérifiée »](captures/reauthentification-identite-non-verifiee.png)

> Consulter les identifiants exige une identité vérifiée. Recommencez et, si ProConnect vous le propose, allez au bout de la vérification de votre identité avec FranceConnect.

**Quand :** pour obtenir les identifiants d'un abonnement ou en modifier les réglages, ProConnect doit attester une identité vérifiée. La reconnexion ne l'a pas fait.

**Que répondre :** recommencer et accepter la vérification d'identité par FranceConnect si ProConnect la propose. Si ProConnect ne la propose pas, le fournisseur d'identité de l'agent ne permet pas ces actions : transmettre à l'équipe HubEE.

**À voir avec le support :** le texte parle des identifiants, y compris quand l'agent modifiait les réglages d'un abonnement.

**À voir avec le support :** pour la première activation d'un abonnement CERTDC, seul le second facteur est demandé ; une reconnexion qui n'atteint pas le niveau demandé affiche pourtant ce message d'identité vérifiée.

<sub>Clés : `portail.reauthentications.refused.identity_not_verified`, `…refused.insufficient_authentication_level`</sub>

### Vérification refusée, session fermée

Dans les trois cas suivants, l'agent est déconnecté du portail et revient à l'accueil.

#### Le compte utilisé n'est pas celui de la session

![Bandeau « Le compte utilisé pour vérifier votre identité n'est pas celui de votre session »](captures/reauthentification-fermee-autre-compte.png)

> Le compte utilisé pour vérifier votre identité n'est pas celui de votre session : par sécurité, votre session a été fermée.

**Quand :** chez ProConnect, l'agent s'est reconnecté avec un autre compte, ou a choisi une autre organisation que celle de sa session. Cela arrive aussi quand un collègue se connecte sur le même poste.

**Que répondre :** se reconnecter, puis refaire l'action en choisissant le même compte et la même organisation chez ProConnect.

**À voir avec le support :** le texte parle d'un autre compte, y compris quand l'agent a gardé son compte mais choisi une autre organisation.

<sub>Clé : `portail.reauthentications.closed.reauthentication_mismatch`</sub>

#### La déconnexion de ProConnect n'a pas eu lieu

![Bandeau « la déconnexion de ProConnect n'a pas eu lieu »](captures/reauthentification-fermee-sans-deconnexion.png)

> Votre identité n'a pas pu être vérifiée : la déconnexion de ProConnect n'a pas eu lieu. Par sécurité, votre session a été fermée.

**Quand :** ProConnect a reconnecté l'agent sans le déconnecter d'abord, par exemple parce que le navigateur ou une extension a bloqué la redirection.

**Que répondre :** se reconnecter et réessayer, si possible sans extension et dans un seul onglet. Si le problème se répète, transmettre l'heure et le navigateur utilisé à l'équipe HubEE.

<sub>Clé : `portail.reauthentications.closed.reauthentication_without_logout`</sub>

#### La session ne permet pas de vérifier l'identité

![Bandeau « Votre session ne permet pas de vérifier votre identité »](captures/reauthentification-fermee-session-non-probante.png)

> Votre session ne permet pas de vérifier votre identité. Reconnectez-vous, puis réessayez.

**Quand :** la session de l'agent a été ouverte sans l'information qui permet de prouver la déconnexion ProConnect. Cela n'a rien de suspect.

**Que répondre :** se reconnecter, puis refaire l'action.

<sub>Clé : `portail.reauthentications.closed.reauthentication_unprovable`</sub>

## 4. Administrateur local : agents

Un administrateur local modifie les agents de sa structure, lui compris : il change ses propres coordonnées et habilitations, jamais son propre rôle ni son accès au portail ; un autre administrateur local de la structure, ou le support, s'en charge. À chaque enregistrement, les habilitations sur des flux que le formulaire ne propose plus (abonnement retiré, flux reçu par l'API) sont retirées : un agent peut ainsi perdre une habilitation devenue inutile sans qu'on l'ait décochée.

Il passe par la fiche de l'agent : menu « Agents », puis le nom de l'agent. La fiche propose « S'identifier avec ProConnect » (voir [Administrateur local : vérification d'identité](#3-administrateur-local--vérification-didentité)) ; une fois la connexion confirmée, elle propose « Modifier ».

Dans une structure qui ne reçoit aucun flux par le portail, le formulaire d'un membre indique « Aucun flux à proposer : un membre doit être habilité sur au moins un flux. Pour enregistrer, choisissez le rôle d'administrateur local. » Enregistré sans changer le rôle, il est refusé sous les habilitations (« Habilitations doit compter au moins un flux pour un membre ») et rien n'est modifié : le portail ne fait jamais passer un agent administrateur local sans que ce rôle ait été choisi.

### Pour modifier un agent, confirmez d'abord votre connexion avec ProConnect

![Bandeau « Pour modifier un agent, confirmez d'abord votre connexion avec ProConnect »](captures/modification-agent-confirmation-requise.png)

> Pour modifier un agent, confirmez d'abord votre connexion avec ProConnect.

**Quand :** l'administrateur local a ouvert le formulaire de modification d'un agent sans confirmation récente : par un favori, un lien copié, ou plus de 10 minutes après sa confirmation. Le portail le ramène sur la fiche de l'agent, verrouillée.

**Que répondre :** cliquer sur « S'identifier avec ProConnect » dans le bloc « Modifier cet agent » de la fiche, puis sur « Modifier ».

<sub>Clé : `portail.memberships.edit.confirmation_required`</sub>

### La structure doit garder au moins un administrateur local actif

![Bandeau « La structure doit garder au moins un administrateur local actif »](captures/modification-agent-dernier-administrateur.png)

> La structure doit garder au moins un administrateur local actif : cette modification retirerait le dernier. Rien n'a été enregistré.

**Quand :** l'administrateur local rétrograde ou désactive un autre administrateur local, et il n'en resterait plus aucun d'actif dans la structure. Cela n'arrive que si son propre rôle ou son accès a changé pendant qu'il remplissait le formulaire, par exemple quand deux administrateurs se rétrogradent l'un l'autre au même moment.

**Que répondre :** rien n'a été modifié. Vérifier qui est encore administrateur local de la structure ; si personne ne l'est plus, rétablir un administrateur local depuis l'outil du support.

<sub>Clé : `portail.memberships.update.last_local_administrator` · HTTP 422</sub>

## 5. Administrateur local : abonnements

Dans la liste des abonnements (menu « Abonnements ») et sur la fiche d'un abonnement, l'état « À activer » désigne un abonnement jamais activé : il ne reçoit rien et aucun mode d'accès n'y a encore été choisi. Un abonnement déjà réglé puis arrêté reste « Inactif ». La fiche d'un abonnement « À activer » le dit en tête : « Abonnement à activer : tant qu'il ne l'est pas, votre structure ne reçoit pas ces télédossiers par HubEE. »

### Abonnement CERTDC à activer

![Bandeau « Votre abonnement aux certificats de décès (CertDC) n'est pas activé. »](captures/abonnement-bandeau-certdc-a-activer.png)

> Votre abonnement aux certificats de décès (CertDC) n'est pas activé.
> Tant qu'il ne l'est pas, votre structure ne reçoit pas ces télédossiers par HubEE. [Activer l'abonnement]

**Quand :** un administrateur local est connecté et sa structure a un abonnement CERTDC « À activer ». Le bandeau paraît en haut de toutes les pages du portail, sauf les pages des abonnements. Il disparaît dès que l'abonnement est activé ou planifié depuis le portail ; réglé par le support, dans les dix minutes. Un membre ne le voit jamais. Il ne se ferme pas.

Tant qu'il paraît, il remplace le bandeau d'information que l'équipe HubEE pose sur tout le portail (incident, maintenance) : l'administrateur local ne voit pas ce message-là. Quand le service des abonnements ne répond pas, le bandeau n'apparaît pas, et revient une fois le service rétabli.

**Que répondre :** cliquer sur « Activer l'abonnement ». Avec une connexion confirmée récemment, le formulaire s'ouvre ; sinon la fiche de l'abonnement s'affiche (voir l'entrée suivante) : cliquer sur « S'identifier avec ProConnect », se reconnecter, puis choisir de recevoir les télédossiers et le mode d'accès, et enregistrer. La première activation d'un abonnement CERTDC ne demande que le second facteur (voir [Administrateur local : vérification d'identité](#3-administrateur-local--vérification-didentité)). Si l'administrateur local signale un incident en cours sans en voir l'annonce, c'est que ce bandeau la masque.

<sub>Clés : `portail.shared.activation_notice.*` · état : `portail.subscriptions.activity.awaiting_activation`</sub>

### Pour activer (ou modifier) cet abonnement, confirmez d'abord votre connexion avec ProConnect

![Fiche d'un abonnement à activer, alerte « Pour activer cet abonnement, confirmez d'abord votre connexion avec ProConnect »](captures/abonnement-activation-confirmation-requise.png)

> Pour activer cet abonnement, confirmez d'abord votre connexion avec ProConnect.

> Pour modifier cet abonnement, confirmez d'abord votre connexion avec ProConnect.

**Quand :** l'administrateur local a ouvert le formulaire d'un abonnement sans confirmation récente : depuis le bandeau d'activation, par un favori ou un lien copié, ou après l'expiration de sa confirmation. Le portail le ramène sur la fiche de l'abonnement, directement sur le bloc qui porte le bouton ProConnect ; le message, une information en bleu, est en haut de la fiche. « Activer » pour un abonnement « À activer », « modifier » sinon. Si sa reconnexion vient d'échouer, la fiche affiche à la place le message de cet échec, en rouge, et s'ouvre en haut pour qu'il soit lu d'abord (voir [Administrateur local : vérification d'identité](#3-administrateur-local--vérification-didentité)).

Sur la fiche d'un abonnement « À activer », le bloc s'intitule « Activer l'abonnement » et dit ce que demande la reconnexion : le second facteur pour un abonnement CERTDC, l'identité vérifiée pour les autres.

**Que répondre :** cliquer sur « S'identifier avec ProConnect » dans ce bloc, se reconnecter : le formulaire s'ouvre directement.

<sub>Clés : `portail.subscriptions.edit.activation_confirmation_required`, `portail.subscriptions.edit.confirmation_required`</sub>

## 6. Plateforme et pannes

### Page introuvable

![Page « Page introuvable »](captures/erreur-404.png)

**Quand :** l'adresse n'existe pas, **ou** l'agent n'a pas le droit de voir ce qu'elle désigne. Causes courantes de refus :

- un télédossier d'un flux sur lequel l'agent n'est pas habilité, ou d'une autre organisation ;
- les pages « Abonnements » et « Agents », réservées à l'administrateur local, ouvertes par un membre ;
- la fiche ou la modification d'un agent d'une autre structure ;
- une pièce que le service amont ne sert plus.

**Que répondre :** vérifier les habilitations et le rôle de l'agent. Un lien reçu d'un collègue peut mener à un télédossier que l'agent n'a pas le droit de lire.

**À voir avec le support :** la même page pour un télédossier inexistant et pour un télédossier hors du périmètre de l'agent est voulue, pour ne pas révéler son existence ; ce n'est pas un texte à changer.

**À voir avec le support :** une pièce listée au télédossier, mais que le service amont ne sert plus, affiche « Page introuvable ».

<sub>Clé : `portail.errors.show.not_found` · HTTP 404</sub>

### Requête mal formée

![Page « Requête mal formée »](captures/erreur-400.png)

**Quand :** l'adresse ou le formulaire envoyé est illisible, souvent à cause d'un lien tronqué ou modifié.

**Que répondre :** repartir de l'accueil plutôt que du lien.

<sub>Clé : `portail.errors.show.bad_request` · HTTP 400</sub>

### Format non disponible

![Page « Format non disponible »](captures/erreur-406.png)

**Quand :** l'adresse demande un format que le portail ne sert pas (par exemple une adresse terminée par `.json`).

**Que répondre :** repartir de l'accueil.

<sub>Clé : `portail.errors.show.not_acceptable` · HTTP 406</sub>

### Requête invalide

![Page « Requête invalide »](captures/erreur-422.png)

**Quand :** la requête a été reçue mais refusée comme invalide. C'est rare.

**Que répondre :** réessayer depuis la page précédente. Si l'erreur se répète, transmettre l'heure et l'action tentée à l'équipe HubEE.

<sub>Clé : `portail.errors.show.unprocessable_content` · HTTP 422</sub>

### Requête impossible

![Page « Requête impossible »](captures/erreur-4xx.png)

**Quand :** toute autre erreur de requête qui n'a pas de page dédiée.

**Que répondre :** repartir de l'accueil. Si l'erreur se répète, transmettre l'heure et l'adresse à l'équipe HubEE.

<sub>Clé : `portail.errors.show.client_error` · autres HTTP 4xx</sub>

### Une erreur est survenue

![Page « Une erreur est survenue »](captures/erreur-500.png)

**Quand :** erreur interne du portail. L'équipe HubEE est alertée automatiquement.

**Que répondre :** réessayer plus tard. Transmettre l'heure et l'action tentée à l'équipe HubEE.

<sub>Clé : `portail.errors.show.server_error` · HTTP 5xx</sub>

### Service momentanément indisponible

![Page « Service momentanément indisponible »](captures/service-indisponible.png)

**Quand :** le service amont qui fournit les télédossiers, les abonnements ou les agents ne répond pas.

**Que répondre :** réessayer dans quelques minutes. Si plusieurs agents la signalent, transmettre à l'équipe HubEE.

<sub>Clé : `portail.errors.service_unavailable` · HTTP 503</sub>

### Navigateur non pris en charge

![Page « Navigateur non pris en charge »](captures/navigateur-non-pris-en-charge.png)

**Quand :** le navigateur est trop ancien : versions antérieures à Chrome 120, Firefox 121, Safari 17.2 ou Opera 106, ou Internet Explorer. La page s'affiche dès l'accueil, avant la connexion.

**Que répondre :** mettre à jour le navigateur ou en utiliser un autre. Sur un poste administré, s'adresser au service informatique de la structure.

<sub>Clé : `portail.errors.unsupported_browser` · HTTP 406</sub>

### Cette page n'était plus à jour

![Bandeau « Cette page n'était plus à jour »](captures/connexion-bandeau-page-perimee.png)

> Cette page n'était plus à jour, elle a été rechargée.

**Quand :** l'agent a validé un formulaire ou cliqué sur un bouton dans une page affichée avant une connexion ou une déconnexion faite ailleurs (deux onglets ouverts, page restée ouverte longtemps). L'action n'a pas été prise en compte, et l'agent arrive sur l'accueil.

**Que répondre :** refaire l'action.

**À voir avec le support :** le texte dit que la page a été rechargée, alors que l'agent arrive sur l'accueil et que son action n'a pas été prise en compte.

<sub>Clé : `portail.errors.stale_page`</sub>
