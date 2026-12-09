# frozen_string_literal: true

# La gem vit dans un groupe hors `default` : Bundler ne l'auto-requiert pas.
require "hub_api_v1"

module Portail
  module HubAPI
    # Les abonnements d'une organisation, traduits en modèles du portail. La gem les sert déjà
    # dans le modèle V2 : permissions et mode d'accès, sans statut.
    module Subscriptions
      # Les abonnements d'une structure bougent rarement, mais un abonnement ajouté doit se voir
      # dans la foulée : un appel par structure et par dix minutes.
      CACHE_TTL = 10.minutes

      # La valeur est sérialisée : un attribut ajouté ou retiré casse la relecture de ce qui est déjà
      # en cache. La clé porte la forme, le passé se met hors jeu tout seul.
      CACHE_NAMESPACE = "portail/subscriptions/#{Portail::Subscription.members.join("-")}"

      class << self
        # Bornée sur le couple, pas sur le seul SIRET, que deux organisations peuvent partager.
        def list(siret:, insee_code:, client: HubApiV1.client)
          Portail::Subscription::List.new(
            subscriptions: HubApiV1::V2::Subscription.list(siret: siret, code_insee: insee_code, client: client)
              .map { |subscription| subscription_from(subscription) }
          )
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # Sans cache, contrairement à `fetch` : une modification faite dans le portail admin doit
        # se voir aussitôt sur le détail. Bornée sur le couple, comme la liste.
        def find(id:, siret:, insee_code:, client: HubApiV1.client)
          subscription_detail_from(HubApiV1::V2::Subscription.find(id: id, siret: siret, code_insee: insee_code,
            client: client))
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # Sans cache : le secret ne s'écrit nulle part, et les identifiants affichés sont ceux en
        # vigueur dans le serveur d'autorisation. Bornée sur le couple, comme le détail.
        def credentials(id:, siret:, insee_code:, client: HubApiV1.client)
          credentials = HubApiV1::V2::Subscription.credentials(id: id, siret: siret, code_insee: insee_code, client: client)
          Portail::Subscription::Credentials.new(client_id: credentials.client_id, client_secret: credentials.client_secret)
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # Les réglages dans les mots de la lecture (`Portail::SubscriptionSettingsForm#changed_settings`) ; la
        # gem relit l'abonnement et choisit elle-même le statut V1. Le canal et la fréquence des courriels,
        # String dans le portail, repartent en Symbol. Bornée sur le couple, comme le détail.
        def update(id:, siret:, insee_code:, client: HubApiV1.client, **settings)
          settings[:access_mode] = settings[:access_mode].to_sym if settings.key?(:access_mode)
          if (emails = settings[:delivery_email_configuration])
            settings[:delivery_email_configuration] = HubApiV1::V2::DeliveryEmailConfiguration.new(
              frequency: emails.frequency.to_sym, recipients: emails.recipients
            )
          end
          # nil retirerait l'éditeur, le formulaire n'en envoie jamais. Le nom se lit au référentiel, pas à l'écriture.
          if (delegation = settings[:delegation])
            settings[:delegation] = HubApiV1::V2::Delegation.new(editor_siret: delegation.editor_siret,
              editor_code_insee: delegation.editor_insee_code, editor_name: nil)
          end
          subscription_detail_from(HubApiV1::V2::Subscription.update(id: id, siret: siret, code_insee: insee_code,
            client: client, **settings))
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # Après une modification : la liste en cache, qui nourrit les flux proposés et leurs badges,
        # se relit à la prochaine lecture plutôt que dans dix minutes.
        def expire(siret:, insee_code:)
          Rails.cache.delete(cache_key(siret, insee_code))
        end

        # La liste, lue une fois par structure : `nil` quand l'amont ne répond pas, et chaque usage
        # en décide.
        def fetch(siret:, insee_code:)
          Rails.cache.fetch(cache_key(siret, insee_code), expires_in: CACHE_TTL) do
            list(siret: siret, insee_code: insee_code)
          end
        rescue HubAPI::Error => e
          Rails.logger.error("Abonnements indisponibles — #{e.class} : #{e.message}")
          nil
        end

        private

        def cache_key(siret, insee_code) = [CACHE_NAMESPACE, siret, insee_code]

        def subscription_detail_from(subscription_detail)
          configuration = subscription_detail.delivery_email_configuration

          Portail::Subscription::Detail.new(
            subscription: subscription_from(subscription_detail.subscription),
            delivery_email_configuration: Portail::Subscription::DeliveryEmailConfiguration.new(
              frequency: configuration.frequency.to_s, recipients: configuration.recipients
            ),
            delegation: delegation_from(subscription_detail.delegation)
          )
        end

        # nil sans éditeur, et hors mode API : la gem en décide.
        def delegation_from(delegation)
          return if delegation.nil?

          Portail::Subscription::Delegation.new(
            editor_siret: delegation.editor_siret,
            editor_insee_code: delegation.editor_code_insee,
            editor_name: delegation.editor_name
          )
        end

        def subscription_from(subscription)
          Portail::Subscription.new(
            id: subscription.id,
            subscriber: Portail::Organization.new(
              siret: subscription.organization.siret, insee_code: subscription.organization.code_insee
            ),
            data_stream_code: subscription.data_stream_code,
            data_stream_name: subscription.data_stream_name,
            read_package: subscription.read_package,
            create_package: subscription.create_package,
            read_package_from: subscription.read_package_from,
            # Symbol en amont, String dans le portail, comme l'état d'un télédossier ; un canal
            # non renseigné reste nil, « » ferait croire à une valeur.
            access_mode: subscription.access_mode&.to_s
          )
        end
      end
    end
  end
end
