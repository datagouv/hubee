# frozen_string_literal: true

module Portail
  module Memberships
    class Create
      # Tout se juge ici, et se montre en une fois ; l'écriture (Register) ne rencontre plus que les refus nés
      # d'un ajout simultané. Les abonnements ne sont pas une validation du modèle : ils vivent dans le
      # référentiel, que seul l'appelant sait lire.
      class ValidateMembership
        include Interactor

        # Les erreurs restent sur le rattachement, que le contrôleur ré-affiche.
        def call
          membership.validate
          relay_new_agent_email_errors
          unsubscribed_codes.each { membership.errors.add(:data_stream_codes, :not_subscribed, code: it) }
          membership.errors.add(:data_stream_codes, :required_when_restricted) if restricted_without_data_stream?
          context.fail! if membership.errors.any?
        end

        private

        def membership = context.membership

        # Le formulaire n'a qu'un champ d'adresse : ce que l'agent nouveau refuse de son adresse s'y affiche,
        # motif et message gardés (`import`). L'adresse d'un agent connu n'est pas rejugée, elle ne vient pas
        # de la saisie. Sauf l'adresse prise : l'agent est né entre la recherche et la validation, et
        # l'enregistrement (Membership#save_with_agent!) le relit pour le rattacher.
        def relay_new_agent_email_errors
          agent = membership.agent
          return unless agent&.new_record?

          agent.validate
          agent.errors.where(:email).reject { it.type == :taken }.each { membership.errors.import(it, attribute: :email) }
        end

        # Quoi que le navigateur ait posté, ou qu'un abonnement ait disparu depuis l'affichage : les cases ne
        # proposent que les flux abonnés hors API.
        def unsubscribed_codes = membership.data_stream_codes - context.subscriptions.grantable_data_stream_codes

        # « Seulement certains flux » sans case cochée : la liste vide donnerait tous les flux à l'administrateur
        # local, le contraire de son choix. Un membre n'a pas d'étendue, celle qu'il a laissée cochée ne compte pas.
        def restricted_without_data_stream?
          context.data_stream_scope == "some" && membership.local_administrator? && membership.data_stream_codes.empty?
        end
      end
    end
  end
end
