# frozen_string_literal: true

module Portail
  module Subscriptions
    class Update
      # Bornée sur l'organisation du rattachement, comme le détail : l'abonnement autorisé ne
      # fournit que son identifiant et ce que la saisie a changé.
      class UpdateSubscription
        include Interactor

        def call
          context.subscription_detail = HubAPI::Subscriptions.update(
            id: subscription.id, siret: link.siret, insee_code: link.insee_code, **context.settings.changed_settings
          )
          HubAPI::Subscriptions.expire(siret: link.siret, insee_code: link.insee_code)
        rescue HubAPI::NotFound
          # Supprimé entre l'ouverture du formulaire et l'envoi : introuvable, comme sur le détail.
          Rails.logger.info("Abonnement introuvable en amont à la modification", subscription_id: subscription.id)
          context.fail!(error: :not_found)
        rescue HubAPI::SubscriptionUpdateRefused => e
          refused(e.reason)
        rescue HubAPI::InvalidRequest
          # La saisie a été validée : un réglage que la gem refuse encore avant l'appel serait un bug
          # d'appel. Rien n'est écrit : un refus, pas une panne à réessayer. Minuit passé entre la
          # saisie et l'envoi n'en est pas un, la gem le refuse avec son motif (`activation_date_passed`).
          refused(:unknown)
        rescue HubAPI::Error
          # La panne est déjà signalée par Portail::HubAPI. Un délai dépassé a peut-être abouti en
          # amont : la liste en cache se relira plutôt que d'affirmer l'état d'avant.
          HubAPI::Subscriptions.expire(siret: link.siret, insee_code: link.insee_code)
          context.fail!(error: :unavailable)
        end

        private

        def subscription = context.settings.subscription

        def link = context.membership.organization_link

        def refused(reason)
          Rails.logger.info("Modification d'abonnement refusée en amont", subscription_id: subscription.id, reason:)
          context.fail!(error: :refused, reason:)
        end
      end
    end
  end
end
