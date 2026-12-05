# frozen_string_literal: true

module Portail
  module Memberships
    class Create
      # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction. ValidateMembership a
      # précédé : ne restent que les refus nés d'un ajout simultané, rendus comme les siens, en erreurs sur le
      # rattachement.
      #
      # Pas d'étape partagée avec l'API : les invariants (verrou de l'agent, un rattachement par SIRET, agent
      # unique par adresse même sous concurrence, membre habilité) vivent dans Membership. Ce qui reste diffère
      # d'une plateforme à l'autre : l'origine et les champs des traces (l'administrateur qui ajoute, une
      # invitation toujours envoyée), et le vocabulaire de l'échec (des erreurs sur le formulaire, là où l'API
      # rend des `refusals`).
      class Register
        include Interactor

        # L'agent a été supprimé pendant l'ajout (avant son verrou, ou avant sa relecture après une collision
        # d'adresse). `RecordNotFound` se rendrait en page introuvable après un envoi, alors que l'ajout est
        # rejouable (l'agent sera créé). Une erreur serveur le dit.
        AgentVanished = Class.new(StandardError)

        # Le portail invite toujours : la trace de l'agent créé le dit.
        def call
          ActiveRecord::Base.transaction do
            save_membership
            Event.create!(eventable: agent, event_type: "agent.created", metadata: metadata.merge(send_invitation: true)) if agent.previously_new_record?
            Event.create!(eventable: membership, event_type: "membership.created", metadata:)
          end
        end

        private

        def membership = context.membership

        def agent = membership.agent

        # Un ajout simultané a rattaché l'agent depuis la validation : le verrou du modèle le fait attendre,
        # puis la validation le voit et pose son erreur sur le rattachement, que le formulaire ré-affiche.
        # L'index est le filet si le verrou disparaît un jour : son refus prend le motif de la validation.
        def save_membership
          membership.save_with_agent!
        rescue ActiveRecord::RecordInvalid => e
          raise unless e.record == membership

          context.fail!
        rescue ActiveRecord::RecordNotUnique
          membership.errors.add(:agent_id, :taken)
          context.fail!
        rescue ActiveRecord::RecordNotFound
          raise AgentVanished, "l'agent a été supprimé avant son rattachement"
        end

        # L'adresse suffit à désigner l'agent, même après sa suppression ; l'administrateur qui ajoute vient de
        # l'origine.
        def metadata
          organization_link = membership.organization_link
          context.origin.merge(
            email: agent.email, siret: organization_link.siret, insee_code: organization_link.insee_code,
            role: membership.role, data_stream_codes: membership.data_stream_codes
          )
        end
      end
    end
  end
end
