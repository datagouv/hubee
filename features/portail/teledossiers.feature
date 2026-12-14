# language: fr
Fonctionnalité: Les télédossiers de l'organisation
  En tant qu'agent connecté
  Afin de suivre les dossiers de ma structure
  Je veux consulter les télédossiers de mon organisation et ouvrir leur détail

  Contexte:
    Étant donné un agent rattaché à une organisation
    Et il est habilité sur le flux "CERTDC"
    Et ProConnect est prêt à l'authentifier
    Et sa structure reçoit le flux "CERTDC" par le portail
    Et l'API amont sert un télédossier pour son organisation

  Scénario: L'agent connecté arrive sur les télédossiers de sa structure
    Étant donné il s'est connecté
    Alors il voit le télédossier "DGS-CERTDC-0000000000001-01" dans la liste

  Scénario: L'agent ouvre le détail d'un télédossier
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors il voit le détail du télédossier, demandeur compris
    Et il voit le flux nommé "Certificat de décès électronique"

  Scénario: L'agent fait avancer un télédossier depuis son détail
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors il ne peut pas encore décider du télédossier
    Quand il télécharge la pièce "certificat.pdf"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors il ne peut pas clore le télédossier
    Quand il finalise le traitement du télédossier
    Alors il voit le télédossier au statut "Traité"
    Et l'historique porte le changement signé "Alex MARTIN"

  Scénario: L'agent qui décide sur une page affichée avant l'arrivée d'une pièce apprend à la télécharger d'abord
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000007-01" dont aucune pièce n'est reçue
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000007-01"
    Et la pièce "acte.pdf" du télédossier "DGS-CERTDC-0000000000007-01" passe « Reçue » entre-temps
    Et il finalise le traitement du télédossier
    Alors il est invité à télécharger d'abord une pièce du télédossier pour le passer au statut "Traité"
    Et il voit le télédossier au statut "Nouveau"

  # Le télédossier du contexte porte une pièce reçue et aucune récupération : il est bloqué.
  Scénario: L'agent comprend avant de choisir pourquoi il ne peut pas encore décider
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors on lui explique que les états "« En cours », « Refusé » et « Traité »" attendent une pièce téléchargée
    Et il ne peut pas encore décider du télédossier

  Scénario: L'explication tient lieu de formulaire quand il ne reste rien à proposer
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000008-01" en attente de compléments
    Et il s'est connecté
    Quand il filtre sur l'état "En attente de compléments"
    Et il ouvre le télédossier "DGS-CERTDC-0000000000008-01"
    Alors on lui explique que les états "« Refusé » et « Traité »" attendent une pièce téléchargée
    Et aucun changement d'état ne lui est proposé

  # Le détail relit l'historique à chaque ouverture : c'est en y revenant que les états reviennent.
  Scénario: L'agent débloque le télédossier en téléchargeant une pièce
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors il peut décider du télédossier, sans explication

  Scénario: L'agent débloque le télédossier par l'archive que lui offre l'explication
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge l'archive proposée par l'explication
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors l'historique porte "Alex MARTIN a téléchargé l'archive des pièces"
    Et il peut décider du télédossier, sans explication

  # Une récupération vaut quel que soit l'agent, et le portail d'où elle vient.
  Scénario: Un télédossier récupéré par un autre agent depuis le portail V1 n'est pas bloqué
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000009-01" dont "Camille LEROY" a téléchargé une pièce depuis le portail V1
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000009-01"
    Alors l'historique porte "Camille LEROY a téléchargé « certificat.pdf »"
    Et il peut décider du télédossier, sans explication

  Scénario: Un télédossier sans pièce reçue ne retient aucune décision
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000007-01" dont aucune pièce n'est reçue
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000007-01"
    Alors il peut décider du télédossier, sans explication

  # Matrice rôle × habilitation, sur la liste et le détail : l'explication suit la lecture du
  # dossier. Aucune ligne ne se déduit d'une autre.
  Plan du scénario: L'explication s'offre à qui lit le télédossier bloqué : <rattachement>
    Étant donné il est <rattachement>
    Et il s'est connecté
    Alors il voit le télédossier "DGS-CERTDC-0000000000001-01" dans la liste
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors on lui explique que les états "« En cours », « Refusé » et « Traité »" attendent une pièce téléchargée

    Exemples:
      | rattachement                                            |
      | membre habilité sur le seul flux "CERTDC"               |
      | administrateur local habilité sur le seul flux "CERTDC" |
      | administrateur local sans habilitation                  |

  Plan du scénario: Le télédossier bloqué reste fermé, explication incluse, à qui ne le lit pas : <rattachement>
    Étant donné il est <rattachement>
    Et il s'est connecté
    Alors il ne voit pas le télédossier "DGS-CERTDC-0000000000001-01" dans la liste
    Quand il ouvre directement le télédossier "DGS-CERTDC-0000000000001-01"
    Alors le télédossier lui reste fermé, explication incluse

    Exemples:
      | rattachement                                         |
      | membre habilité sur le seul flux "AEC"               |
      | administrateur local habilité sur le seul flux "AEC" |

  # Le système client de la structure traite un flux reçu par l'API : ses télédossiers ne s'ouvrent
  # dans le portail par aucun chemin, ni la liste ni le lien direct, quels que soient le rôle et
  # les habilitations.
  Plan du scénario: Le télédossier d'un flux reçu par l'API reste fermé : <rattachement>
    Étant donné sa structure reçoit le flux "DEMO_API" par l'API
    Et l'API amont sert aussi un télédossier "DGS-DEMO-0000000000006-01" sur le flux "DEMO_API"
    Et il est <rattachement>
    Et il s'est connecté
    Alors il ne voit pas le télédossier "DGS-DEMO-0000000000006-01" dans la liste
    Quand il ouvre directement le télédossier "DGS-DEMO-0000000000006-01"
    Alors il obtient une page introuvable, sans que le dossier lui soit montré

    Exemples:
      | rattachement                                              |
      | membre habilité sur le seul flux "DEMO_API"               |
      | administrateur local sans habilitation                    |
      | administrateur local habilité sur le seul flux "DEMO_API" |

  Scénario: L'agent accuse réception d'un nouveau télédossier depuis son détail
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il le marque reçu
    Alors il voit le télédossier au statut "Reçu"
    Et l'historique porte le changement signé "Alex MARTIN"
    Et on ne lui propose plus de le marquer reçu

  Scénario: L'agent commence l'instruction d'un télédossier dont il a téléchargé une pièce
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors on ne lui propose pas encore d'en commencer l'instruction
    Quand il télécharge la pièce "certificat.pdf"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il en commence l'instruction
    Alors il voit le télédossier au statut "En cours"
    Et l'historique porte le changement signé "Alex MARTIN"
    Et on ne lui propose plus d'en commencer l'instruction

  Scénario: L'agent qui commence l'instruction d'un télédossier décidé entre-temps n'en réécrit pas l'état
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000009-01" dont "Camille LEROY" a téléchargé une pièce depuis le portail V1
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000009-01"
    Et "Camille LEROY" passe le télédossier "DGS-CERTDC-0000000000009-01" au statut « Traité » entre-temps
    Et il en commence l'instruction
    Alors il apprend que le télédossier a peut-être changé d'état entre-temps
    Et il voit le télédossier au statut "Traité"

  Scénario: L'agent joint une pièce en faisant avancer un télédossier
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il finalise le traitement du télédossier en joignant "decision.pdf"
    Alors il voit le télédossier au statut "Traité"
    Et l'historique porte "Alex MARTIN a déposé une pièce"
    Et la pièce ajoutée "decision.pdf" figure au détail

  Scénario: L'agent adresse un message à la personne concernée en faisant avancer un télédossier
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il finalise le traitement du télédossier avec le message "Votre demande est acceptée."
    Alors il voit le télédossier au statut "Traité"
    Et l'historique porte "Votre demande est acceptée."

  Scénario: Une pièce refusée par l'antivirus laisse l'état intact
    Étant donné il s'est connecté
    Et l'analyse antivirus refusera le prochain fichier
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il finalise le traitement du télédossier en joignant "decision.pdf"
    Alors il voit que la pièce a été refusée par l'antivirus
    Et il voit le télédossier au statut "Nouveau"

  Scénario: Le détail inventorie les pièces et déroule l'historique
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors il voit l'inventaire des pièces et l'historique

  # L'intitulé vient des abonnements de la structure. La liste et le filtre le donnent seul ; le
  # détail garde le code, c'est lui que le support connaît. Les autres scénarios n'en posent
  # aucun : le code seul suffit à identifier la ligne.
  Scénario: L'agent lit la démarche d'un télédossier sans connaître son code
    Étant donné l'API amont nomme le flux "CERTDC" "Certificat de décès électronique"
    Et il s'est connecté
    Alors il voit le télédossier "DGS-CERTDC-0000000000001-01" sous la démarche "Certificat de décès électronique"
    Et le filtre propose les flux "Certificat de décès électronique"

  # Chaque état est une page : une navigation, pas un onglet.
  Scénario: L'agent passe d'un état à l'autre par le menu latéral
    Étant donné l'API amont sert aussi un télédossier traité pour son organisation
    Et il s'est connecté
    Quand il filtre sur l'état "Traité"
    Alors la liste est celle de l'état "Traité"

  # L'amont ne borne que sur l'organisation : le refus par flux est le nôtre.
  Scénario: Un télédossier hors habilitation reste fermé
    Étant donné l'API amont sert aussi un télédossier sur un flux non habilité
    Et il s'est connecté
    Quand il ouvre directement ce télédossier
    Alors il obtient une page introuvable, sans que le dossier lui soit montré

  # HubEE supervise cet état : ni dans le menu, ni par son adresse.
  Scénario: Un télédossier en erreur d'intégration reste fermée
    Étant donné l'API amont sert aussi un télédossier en erreur d'intégration pour son organisation
    Et il s'est connecté
    Alors le menu des états ne propose pas "Erreur d'intégration"
    Quand il ouvre directement ce télédossier
    Alors il obtient une page introuvable, sans que le dossier lui soit montré

  # Le filtre et le tri sont portés par l'URL : la page se recharge et se partage telle quelle.
  Scénario: L'agent restreint la liste à un flux
    Étant donné il est habilité sur le flux "AEC"
    Et sa structure reçoit le flux "AEC" par le portail
    Et l'API amont sert aussi un télédossier "DGS-AEC-0000000000002-01" sur le flux "AEC"
    Et il s'est connecté
    Quand il filtre sur le flux "AEC"
    Alors il ne voit que le télédossier "DGS-AEC-0000000000002-01"

  Scénario: L'agent restreint la liste à plusieurs flux à la fois
    Étant donné il est habilité sur le flux "AEC"
    Et il est habilité sur le flux "DEMO"
    Et sa structure reçoit le flux "AEC" par le portail
    Et sa structure reçoit le flux "DEMO" par le portail
    Et l'API amont sert aussi un télédossier "DGS-AEC-0000000000002-01" sur le flux "AEC"
    Et l'API amont sert aussi un télédossier "DGS-DEMO-0000000000004-01" sur le flux "DEMO"
    Et il s'est connecté
    Quand il filtre sur les flux "AEC, CERTDC"
    Alors il ne voit que les télédossiers "DGS-AEC-0000000000002-01, DGS-CERTDC-0000000000001-01"

  # Le numéro suffit, complet ou tronqué : c'est ainsi qu'il circule entre les agents.
  Scénario: L'agent retrouve un télédossier par un fragment de son numéro
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000005-01" sur le flux "CERTDC"
    Et il s'est connecté
    Quand il cherche le numéro "0000000000005"
    Alors il ne voit que le télédossier "DGS-CERTDC-0000000000005-01"

  # Même périmètre qu'en liste : un numéro hors habilitation ne renvoie rien, sans confirmer le dossier.
  Scénario: Un numéro hors habilitation ne renvoie rien
    Étant donné l'API amont sert aussi un télédossier sur un flux non habilité
    Et il s'est connecté
    Quand il cherche le numéro "DGS-AEC-0000000000002-01"
    Alors aucun télédossier ne correspond à ses critères

  Scénario: L'agent restreint la liste à une période de transmission
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000003-01" transmis le "2026-08-20"
    Et il s'est connecté
    Quand il filtre sur les télédossiers transmis jusqu'au "2026-08-31"
    Alors il ne voit que le télédossier "DGS-CERTDC-0000000000003-01"

  # Le calendrier suit la saisie : la fin ne peut pas précéder le début. Le serveur refuse de toute façon.
  @javascript
  Scénario: L'agent ne peut pas choisir une fin de période avant son début
    Étant donné il s'est connecté
    Quand il saisit le début de période "2026-08-20"
    Alors la fin de période ne peut pas précéder le "2026-08-20"

  # Les plus récentes d'abord par défaut : un clic sur l'en-tête inverse l'ordre.
  Scénario: L'agent inverse l'ordre de transmission
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000003-01" transmis le "2026-08-20"
    Et il s'est connecté
    Quand il trie par « Transmis le »
    Alors les télédossiers sont listés dans l'ordre "DGS-CERTDC-0000000000003-01, DGS-CERTDC-0000000000001-01"

  # Sans habilitation nommée, les flux proposés viennent des abonnements de la structure : seuls
  # ceux en lecture via le portail comptent, et jamais ceux d'une autre organisation du même SIRET.
  Scénario: L'administrateur local sans habilitation filtre sur les flux reçus par le portail
    Étant donné il est administrateur local sans habilitation
    Et l'API amont sert à sa structure des abonnements de toutes natures
    Et il s'est connecté
    Alors le filtre propose les flux "Actes d'état civil, Certificat de décès électronique"
    Quand il filtre sur le flux "Actes d'état civil"
    Alors il ne voit que le télédossier "DGS-AEC-0000000000002-01"

  Scénario: L'agent télécharge une pièce reçue depuis le détail
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Alors il obtient le fichier "certificat.pdf" en pièce jointe

  # L'adresse seule, sans passer par le détail, à travers toute la chaîne.
  Scénario: L'agent récupère une pièce reçue par son adresse
    Étant donné il s'est connecté
    Quand il récupère directement la pièce "certificat.pdf" du télédossier "DGS-CERTDC-0000000000001-01"
    Alors il obtient le fichier "certificat.pdf" en pièce jointe

  # La trace écrite à l'amont revient dans l'historique que lit le portail : le type d'événement
  # qu'écrit la gem doit bien retomber sur la phrase du téléchargement, et pas sur le repli.
  Scénario: La récupération d'une pièce s'inscrit à l'historique du télédossier
    Étant donné il s'est connecté
    Quand il récupère directement la pièce "certificat.pdf" du télédossier "DGS-CERTDC-0000000000001-01"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors l'historique porte "Alex MARTIN a téléchargé « certificat.pdf »"

  # Le dossier a atteint le plafond d'événements de l'amont : la récupération ne peut plus y être
  # inscrite, donc la pièce n'est pas remise.
  Scénario: Une pièce dont la récupération ne peut pas être tracée n'est pas remise
    Étant donné l'historique du télédossier "DGS-CERTDC-0000000000001-01" est saturé
    Et il s'est connecté
    Quand il récupère directement la pièce "certificat.pdf" du télédossier "DGS-CERTDC-0000000000001-01"
    Alors il voit que la pièce ne peut pas être remise

  # Le complément arrive par un événement de l'émetteur : il se télécharge comme une pièce du
  # dépôt ; celui encore en attente n'a pas de lien.
  Scénario: L'agent télécharge une pièce ajoutée par l'émetteur
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000008-01" complété par l'émetteur de "complement.pdf", et de "annexe.pdf" encore en attente
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000008-01"
    Alors la pièce "annexe.pdf" est signalée "En attente"
    Quand il télécharge la pièce "complement.pdf"
    Alors il obtient le fichier "complement.pdf" en pièce jointe
    Quand il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000008-01"
    Alors l'historique porte le téléchargement de "complement.pdf" par "Alex MARTIN"

  # La pièce que l'agent vient de joindre est reçue dès la fin du dépôt : il la relit aussitôt.
  Scénario: L'agent relit la pièce qu'il a jointe à son changement d'état
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Et il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il finalise le traitement du télédossier en joignant "decision.pdf"
    Et il télécharge la pièce "decision.pdf"
    Alors il obtient en pièce jointe le fichier "decision.pdf" qu'il a joint
    Quand il ouvre directement le télédossier "DGS-CERTDC-0000000000001-01"
    Alors l'historique porte le téléchargement de "decision.pdf" par "Alex MARTIN"

  Scénario: Une pièce hors habilitation reste fermée
    Étant donné l'API amont sert aussi un télédossier sur un flux non habilité
    Et il s'est connecté
    Quand il récupère directement la pièce "certificat.pdf" de ce télédossier
    Alors il obtient une page introuvable, sans que le dossier lui soit montré

  # Une archive des seules pièces reçues, sous le nom que les agents classent déjà : l'agent sait
  # avant le clic ce qui n'y sera pas, et l'état de la pièce manquante reste lisible dans le tableau.
  Scénario: L'agent télécharge l'archive des pièces reçues depuis le détail
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000006-01" dont deux pièces sur trois sont reçues
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000006-01"
    Alors la pièce "acte.pdf" est signalée "En attente"
    Quand il télécharge l'archive "Télécharger 2 pièces reçues sur 3 (ZIP)" le "23/09/2026 14:05"
    Alors il obtient l'archive "20260923-14.05_DGS-CERTDC-0000000000006-01.zip" avec les pièces "certificat.pdf, flux.xml"
    Quand il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000006-01"
    Alors l'historique porte "Alex MARTIN a téléchargé l'archive des pièces"

  # Le complément de l'émetteur part avec le dépôt ; celui encore en attente compte dans le total.
  Scénario: L'archive reprend les pièces ajoutées reçues
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000008-01" complété par l'émetteur de "complement.pdf", et de "annexe.pdf" encore en attente
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000008-01"
    Et il télécharge l'archive "Télécharger 2 pièces reçues sur 3 (ZIP)" le "02/10/2026 14:05"
    Alors il obtient l'archive "20261002-14.05_DGS-CERTDC-0000000000008-01.zip" avec les pièces "certificat.pdf, complement.pdf"
    Quand il se rend sur l'accueil
    Et il ouvre le télédossier "DGS-CERTDC-0000000000008-01"
    Alors l'historique porte "Alex MARTIN a téléchargé l'archive des pièces"

  Scénario: Un télédossier sans pièce reçue ne propose pas d'archive
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000007-01" dont aucune pièce n'est reçue
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000007-01"
    Alors la pièce "acte.pdf" est signalée "En attente"
    Et aucune archive n'est proposée

  # L'annonce précède le refus : les téléchargements se grisent avant que l'amont ne les refuse.
  Scénario: Un télédossier à l'historique plein suspend ses téléchargements
    Étant donné l'historique du télédossier "DGS-CERTDC-0000000000001-01" est saturé
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Alors il est prévenu que l'historique est plein
    Et l'archive "Télécharger l'archive de la pièce reçue (ZIP)" est grisée

  # L'amont reste seul juge : une page ouverte avant que l'historique ne se remplisse propose encore
  # l'archive. Le refus arrive en page, jamais en fichier enregistré sur le disque de l'agent.
  Scénario: Une archive dont la récupération ne peut pas être tracée n'est pas remise
    Étant donné il s'est connecté
    Et il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Mais l'historique du télédossier "DGS-CERTDC-0000000000001-01" est saturé
    Quand il télécharge l'archive "Télécharger l'archive de la pièce reçue (ZIP)"
    Alors il voit que l'archive ne peut pas être remise

  # Un téléchargement qui tarde : le navigateur ne montre rien tant que le premier octet n'est pas
  # parti. La fenêtre d'attente retient l'agent de quitter la page ou de recliquer. Chrome piloté ne
  # rend la main qu'une fois la réponse arrivée : sans signal de départ, la fenêtre est encore
  # telle que l'agent la voit pendant l'attente.
  @javascript
  Scénario: L'agent patiente devant une pièce qui tarde
    Étant donné l'API amont met 3 secondes à remettre une pièce
    Et le signal de départ ne parvient pas à la page
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Alors la fenêtre "Préparation du téléchargement" s'ouvre à l'étape "Récupération du fichier"
    Et elle en est à l'étape 1 sur 2
    Et son titre a le focus
    Et elle annonce une durée prévue
    Et elle ne propose pas encore de la fermer
    Et les autres téléchargements sont suspendus pendant la préparation

  # Le départ se joue pendant que Chrome piloté ne rend pas la main : la page note elle-même les
  # étapes que la fenêtre affiche.
  @javascript
  Scénario: La fenêtre accompagne l'attente jusqu'au départ du fichier
    Étant donné l'API amont met 3 secondes à remettre une pièce
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et la page note les étapes de la fenêtre d'attente
    Et il télécharge la pièce "certificat.pdf"
    Alors la fenêtre d'attente se ferme d'elle-même
    Et la fenêtre a montré "Étape 1 sur 2 : Récupération du fichier" puis "Étape 2 sur 2 : Envoi vers votre navigateur"
    Et la pièce "certificat.pdf" est à nouveau téléchargeable
    Et le lien de la pièce "certificat.pdf" a de nouveau le focus

  @javascript
  Scénario: Une pièce rapide n'ouvre aucune fenêtre
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Alors aucune fenêtre d'attente ne s'ouvre
    Et la pièce "certificat.pdf" est à nouveau téléchargeable

  # Sans signal, la fenêtre ne retient jamais l'agent : elle dit quoi vérifier et rend la main.
  @javascript
  Scénario: L'agent n'est jamais prisonnier de la fenêtre
    Étant donné l'API amont met 12 secondes à remettre une pièce
    Et le délai de secours de la fenêtre d'attente est de 6 secondes
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Alors la fenêtre lui dit de vérifier ses téléchargements
    Quand il ferme la fenêtre d'attente
    Alors aucune fenêtre d'attente n'est ouverte

  @javascript
  Scénario: Un clic modifié n'arme rien
    Étant donné l'API amont met 5 secondes à remettre une pièce
    Et il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il ouvre la pièce "certificat.pdf" dans un nouvel onglet
    Alors aucune fenêtre d'attente ne s'ouvre
    Et la pièce "certificat.pdf" est à nouveau téléchargeable

  # Le détail se relit seul quand le fichier part : l'historique et les actions suivent, sans que la
  # page se recharge et sans rien perdre de ce que l'agent avait commencé.
  @javascript
  Scénario: L'historique montre le téléchargement sans recharger la page
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Alors l'historique porte "Alex MARTIN a téléchargé « certificat.pdf »"
    Et l'explication du téléchargement attendu a disparu
    Et la page ne s'est pas rechargée

  @javascript
  Scénario: Le téléchargement qui remplit l'historique grise les actions
    Étant donné l'API amont sert aussi un télédossier "DGS-CERTDC-0000000000009-01" à 54 événements
    Et il s'est connecté
    Et il est connecté au portail
    Quand il ouvre directement le télédossier "DGS-CERTDC-0000000000009-01"
    Et il télécharge la pièce "certificat.pdf"
    Alors l'historique de 55 événements est annoncé presque plein
    Et la pièce "certificat.pdf" est grisée

  @javascript
  Scénario: Une saisie en cours n'est jamais perdue
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il ouvre les autres états
    Et il choisit l'état "En attente de compléments" et écrit "Merci d'ajouter l'acte"
    Et il télécharge la pièce "certificat.pdf"
    Alors l'historique porte "Alex MARTIN a téléchargé « certificat.pdf »"
    Et l'état "En attente de compléments" et le message "Merci d'ajouter l'acte" sont toujours là
    Et les états débloqués par le téléchargement lui sont proposés
    Et il peut encore refermer puis rouvrir les autres états

  # Le formulaire enregistré repart à vide : rien ne doit pouvoir être envoyé deux fois.
  @javascript
  Scénario: Un changement d'état enregistré repart d'un formulaire vide
    Étant donné il s'est connecté
    Quand il ouvre le télédossier "DGS-CERTDC-0000000000001-01"
    Et il télécharge la pièce "certificat.pdf"
    Et il ouvre les autres états
    Et il choisit l'état "En cours" et écrit "Dossier pris en charge"
    Et il enregistre le changement d'état
    Alors le formulaire d'état est toujours proposé
    Et le message "Dossier pris en charge" n'est plus dans le formulaire
