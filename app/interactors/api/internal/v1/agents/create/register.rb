# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction, le lien
          # d'organisation compris. Les vérifications ont précédé : seuls les refus nés d'un appel simultané
          # sont rendus, toute autre invalidité lève. Les invariants vivent dans Membership.
          class Register
            include Interactor
            include TraceOrigin

            # L'agent a été supprimé pendant l'ajout (avant son verrou, ou avant sa relecture après une collision
            # d'adresse). `RecordNotFound` se rendrait en 404 : la route n'existe pas, dirait-on, alors que
            # l'appel est rejouable (l'agent sera créé). Une erreur serveur le dit.
            AgentVanished = Class.new(StandardError)

            REFUSALS = {already_attached: [:agent_id, :taken], siret_already_attached: [:organization_link, :siret_already_attached]}.freeze

            def call
              ActiveRecord::Base.transaction do
                context.membership = build_membership
                save_membership
                context.agent_created = agent.previously_new_record?
                Event.create!(eventable: agent, event_type: "agent.created", metadata: metadata.merge(send_invitation: form.send_invitation)) if context.agent_created
                Event.create!(eventable: membership, event_type: "membership.created", metadata:)
              end
            end

            private

            def form = context.form

            def membership = context.membership

            def agent = membership.agent

            # Le rattachement que le form a construit et jugé. Une organisation sans lien n'en a qu'un, même
            # rattachée à deux agents en même temps.
            def build_membership
              built = form.membership
              link = built.organization_link
              built.organization_link = OrganizationLinks.find_or_create!(siret: link.siret, insee_code: link.insee_code) if link.new_record?
              built
            end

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
            rescue ActiveRecord::RecordNotFound
              raise AgentVanished, "l'agent a été supprimé avant son rattachement"
            end

            # Ni nom ni téléphone : l'adresse suffit à désigner l'agent, même après sa suppression. Les codes
            # dans l'ordre de la demande, que garde le rattachement construit.
            def metadata
              trace_origin.merge(**membership.event_subject, role: membership.role, data_stream_codes: membership.data_stream_codes)
                .merge({source_info: form.source_info}.compact)
            end
          end
        end
      end
    end
  end
end
