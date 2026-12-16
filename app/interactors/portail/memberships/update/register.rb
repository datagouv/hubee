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
            lock_agent
            before = stored_state
            keep_a_local_administrator unless membership.local_administrator? && membership.active?
            reapply_data_stream_codes if data_stream_codes_changed?
            membership.save!
            close_sessions if membership.saved_change_to_active?(from: true, to: false)
            trace(before)
          end
        end

        private

        def membership = context.membership

        # Le verrou de l'API et de l'ajout, pris avant tout autre comme eux : une écriture sur l'agent attend
        # l'autre, et ce qui suit se lit après elle.
        def lock_agent = Agent.lock.select(:id).find(membership.agent_id)

        # En base : le rattachement en mémoire a été lu avant le verrou.
        def stored_state = Update.traced_state(Membership.includes(:data_stream_accesses).find(membership.id))

        # Sans attendre sa requête suivante : réactivé avant, il retrouverait sa session.
        def close_sessions = ProviderSession.where(membership_id: membership.id).delete_all

        # Pas de validation du modèle : des organisations sans administrateur local existent déjà. Jugé sous
        # verrou et non sur l'état lu en début de requête : deux administrateurs qui se rétrogradent l'un l'autre
        # sont sérialisés. Dans l'ordre des identifiants, pour que deux verrous ne s'attendent pas l'un l'autre.
        def keep_a_local_administrator
          active_local_administrators = Membership.local_administrator
            .where(organization_link_id: membership.organization_link_id, active: true).order(:id).lock.ids
          context.fail!(error: :last_local_administrator) if active_local_administrators == [membership.id]
        end

        def data_stream_codes_changed?
          membership.data_stream_accesses.any? { it.new_record? || it.marked_for_destruction? }
        end

        # Un envoi simultané a pu changer les mêmes flux : l'écart calculé sur l'état lu heurterait l'index ou la
        # validation d'unicité. Les habilitations sont relues sous le verrou de l'agent : le dernier envoi
        # l'emporte.
        def reapply_data_stream_codes
          wanted = membership.data_stream_codes
          membership.data_stream_accesses.reload
          membership.data_stream_codes = wanted
        end

        def trace(before)
          after = stored_state
          changed = after.keys.reject { before[it] == after[it] }
          return if changed.empty?

          Event.create!(eventable: membership, event_type: "membership.updated", metadata: {
            **context.origin, **membership.event_subject,
            before: before.slice(*changed), after: after.slice(*changed)
          })
        end
      end
    end
  end
end
