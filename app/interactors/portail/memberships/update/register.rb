# frozen_string_literal: true

module Portail
  module Memberships
    class Update
      # Une écriture sans sa trace n'a pas lieu : une seule transaction. Deux écritures simultanées sur le même
      # agent : la dernière l'emporte, les deux traces permettent de reconstituer.
      class Register
        include Interactor

        def call
          ActiveRecord::Base.transaction do
            keep_a_local_administrator unless membership.local_administrator? && membership.active?
            reapply_data_stream_codes if data_stream_codes_changed?
            membership.save!
            close_sessions if membership.saved_change_to_active?(from: true, to: false)
            trace
          end
        end

        private

        def membership = context.membership

        # Sans attendre sa requête suivante : réactivé avant, il retrouverait sa session.
        def close_sessions = ProviderSession.where(membership_id: membership.id).delete_all

        # Pas de validation du modèle : des organisations sans administrateur local existent déjà. Jugé sur la
        # base sous verrou, pas sur l'état lu en début de requête, qu'une écriture simultanée a pu périmer : le
        # verrou sérialise deux administrateurs qui se rétrogradent l'un l'autre, le second relit l'écriture du
        # premier. Dans l'ordre des identifiants, pour que deux verrous ne s'attendent pas l'un l'autre.
        def keep_a_local_administrator
          active_local_administrators = Membership.local_administrator
            .where(organization_link_id: membership.organization_link_id, active: true).order(:id).lock.ids
          context.fail!(error: :last_local_administrator) if active_local_administrators == [membership.id]
        end

        def data_stream_codes_changed?
          membership.data_stream_accesses.any? { it.new_record? || it.marked_for_destruction? }
        end

        # Un envoi simultané a pu ajouter ou retirer les mêmes flux depuis la lecture : l'écart, calculé sur un
        # état périmé, heurterait l'index ou la validation d'unicité. Sous le verrou de l'agent, les habilitations
        # sont relues et la saisie s'y applique : le dernier envoi l'emporte. Verrou pris après celui des
        # administrateurs, dans l'ordre où l'écriture le prendrait de toute façon.
        def reapply_data_stream_codes
          wanted = membership.data_stream_codes
          Membership.lock.select(:id).find(membership.id)
          membership.data_stream_accesses.reload
          membership.data_stream_codes = wanted
        end

        def trace
          after = Update.traced_state(membership)
          changed = after.keys.reject { context.before[it] == after[it] }
          return if changed.empty?

          Event.create!(eventable: membership, event_type: "membership.updated", metadata: {
            **context.origin, **membership.event_subject,
            before: context.before.slice(*changed), after: after.slice(*changed)
          })
        end
      end
    end
  end
end
