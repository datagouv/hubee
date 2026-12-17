# frozen_string_literal: true

module Portail
  module Access
    # La preuve qu'un agent déjà connecté s'est réauthentifié récemment, et ce qu'elle autorise.
    # ProConnect n'atteste pas l'heure de la dernière saisie (`auth_time` vaut la fin de son parcours) :
    # la fraîcheur est celle d'une déconnexion puis d'une connexion déclenchées par le portail,
    # jamais celle de la session déjà ouverte. La règle ne peut pas vivre sur ProviderSession : un
    # modèle AR de `::` ne porte pas de logique d'un seul module.
    module Reauthentication
      # Ce que demande une action sensible : son niveau (ce que la reconnexion exige, et si la preuve
      # vaut pour cette action sur cet objet, une seule fois) et la durée de sa preuve.
      Action = Data.define(:level, :window)

      # Les actions sensibles du portail, chacune déclarée une seule fois : le garde qui la protège et
      # la page qui la propose en tirent niveau et durée, sans les réécrire.
      ACTIONS = {
        # Un clic : la preuve faite juste avant suffit.
        credentials: Action.new(level: :very_sensitive, window: 5.minutes),
        # Ouvrent à l'organisation les télédossiers d'un flux, autant que les identifiants. Un formulaire
        # se remplit : avec 5 minutes, l'envoi repartirait vers ProConnect, la saisie perdue.
        subscription_settings: Action.new(level: :very_sensitive, window: 15.minutes),
        # L'activation initiale d'un flux de SECOND_FACTOR_ACTIVATION_DATA_STREAMS : au second facteur,
        # que la plupart des administrateurs locaux ont, contrairement à l'identité vérifiée.
        subscription_activation: Action.new(level: :sensitive, window: 15.minutes),
        agent_addition: Action.new(level: :sensitive, window: 15.minutes),
        # Réutilisable : un nouveau flux, et l'administrateur y habilite plusieurs agents d'affilée.
        agent_update: Action.new(level: :sensitive, window: 15.minutes)
      }.freeze

      # Ce que la reconnexion demande à ProConnect. Sensible : le second facteur, comme à la connexion.
      # Très sensible : l'identité vérifiée.
      ESSENTIAL_ACR = {
        sensitive: AuthenticationLevels::SECOND_FACTOR,
        very_sensitive: AuthenticationLevels::VERIFIED_IDENTITY
      }.freeze

      # Ce qu'une page peut dire d'une action sensible sur un objet : débloquée ou non, et jusqu'à
      # quand. Un état nommé, pour que la vue n'ait pas à lire un nil comme un signal.
      Status = Data.define(:unlocked_until) do
        def unlocked? = !unlocked_until.nil?
      end

      class << self
        def level(action) = declared(action).level

        def window(action) = declared(action).window

        def purpose(action, subject_id) = "#{action}:#{subject_id}"

        def essential_acr(action) = ESSENTIAL_ACR.fetch(level(action))

        # L'action que protège le réglage de cet abonnement, pour son garde comme pour sa page.
        def subscription_action(subscription)
          eligible = SECOND_FACTOR_ACTIVATION_DATA_STREAMS.include?(subscription.data_stream_code)
          (eligible && subscription.awaiting_activation?) ? :subscription_activation : :subscription_settings
        end

        # Pour l'affichage seulement : il n'ouvre rien, le garde reste seul à décider et à consommer.
        # Débloquée selon la marge, mais l'échéance dite est celle de la preuve.
        def status(provider_session, action:, subject_id:, margin: 0.seconds)
          unlocked = satisfied?(provider_session, action:, subject_id:, margin:)
          Status.new(unlocked_until: (provider_session.reauthenticated_at + window(action) if unlocked))
        end

        # Le nouvel id_token remplace l'ancien : celui-ci correspond à une session ProConnect fermée
        # par la réauthentification, « Se déconnecter » ne doit plus le présenter. L'`acr` et l'`amr`
        # suivent le jeton : ce sont ceux de la session ProConnect en cours, pas ceux de la connexion au
        # portail. Une réauthentification sensible peut donc les abaisser (identité vérifiée à la
        # connexion, second facteur seul ici) : rien ne doit autoriser sur eux, les gardes jugent le
        # jeton au retour.
        def record!(provider_session, purpose:, id_token:, acr:, amr:)
          provider_session.update!(reauthenticated_at: Time.current, reauthenticated_for: purpose,
            reauthentication_consumed_at: nil, provider_id_token: id_token, acr:, amr:)
        end

        # Sans effet de bord : le garde d'une action sensible, et l'affichage. Le garde d'une action très
        # sensible passe par `consume!`. `margin` : la preuve doit valoir encore au moins ce temps-là, pour
        # laisser à l'agent celui de remplir un formulaire. Refusée au niveau très sensible, dont la preuve
        # est consommée par l'action même : ignorée, elle laisserait croire à une protection.
        def satisfied?(provider_session, action:, subject_id:, margin: 0.seconds)
          level = level(action)
          if level == :very_sensitive && margin.positive?
            raise ArgumentError, "pas de marge au niveau très sensible : la preuve est consommée par l'action même"
          end

          reauthenticated_at = provider_session&.reauthenticated_at
          return false if reauthenticated_at.nil?

          # Assez fraîche, à tout niveau ; seul le très sensible demande en plus sa propre preuve, inemployée.
          return false if reauthenticated_at + window(action) < margin.from_now
          return true if level == :sensitive

          provider_session.reauthenticated_for == purpose(action, subject_id) &&
            provider_session.reauthentication_consumed_at.nil?
        end

        # Une seule requête conditionnelle : de deux consultations simultanées, une seule passe. La
        # session est rechargée ensuite : restée périmée, un `record!` suivant ne verrait pas la
        # consommation à effacer et ne l'écrirait pas.
        def consume!(provider_session, action:, subject_id:)
          consumed = ProviderSession
            .where(id: provider_session.id, reauthenticated_for: purpose(action, subject_id), reauthentication_consumed_at: nil)
            .where(reauthenticated_at: window(action).ago..)
            .update_all(reauthentication_consumed_at: Time.current) == 1
          provider_session.reload if consumed
          consumed
        end

        private

        def declared(action) = ACTIONS.fetch(action) { raise ArgumentError, "action sensible inconnue : #{action.inspect}" }
      end
    end
  end
end
