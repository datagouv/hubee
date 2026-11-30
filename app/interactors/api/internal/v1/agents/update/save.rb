# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          # Une écriture sans sa trace n'a pas lieu : l'identité, les rattachements et leurs traces s'écrivent
          # dans une seule transaction, une trace par objet changé.
          class Save
            include Interactor
            include MembershipWrites
            include TraceMetadata

            def call
              ActiveRecord::Base.transaction do
                memberships = lock_agent_and_memberships
                rejudge(memberships)
                update_identity
                apply_membership_changes(form.membership_changes) if form.membership_changes
              end
            end

            private

            def form = context.form

            def agent = form.agent

            # L'agent, puis ses rattachements par id : l'ordre de tout écrivain, pour que deux appels ne
            # s'attendent pas l'un l'autre. Le verrou de l'agent fait aussi attendre un enregistrement qui le
            # rattacherait (Create::Register le prend) : aucun rattachement n'apparaît d'ici la fin. Les
            # rattachements sont relus avec leur organisation et leurs flux, tels que verrouillés.
            def lock_agent_and_memberships
              agent.lock!
              agent.memberships.order(:id).lock.includes(:organization_link, :data_stream_accesses).to_a
            end

            # L'état lu au début de la requête a pu changer (un rattachement retiré, un rôle ou des codes
            # modifiés), et la demande, valide contre lui, ne l'est peut-être plus. Le form garde le motif de
            # la 422. L'avant écrit dans les traces est celui de l'état verrouillé.
            def rejudge(memberships)
              form.membership_changes&.resolve(memberships)
              context.fail! if form.invalid?
            end

            # Les retraits passent avant les créations : un retrait libère son organisation, ce qui permet d'en
            # changer en un seul appel.
            def apply_membership_changes(membership_changes)
              membership_changes.removals.each { remove_membership(it.membership) }
              membership_changes.updates.each { update_membership(it) }
              membership_changes.creations.each { create_membership(it, membership_changes.position(it)) }
            end

            # L'adresse de la trace est la nouvelle après un changement : elle désigne l'agent même après sa
            # suppression. Les valeurs avant et après figurent sous `changes`, données personnelles comprises.
            def update_identity
              changes = form.changes
              return if changes.empty?

              write_identity(changes)
              Event.create!(eventable: agent, event_type: "agent.updated", metadata: {**actor_metadata, email: agent.email, changes:})
            end

            def write_identity(changes)
              agent.update!(changes.transform_values(&:last))
            rescue ActiveRecord::RecordNotUnique
              # Un appel simultané a pris l'adresse entre CheckEmailAvailability et l'écriture : l'index
              # unique la refuse.
              context.fail!(refusals: [:email_taken])
            rescue ActiveRecord::RecordInvalid => e
              # Le plus souvent, la validation d'unicité d'Agent voit cette adresse avant l'index.
              raise unless e.record.errors.of_kind?(:email, :taken)

              context.fail!(refusals: [:email_taken])
            end

            # Écrite avant la suppression : après elle, le rattachement n'est plus lisible. Les habilitations
            # et les sessions du rattachement partent par la cascade en base.
            def remove_membership(membership)
              metadata = {**actor_metadata, email: membership.agent.email, **membership_snapshot(membership)}
              Event.create!(eventable: membership, event_type: "membership.deleted", metadata:)
              membership.destroy!
            end

            def update_membership(update)
              changes = update.changes
              return if changes.empty?

              membership = update.membership
              membership.update!(changes.except(:data_stream_codes).transform_values(&:last))
              replace_habilitations(membership, *changes[:data_stream_codes]) if changes.key?(:data_stream_codes)
              metadata = {**actor_metadata, **membership_reference(membership), changes:}
              Event.create!(eventable: membership, event_type: "membership.updated", metadata:)
            end

            # Seul l'écart s'écrit : une habilitation gardée garde sa ligne.
            def replace_habilitations(membership, before, after)
              membership.data_stream_accesses.where(data_stream_code: before - after).delete_all
              (after - before).each { membership.data_stream_accesses.create!(data_stream_code: it) }
            end

            # La position est celle de l'élément dans la requête : un refus y est rangé.
            def create_membership(creation, position)
              organization_link = find_or_create_organization_link(siret: creation.siret, insee_code: creation.insee_code)
              membership = attach(creation, organization_link, position)
              creation.data_stream_codes.each { membership.data_stream_accesses.create!(data_stream_code: it) }
              # Les champs de la trace d'enregistrement : ni nom ni téléphone, les codes dans l'ordre de la demande.
              metadata = {**actor_metadata, **membership_reference(membership), role: membership.role, data_stream_codes: creation.data_stream_codes}
              Event.create!(eventable: membership, event_type: "membership.created", metadata:)
            end

            # Sous le verrou de l'agent, le rejugement a déjà vu toute organisation présente : le rescue est un
            # filet si le verrou disparaît un jour, pour qu'une course sur l'index unique ou la règle « un
            # rattachement par SIRET » ne soit pas une 500.
            def attach(creation, organization_link, position)
              Membership.create!(
                agent:, organization_link:, role: creation.role,
                job_title: creation.job_title, phone_number: creation.phone_number, mobile_phone_number: creation.mobile_phone_number
              )
            rescue ActiveRecord::RecordInvalid => e
              raise unless e.record.errors.of_kind?(:agent_id, :taken) || e.record.errors.of_kind?(:organization_link, :siret_already_attached)

              context.fail!(refusals: [[:already_in_list, {membership: position}]])
            rescue ActiveRecord::RecordNotUnique
              context.fail!(refusals: [[:already_in_list, {membership: position}]])
            end
          end
        end
      end
    end
  end
end
