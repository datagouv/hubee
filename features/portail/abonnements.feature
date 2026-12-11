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
    Et il lit "Être prévenu par courriel"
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

  # Les adresses se saisissent en tags : une par une, collées en liste, ou choisies parmi les agents
  # de la structure habilités sur le flux. La fiche montre ensuite ce qui est enregistré.
  @javascript
  Scénario: L'administrateur local règle qui est prévenu par courriel
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert à sa structure l'abonnement "COURRIELS" qui prévient "contact@commune.fr"
    Et un collègue "collegue@example.gouv.fr" est habilité sur le flux "COURRIELS"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Flux à courriels – COURRIELS"
    Et il choisit "Une fois par jour"
    Et il saisit l'adresse "nouveau@commune.fr" puis Entrée
    Alors l'ajout est annoncé "Adresse ajoutée : nouveau@commune.fr"
    Quand il retire l'adresse "contact@commune.fr"
    Et il colle les adresses "a@commune.fr, b@commune.fr; c@commune.fr"
    Alors l'ajout est annoncé "3 adresses ajoutées"
    Quand il tape "coll" et choisit la suggestion "collegue@example.gouv.fr"
    Alors les adresses retenues sont "nouveau@commune.fr, a@commune.fr, b@commune.fr, c@commune.fr, collegue@example.gouv.fr"
    Quand il clique sur "Enregistrer"
    Alors il lit "Les 5 adresses seront prévenues par courriel : « Une fois par jour »."
    Et la fiche liste les destinataires "nouveau@commune.fr, a@commune.fr, b@commune.fr, c@commune.fr, collegue@example.gouv.fr"

  # Une adresse hors des suggestions s'ajoute sans connaître la touche Entrée : par l'option qui la propose en tête
  # de liste. Le compte des adresses suit.
  @javascript
  Scénario: Une adresse hors des suggestions s'ajoute par l'option « Ajouter », comme une suggestion
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert à sa structure l'abonnement "COURRIELS" qui prévient "contact@commune.fr"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Flux à courriels – COURRIELS"
    Alors il lit "1 adresse sera prévenue"
    Quand il tape "nouveau@commune.fr" et choisit la suggestion "Ajouter « nouveau@commune.fr »"
    Alors les adresses retenues sont "contact@commune.fr, nouveau@commune.fr"
    Et il lit "2 adresses seront prévenues"

  # Rien n'est ignoré en silence : l'adresse refusée reste dans le champ, le message dit pourquoi, et le
  # bloc reste visible tant qu'il porte une erreur.
  @javascript
  Scénario: Une adresse invalide, en double ou au-delà de 12 reste dans le champ, signalée
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert à sa structure l'abonnement "COURRIELS" qui prévient "contact@commune.fr"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Flux à courriels – COURRIELS"
    Et il saisit l'adresse "pas-une-adresse" puis Entrée
    Alors le champ des adresses contient "pas-une-adresse"
    Et il lit "Adresses destinataires : « pas-une-adresse » n'est pas une adresse électronique valide"
    Quand il saisit l'adresse "Contact@Commune.fr" puis Entrée
    Alors le champ des adresses contient "Contact@Commune.fr"
    Et il lit "Adresses destinataires : « Contact@Commune.fr » figure déjà dans la liste"
    Quand il vide le champ des adresses
    Et il colle les adresses "a1@commune.fr, a2@commune.fr, a3@commune.fr, a4@commune.fr, a5@commune.fr, a6@commune.fr, a7@commune.fr, a8@commune.fr, a9@commune.fr, a10@commune.fr, a11@commune.fr, a12@commune.fr"
    Alors l'ajout est annoncé "11 adresses ajoutées"
    Et le champ des adresses contient "a12@commune.fr"
    Et il lit "Adresses destinataires : 12 adresses au plus, retirez-en une"
    Quand il choisit "Aucun courriel"
    Alors les adresses sont affichées
    Quand il vide le champ des adresses
    Alors il ne lit pas "Adresses destinataires : 12 adresses au plus, retirez-en une"
    Et les adresses sont masquées

  # Aller chercher la fin de l'adresse dans un autre onglet ne la coupe pas : seule la sortie du champ
  # dans la page le rejuge.
  @javascript
  Scénario: Quitter l'onglet en pleine saisie ne coupe pas l'adresse
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert à sa structure l'abonnement "COURRIELS" qui prévient "contact@commune.fr"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Flux à courriels – COURRIELS"
    Et il tape "nouveau@co", passe sur un autre onglet et revient, puis tape "mmune.fr" et Entrée
    Alors l'ajout est annoncé "Adresse ajoutée : nouveau@commune.fr"
    Et les adresses retenues sont "contact@commune.fr, nouveau@commune.fr"

  # Le séparateur se lit dans le texte tapé, pas dans le nom de la touche : sur un clavier AZERTY vu par
  # un pilote qui nomme les touches à l'américaine, « m » arrive sous le nom « ; », et « ; » sous « , ».
  @javascript
  Scénario: Une adresse tapée sur un clavier AZERTY arrive entière
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert à sa structure l'abonnement "COURRIELS" qui prévient "contact@commune.fr"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Flux à courriels – COURRIELS"
    Et il tape "nouveau@commune.fr;" sur un clavier AZERTY
    Alors l'ajout est annoncé "Adresse ajoutée : nouveau@commune.fr"
    Et les adresses retenues sont "contact@commune.fr, nouveau@commune.fr"

  # Le message du serveur sur une adresse enregistrée reste tant que son tag est là.
  @javascript
  Scénario: Une adresse enregistrée invalide reste signalée jusqu'à son retrait
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et l'API amont sert à sa structure l'abonnement "COURRIELS" qui prévient "pas-une-adresse"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Flux à courriels – COURRIELS"
    Et il choisit "Une fois par jour"
    Et il clique sur "Enregistrer"
    Alors il lit "Adresses destinataires : « pas-une-adresse » n'est pas une adresse électronique valide"
    Quand il saisit l'adresse "nouveau@commune.fr" puis Entrée
    Alors il lit "Adresses destinataires : « pas-une-adresse » n'est pas une adresse électronique valide"
    Quand il retire l'adresse "pas-une-adresse"
    Alors il ne lit pas "Adresses destinataires : « pas-une-adresse » n'est pas une adresse électronique valide"
    Et les adresses retenues sont "nouveau@commune.fr"

  @javascript
  Scénario: Les adresses ne s'affichent que si des courriels partent
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Certificat de décès électronique – CERTDC"
    Alors les adresses sont affichées
    Quand il choisit "Aucun courriel"
    Alors les adresses sont masquées
    Quand il choisit "Deux fois par jour"
    Alors les adresses sont affichées

  # Sans JavaScript, le champ éditeur se montre avec son erreur : le choix est exigé au passage en API, et
  # seuls les éditeurs qui servent la démarche sont proposés, « Solution interne » en dernier.
  Scénario: L'administrateur local passe un abonnement à l'API en choisissant son éditeur
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et le référentiel compte l'éditeur "ARPÈGE", qui sert le flux "CERTDC", l'éditeur "DIGITECH" et la solution interne
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Certificat de décès électronique – CERTDC"
    Et il choisit "API"
    Et il clique sur "Enregistrer"
    Alors il lit "Éditeur délégué : choisissez qui se connecte à l'API pour votre structure"
    Et les éditeurs proposés sont "ARPÈGE, Solution interne"
    Quand il choisit l'éditeur "ARPÈGE"
    Et il clique sur "Enregistrer"
    Alors il lit "Le mode d'accès est maintenant API. L'éditeur délégué est maintenant ARPÈGE."
    Et la fiche montre l'éditeur délégué "ARPÈGE"

  @javascript
  Scénario: Le champ éditeur ne s'affiche qu'en mode API
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et le référentiel compte l'éditeur "ARPÈGE", qui sert le flux "CERTDC", l'éditeur "DIGITECH" et la solution interne
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Certificat de décès électronique – CERTDC"
    Alors le champ éditeur est masqué
    Quand il choisit "API"
    Alors le champ éditeur est affiché
    Et il lit "Changer d'éditeur ne retire pas l'accès à l'éditeur précédent"
    Quand il choisit "Portail"
    Alors le champ éditeur est masqué

  # « Non renseigné » se choisit de nouveau, mais ne s'enregistre pas en mode API : régler autre chose oblige
  # aussi à choisir un éditeur.
  @javascript
  Scénario: Un abonnement API sans éditeur n'enregistre rien avant d'en avoir un
    Étant donné il est administrateur local habilité sur le seul flux "CERTDC"
    Et le référentiel compte l'éditeur "ARPÈGE", qui sert le flux "DEMO_API", l'éditeur "DIGITECH" et la solution interne
    Et il s'est connecté
    Quand il ouvre la modification de l'abonnement "Démonstration par l'API – DEMO_API"
    Et il choisit l'éditeur "ARPÈGE"
    Et il choisit l'éditeur "Non renseigné"
    Et il choisit "Aucun courriel"
    Et il clique sur "Enregistrer"
    Alors il lit "Éditeur délégué : choisissez qui se connecte à l'API pour votre structure"
    Quand il choisit l'éditeur "ARPÈGE"
    Et il clique sur "Enregistrer"
    Alors il lit "L'éditeur délégué est maintenant ARPÈGE."

  Scénario: Le membre ne peut pas modifier un abonnement
    Étant donné il est membre habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre directement la modification de l'abonnement "AEC"
    Alors il obtient une page introuvable
