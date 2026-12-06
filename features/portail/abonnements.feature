# language: fr
Fonctionnalité: Les abonnements de la structure
  En tant qu'administrateur local
  Afin de savoir quelles démarches ma structure reçoit et par quel canal
  Je veux consulter les abonnements de mon organisation

  Contexte:
    Étant donné un agent rattaché à une organisation
    Et ProConnect est prêt à l'authentifier
    Et l'API amont sert à sa structure des abonnements de toutes natures

  # Ses habilitations ne restreignent pas la liste : elle montre tous les flux de la structure,
  # quel que soit le canal, et jamais ceux d'une autre organisation du même SIRET.
  Scénario: L'administrateur local consulte les abonnements de sa structure
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre les abonnements depuis le menu
    Alors les abonnements listés sont :
      | Démarche                                    | Accès   | État    |
      | Actes d'état civil – AEC                    | Portail | Actif   |
      | Certificat de décès électronique – CERTDC   | Portail | Actif   |
      | Démonstration inactive – DEMO_INACTIF       | Portail | Inactif |
      | Démonstration par l'API – DEMO_API          | API     | Actif   |

  Scénario: Le membre n'a pas accès aux abonnements
    Étant donné il est membre habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Alors il ne voit pas les abonnements dans le menu
    Quand il ouvre directement l'adresse des abonnements
    Alors il obtient une page introuvable

  # Les identifiants ne s'affichent jamais en entier : de quoi les reconnaître, et la copie. Leur
  # consultation est très sensible : l'agent confirme d'abord son identité avec ProConnect, qui le
  # ramène sur le bloc des identifiants, débloqué ; il les obtient alors.
  @javascript
  Scénario: L'administrateur local copie le secret d'un abonnement API sans le voir
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert les identifiants de l'abonnement "DEMO_API"
    Et il s'est connecté
    Quand il ouvre l'abonnement "Démonstration par l'API – DEMO_API" depuis la liste
    Et il clique sur "S'identifier avec ProConnect" du bloc des identifiants
    Alors il lit "Vous pouvez obtenir les identifiants une fois, jusqu'à"
    Quand il clique sur "Obtenir les identifiants"
    Alors il voit les identifiants masqués, jamais en entier
    Quand il clique sur "Copier le secret client"
    Alors le secret entier est dans son presse-papiers
    Et il lit "Copié dans le presse-papiers."
    Et le message est espacé de l'identifiant comme un message de champ DSFR
    Et le bouton "Copier le secret client" confirme la copie, puis revient à son libellé
    Quand il clique sur "Copier l'identifiant client"
    Alors l'identifiant client entier est dans son presse-papiers
    Et il ne lit qu'une fois "Copié dans le presse-papiers."

  @javascript
  Scénario: La copie échoue, l'administrateur local est prévenu
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert les identifiants de l'abonnement "DEMO_API"
    Et il s'est connecté
    Quand il ouvre l'abonnement "Démonstration par l'API – DEMO_API" depuis la liste
    Et il clique sur "S'identifier avec ProConnect" du bloc des identifiants
    Et il clique sur "Obtenir les identifiants"
    # La copie ne peut être refusée qu'une fois la page des identifiants affichée.
    Et il lit "Pour votre sécurité, seuls les 4 premiers caractères sont affichés."
    Et son navigateur refuse la copie
    Et il clique sur "Copier le secret client"
    Alors il lit "La copie n'a pas fonctionné. Réessayez ; si le problème persiste, écrivez à support@hubee.numerique.gouv.fr."
    Et le message est espacé de l'identifiant comme un message de champ DSFR
    Et il ne lit pas "Copié dans le presse-papiers."

  # Le secret ne vit que dans la réponse du POST : en quittant la page, rien ne doit le garder. Turbo
  # conserve une copie des pages qu'il quitte et la réaffiche au retour arrière, sans requête : celle-ci
  # en est exclue, le retour arrière ramène au bloc de l'abonnement.
  @javascript
  Scénario: Le retour arrière ne réaffiche pas le secret
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert les identifiants de l'abonnement "DEMO_API"
    Et il s'est connecté
    Quand il ouvre l'abonnement "Démonstration par l'API – DEMO_API" depuis la liste
    Et il clique sur "S'identifier avec ProConnect" du bloc des identifiants
    Et il clique sur "Obtenir les identifiants"
    Et il lit "Pour votre sécurité, seuls les 4 premiers caractères sont affichés."
    Et il clique sur le lien "Retour à l'abonnement"
    Et il lit "Courriels de télédossiers"
    Et il revient en arrière dans son navigateur
    Alors il est sur l'abonnement, au bloc des identifiants
    Et le secret n'est nulle part dans la page

  # Les réglages ouvrent à la structure les télédossiers d'un flux : l'administrateur local confirme
  # d'abord son identité avec ProConnect, qui le ramène sur le formulaire, déverrouillé.
  Scénario: L'administrateur local active un abonnement tout juste validé
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert à sa structure l'abonnement "NOUVEAU" tout juste validé
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Nouveau flux – NOUVEAU"
    Et il choisit "Active dès aujourd'hui"
    Et il choisit "Portail"
    Et il clique sur "Enregistrer"
    Alors il lit "La réception est activée. Le mode d'accès est maintenant Portail."
    Et la fiche montre l'état "Actif" et l'accès "Portail"

  Scénario: L'administrateur local planifie une activation
    Étant donné il est administrateur local sans habilitation
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Démonstration inactive – DEMO_INACTIF"
    Et il choisit une activation dans 10 jours
    Et il clique sur "Enregistrer"
    Alors l'abonnement "Démonstration inactive – DEMO_INACTIF" est listé en activation dans 10 jours

  # Le jour ne sert qu'à « Active à partir du » : grisé tant qu'une autre option est cochée.
  @javascript
  Scénario: Le jour d'activation ne se saisit qu'en planifiant
    Étant donné il est administrateur local sans habilitation
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Démonstration inactive – DEMO_INACTIF"
    Alors le jour d'activation est grisé
    Quand il choisit "Active à partir du"
    Alors le jour d'activation se saisit
    Quand il choisit "Active dès aujourd'hui"
    Alors le jour d'activation est grisé

  Scénario: L'administrateur local désactive un abonnement
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Actes d'état civil – AEC"
    Et il choisit "Inactive"
    Et il clique sur "Enregistrer"
    Alors il lit "La réception est désactivée."
    Et la fiche montre l'état "Inactif" et l'accès "Portail"

  Scénario: Le membre ne peut pas modifier un abonnement
    Étant donné il est membre habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre directement la modification de l'abonnement "AEC"
    Alors il obtient une page introuvable
