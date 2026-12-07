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

  Scénario: Le membre ne peut pas ajouter d'agent
    Étant donné il est membre habilité sur le seul flux "CERTDC"
    Et il s'est connecté
    Quand il ouvre directement l'adresse d'ajout d'un agent
    Alors il obtient une page introuvable
