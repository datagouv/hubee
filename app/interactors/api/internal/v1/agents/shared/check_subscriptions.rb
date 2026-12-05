# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        module Shared
          # Une habilitation ne porte que sur un flux auquel l'organisation est abonnée : un code accordé hors de ses
          # abonnements est refusé (`not_subscribed`), code inconnu du référentiel des flux compris. Les rattachements
          # demandés sont des objets du form, pas des Membership : le form lui-même à la création, chaque rattachement
          # créé ou modifié à la mise à jour. En modification, seuls les codes ajoutés sont vérifiés : une habilitation
          # déjà détenue sur un abonnement terminé ne bloque pas la correction d'un autre champ.
          class CheckSubscriptions
            include Interactor

            # Les refus s'accumulent sans interrompre l'organizer : EnsureNoRefusal, ensuite, fait échouer la demande.
            def call
              # Sans réponse du référentiel des organisations, une organisation peut être inconnue : abonnée à rien,
              # elle recevrait un `not_subscribed` trompeur au lieu de la 503.
              return if context.unavailable

              memberships = context.form.requested_memberships
              checkable_memberships = memberships.select { checkable?(it) }
              checkable_memberships.each { refuse_unsubscribed(it) }
            rescue HubAPI::Unavailable => e
              # Les rattachements restants ne sont pas jugés : la 503 l'emporte, la demande sera rejouée en entier.
              Rails.logger.error("Référentiel des abonnements indisponible — #{e.message}")
              context.unavailable = true
            end

            private

            # Rien à lire pour une organisation mal formée ou refusée, dont le motif suffit, ni pour un rattachement
            # qui n'ajoute aucun flux (administrateur local sans habilitation, modification sans nouveau code).
            def checkable?(membership)
              membership.valid_on?(:siret, :insee_code) &&
                !memberships_with_unknown_organization.include?(membership) &&
                membership.data_stream_codes_to_verify.any?
            end

            # Un refus par code : le motif cite chacun, l'appelant les corrige tous d'un coup.
            def refuse_unsubscribed(membership)
              unsubscribed_codes = membership.data_stream_codes_to_verify - subscribed_codes(membership)
              unsubscribed_codes.each { refuse(:not_subscribed, code: it, on: membership) }
            end

            # Mémorisés par organisation : plusieurs rattachements sur la même organisation ne coûtent qu'une lecture.
            def subscribed_codes(membership)
              @subscribed_codes ||= {}
              @subscribed_codes[[membership.siret, membership.insee_code]] ||=
                HubAPI::Subscriptions.data_stream_codes(siret: membership.siret, insee_code: membership.insee_code)
            end

            # `on:` désigne le rattachement : le contrôleur range le motif sous sa position dans la requête.
            def refuse(reason, **options) = (context.refusals ||= []) << [reason, options]

            # Les rattachements dont CheckOrganizations, juste avant, a refusé l'organisation : chaque refus désigne
            # le sien par `on:`.
            def memberships_with_unknown_organization
              @memberships_with_unknown_organization ||= Array(context.refusals).filter_map do |reason, options|
                options[:on] if reason == :unknown_organization
              end
            end
          end
        end
      end
    end
  end
end
