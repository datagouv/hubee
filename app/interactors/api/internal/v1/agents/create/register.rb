# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction, le lien
          # d'organisation compris. Les vérifications ont précédé : seuls les refus nés d'un appel simultané
          # sont rendus, toute autre invalidité lève.
          #
          # Pas d'étape partagée avec le portail : les invariants (verrou de l'agent, un rattachement par SIRET,
          # agent unique par adresse même sous concurrence, membre habilité) vivent dans Membership. Ce qui reste
          # diffère d'une plateforme à l'autre : l'origine et les champs des traces (`send_invitation` demandé
          # par l'appelant, `source_info`), et le vocabulaire de l'échec (des `refusals` de l'API, des erreurs
          # sur le formulaire au portail).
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

            # L'identité n'est posée que sur un agent nouveau : celle d'un agent connu, rafraîchie par ProConnect
            # à la connexion, n'est jamais corrigée par l'enregistrement.
            def build_membership
              built = Membership.new(
                email: form.email, organization_link:, role: form.role, data_stream_codes: form.data_stream_codes,
                job_title: form.job_title, phone_number: form.phone_number, mobile_phone_number: form.mobile_phone_number
              )
              built.agent.assign_attributes(first_name: form.first_name, last_name: form.last_name, civility: form.civility) if built.agent.new_record?
              built
            end

            # Deux premiers agents d'une organisation enregistrés ensemble créent chacun le lien. Si le premier
            # n'a pas commité, l'index arrête le second : `find_or_create_by!` crée dans un point de sauvegarde
            # et relit alors la ligne lui-même. S'il a commité depuis la recherche, c'est la validation
            # d'unicité qui le voit : le lien est relu ici. Pas de `create_or_find_by!` : cette validation
            # passerait avant l'INSERT et lèverait.
            def organization_link
              OrganizationLink.find_or_create_by!(link_identity)
            rescue ActiveRecord::RecordInvalid => e
              raise unless e.record.errors.of_kind?(:siret, :taken)

              OrganizationLink.find_by!(link_identity)
            end

            def link_identity = {siret: form.siret, insee_code: form.insee_code}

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
              organization_link = membership.organization_link
              trace_origin.merge(
                email: agent.email, siret: organization_link.siret, insee_code: organization_link.insee_code,
                role: membership.role, data_stream_codes: membership.data_stream_codes
              ).merge({source_info: form.source_info}.compact)
            end
          end
        end
      end
    end
  end
end
