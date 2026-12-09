# frozen_string_literal: true

module Portail
  module Subscriptions
    class Update
      # La trace : avant, ce qui était lu ; après, ce que l'amont a enregistré. Agent et organisation
      # recopiés pour survivre à leur suppression. Sans rescue, à dessein, comme la consultation des
      # identifiants : l'écriture est faite, une trace manquante doit se voir. Eventable : Event::TYPES.
      class RecordUpdate
        include Interactor

        def call
          Event.create!(eventable: membership, event_type: "subscription.updated", metadata:)
          # Le journal sans donnée personnelle : l'adresse reste dans la table.
          Rails.logger.info("Abonnement modifié",
            subscription_id: subscription.id, membership_id: membership.id, agent_id: membership.agent_id)
        end

        private

        def membership = context.membership

        def subscription = context.settings.subscription

        def metadata
          link = membership.organization_link
          {
            agent_id: membership.agent_id, email: membership.agent.email,
            siret: link.siret, insee_code: link.insee_code,
            subscription_id: subscription.id, data_stream_code: subscription.data_stream_code,
            request_id: context.request_id,
            before: settings(context.settings.subscription_detail), after: settings(context.subscription_detail),
            requested:
          }
        end

        # La lecture tait l'éditeur hors mode API : ce qui a été demandé dit qu'un passage au portail n'en
        # retire aucun.
        def requested
          context.settings.changed_settings.transform_values do |value|
            case value
            when Data then value.to_h
            when Time, ActiveSupport::TimeWithZone then value.getutc.iso8601
            else value
            end
          end
        end

        # L'instant en UTC, par `getutc` : `utc` changerait le fuseau de la valeur lue elle-même.
        def settings(subscription_detail)
          subscription = subscription_detail.subscription
          emails = subscription_detail.delivery_email_configuration
          {
            read_package: subscription.read_package,
            read_package_from: subscription.read_package_from&.getutc&.iso8601,
            access_mode: subscription.access_mode,
            notification_frequency: emails.frequency,
            notification_recipients: emails.recipients,
            editor_siret: subscription_detail.delegation&.editor_siret,
            editor_insee_code: subscription_detail.delegation&.editor_insee_code
          }
        end
      end
    end
  end
end
