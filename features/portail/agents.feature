# language: fr
Fonctionnalité: Les agents de la structure
  En tant qu'administrateur local
  Afin de savoir qui a accès au portail dans mon organisation
  Je veux consulter les agents de ma structure

  Contexte:
    Étant donné un agent rattaché à une organisation
    Et ProConnect est prêt à l'authentifier
    Et l'API amont nomme le flux "CERTDC" "Certificat de décès électronique"

  # Ses habilitations ne restreignent pas la liste. Une habilitation sur un flux auquel la
  # structure n'est pas abonnée est signalée, pas masquée, comme un rattachement désactivé.
  Scénario: L'administrateur local consulte les agents de sa structure
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et un collègue membre habilité sur le flux "HORS_ABONNEMENT"
    Et un collègue désactivé, membre habilité sur le flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre les agents depuis le menu
    Alors les agents listés sont :
      | Agent                    | Rôle                 | Flux habilités                   | Dernière connexion |
      | BERNARD Alice            | Membre               | HORS_ABONNEMENT · non abonné     | Jamais             |
      | DURAND Camille Désactivé | Membre               | Certificat de décès électronique | Jamais             |
      | MARTIN Alex              | Administrateur local | Certificat de décès électronique | à sa connexion     |

  # Un seul bouton, dans l'en-tête de la colonne « Rôle » : l'infobulle du DSFR s'ouvre au clic comme au
  # clavier, et Échap la referme.
  @javascript
  Scénario: L'administrateur local lit les droits de chaque rôle
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et un collègue membre habilité sur le flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre les agents depuis le menu
    Alors le tableau des agents défile seul, sans élargir la page
    Et les droits de chaque rôle sont repliés
    Quand il clique sur "Droits de chaque rôle"
    Alors il lit les droits de chaque rôle
    Quand il appuie sur Échap
    Alors les droits de chaque rôle sont repliés
    Quand il passe au clavier de « Ajouter un agent » au bouton "Droits de chaque rôle"
    Alors il lit les droits de chaque rôle

  Scénario: Le membre n'a pas accès aux agents
    Étant donné il est membre habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Alors il ne voit pas les agents dans le menu
    Quand il ouvre directement l'adresse des agents
    Alors il obtient une page introuvable

  # L'ajout est une action sensible : l'administrateur confirme d'abord sa connexion avec ProConnect,
  # qui le ramène sur le formulaire, débloqué pour un temps.
  Scénario: L'administrateur local ajoute un collègue
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre les agents depuis le menu
    Et il clique sur le lien "Ajouter un agent"
    Et il clique sur "S'identifier avec ProConnect"
    Alors il lit "Vous pouvez ajouter un agent jusqu'à"
    Quand il saisit "alice.martin@example.gouv.fr" dans "Adresse électronique"
    Et il saisit "Juriste" dans "Fonction"
    Et il coche "Certificat de décès électronique"
    Et il clique sur "Ajouter l'agent"
    Alors il lit "alice.martin@example.gouv.fr a été ajouté à l'organisation."
    Et la liste des agents porte l'adresse "alice.martin@example.gouv.fr"

  # Un administrateur local sans habilitation voit tous les flux de la structure, ceux des abonnements à
  # venir compris : c'est l'étendue proposée d'office, sans case de flux. « Seulement certains flux » rend
  # les cases, cochées comme avant ; le membre, toujours habilité, n'a qu'elles.
  @javascript
  Scénario: L'administrateur local ajoute un administrateur local sur tous les flux
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et sa structure reçoit le flux "AEC" par le portail
    Et il s'est connecté
    Quand il ouvre les agents depuis le menu
    Et il clique sur le lien "Ajouter un agent"
    Et il clique sur "S'identifier avec ProConnect"
    Et il saisit "alice.martin@example.gouv.fr" dans "Adresse électronique"
    Et il coche "Certificat de décès électronique"
    Alors il ne voit pas le choix "Tous les flux de la structure"
    Quand il choisit "Administrateur local"
    Alors le choix "Tous les flux de la structure" est retenu
    Et il ne voit pas la case "Certificat de décès électronique"
    Quand il choisit "Seulement certains flux"
    Alors la case "Certificat de décès électronique" est cochée
    Et la case "AEC" est décochée
    Quand il choisit "Membre"
    Alors il ne voit pas le choix "Tous les flux de la structure"
    Et la case "Certificat de décès électronique" est cochée
    Quand il choisit "Administrateur local"
    Et il clique sur "Ajouter l'agent"
    Alors il lit "alice.martin@example.gouv.fr a été ajouté à l'organisation."
    Et "alice.martin@example.gouv.fr" est enregistré administrateur local sans habilitation

  Scénario: Le membre ne peut pas ajouter d'agent
    Étant donné il est membre habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre directement l'adresse d'ajout d'un agent
    Alors il obtient une page introuvable

  # La fiche de l'agent porte la confirmation avec ProConnect, comme celle d'un abonnement. Elle ouvre la
  # modification de plusieurs agents d'affilée pendant 15 minutes.
  Scénario: L'administrateur local modifie deux collègues sur une seule confirmation
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et sa structure reçoit le flux "AEC" par le portail
    Et un collègue membre habilité sur le flux "CERTDC"
    Et un collègue désactivé, membre habilité sur le flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre les agents depuis le menu
    Et il clique sur le lien "BERNARD Alice"
    Alors la fiche de Alice Bernard ne propose pas de la modifier
    Quand il clique sur "S'identifier avec ProConnect"
    Alors il lit "Vous pouvez modifier des agents jusqu'à"
    Quand il clique sur le lien "Modifier"
    Et il saisit "Juriste" dans "Fonction"
    Et il coche "AEC"
    Et il choisit "Désactivé"
    Et il clique sur "Enregistrer les modifications"
    Alors il lit "Modifications enregistrées pour Alice Bernard."
    Et Alice Bernard est enregistrée désactivée, juriste, habilitée sur "AEC" et "CERTDC"
    Quand il ouvre les agents depuis le menu
    Et il clique sur le lien "DURAND Camille"
    Alors il lit "Vous pouvez modifier des agents jusqu'à"
    Quand il clique sur le lien "Modifier"
    Et il choisit "Actif"
    Et il clique sur "Enregistrer les modifications"
    Alors il lit "Modifications enregistrées pour Camille Durand."
    Et Camille Durand est enregistré actif

  # Une seule confirmation avec ProConnect ouvre l'ajout comme la modification.
  Scénario: L'administrateur local modifie un collègue sur la confirmation faite pour l'ajout
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et sa structure reçoit le flux "AEC" par le portail
    Et un collègue membre habilité sur le flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre les agents depuis le menu
    Et il clique sur le lien "Ajouter un agent"
    Et il clique sur "S'identifier avec ProConnect"
    Alors il lit "Vous pouvez ajouter un agent jusqu'à"
    Quand il ouvre les agents depuis le menu
    Et il clique sur le lien "BERNARD Alice"
    Alors il lit "Vous pouvez modifier des agents jusqu'à"
    Quand il clique sur le lien "Modifier"
    Alors il lit "Vous pouvez modifier des agents jusqu'à"

  # Ses coordonnées et ses habilitations : son rôle et son accès au portail restent à un autre administrateur local.
  Scénario: L'administrateur local modifie ses propres coordonnées et habilitations
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et sa structure reçoit le flux "AEC" par le portail
    Et il s'est connecté
    Quand il ouvre les agents depuis le menu
    Et il clique sur le lien "MARTIN Alex"
    Et il clique sur "S'identifier avec ProConnect"
    Et il clique sur le lien "Modifier"
    Alors il lit "Vous ne pouvez pas modifier votre propre rôle ni votre accès au portail"
    Quand il saisit "02 62 12 34 56" dans "Téléphone mobile"
    Et il coche "AEC"
    Et il clique sur "Enregistrer les modifications"
    Alors il lit "Modifications enregistrées pour Alex Martin."
    Et sa fiche porte le numéro "02 62 12 34 56"
    Et il est enregistré habilité sur "AEC" et "CERTDC"

  Scénario: Le membre ne peut ni voir ni modifier un agent
    Étant donné il est membre habilité sur le seul flux "CERTDC"
    Et un collègue membre habilité sur le flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre directement la fiche du collègue
    Alors il obtient une page introuvable
    Quand il ouvre directement la modification du collègue
    Alors il obtient une page introuvable
