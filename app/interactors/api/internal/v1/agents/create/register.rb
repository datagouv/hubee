# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction. Les vérifications
          # ont précédé : seuls les refus nés d'un appel simultané sont rendus, toute autre invalidité lève.
          #
          # Pas d'étape partagée avec le portail : les invariants (verrou de l'agent, un rattachement par SIRET,
          # agent unique par adresse même sous concurrence, membre habilité) vivent dans Membership. Ce qui reste
          # diffère d'une plateforme à l'autre : l'origine et les champs des traces (`send_invitation` demandé
          # par l'appelant, `source_info`), et le vocabulaire de l'échec (des `refusals` de l'API, des erreurs
          # sur le formulaire au portail).
          class Register
            include Interactor

            REFUSALS = {already_attached: [:agent_id, :taken], siret_already_attached: [:organization_link, :siret_already_attached]}.freeze

            def call
              ActiveRecord::Base.transaction do
                agent_created = save_membership
                context.agent_created = agent_created
                Event.create!(eventable: agent, event_type: "agent.created", metadata: metadata.merge(send_invitation: context.send_invitation)) if agent_created
                Event.create!(eventable: membership, event_type: "membership.created", metadata:)
              end
            end

            private

            def membership = context.membership

            def agent = membership.agent

            # Un appel simultané a rattaché l'agent depuis les vérifications : le verrou du modèle le fait
            # attendre, puis la validation le voit. L'index est le filet si le verrou disparaît un jour.
            def save_membership
              membership.save_with_agent!
            rescue ActiveRecord::RecordInvalid => e
              refusal = REFUSALS.find { |_, (attribute, type)| e.record.errors.of_kind?(attribute, type) }&.first
              raise unless refusal

              context.fail!(refusals: [refusal])
            rescue ActiveRecord::RecordNotUnique
              context.fail!(refusals: [:already_attached])
            end

            # Ni nom ni téléphone : l'adresse suffit à désigner l'agent, même après sa suppression. Les codes
            # dans l'ordre de la demande, que garde le rattachement construit.
            def metadata
              organization_link = membership.organization_link
              context.origin.merge(
                email: agent.email, siret: organization_link.siret, insee_code: organization_link.insee_code,
                role: membership.role, data_stream_codes: membership.data_stream_codes
              ).merge({source_info: context.source_info}.compact)
            end
          end
        end
      end
    end
  end
end
