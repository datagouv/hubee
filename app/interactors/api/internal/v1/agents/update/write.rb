# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction.
          #
          # L'agent puis ses rattachements sont verrouillés, dans l'ordre de tout écrivain (cf. Create::Register),
          # et la demande est rejugée sur l'état verrouillé : un autre appel a pu retirer, modifier ou ajouter un
          # rattachement depuis la validation. Les codes de flux déjà détenus alors ne sont pas revérifiés : ils
          # l'ont été à leur attribution.
          class Write
            include Interactor

            def call
              ActiveRecord::Base.transaction do
                @form = locked_form
                context.fail!(form: @form) unless @form.valid?

                apply(@form)
              end
              context.agent = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(context.form.agent.id)
            end

            private

            def locked_form
              agent = Agent.lock.find(context.form.agent.id)
              memberships = agent.memberships.includes(:organization_link, :data_stream_accesses).order(:id).lock.to_a
              AgentUpdateForm.new(agent:, memberships:, payload: context.form.payload)
            end

            # Les retraits avant les créations : un changement d'organisation sous le même SIRET libère
            # le SIRET avant de le reprendre.
            def apply(form)
              update_identity(form)
              form.entries.select(&:removal?).each { remove(form.agent, it) }
              form.entries.select(&:modification?).each { modify(form.agent, it) }
              form.entries.select(&:creation?).each { create_membership(form.agent, it) }
            end

            def update_identity(form)
              changes = form.identity_changes
              return if changes.empty?

              write_identity(form)
              trace(form.agent, "agent.updated", email: form.agent.email,
                before: changes.transform_values(&:first), after: changes.transform_values(&:last))
            end

            # Un appel simultané a pris l'adresse depuis CheckEmailAvailability : la validation d'unicité
            # d'Agent la voit le plus souvent, l'index unique sinon.
            def write_identity(form)
              form.agent.update!(email: form.email, civility: form.civility)
            rescue ActiveRecord::RecordNotUnique
              context.fail!(refusals: [:email_taken])
            rescue ActiveRecord::RecordInvalid => e
              raise unless e.record.errors.of_kind?(:email, :taken)

              context.fail!(refusals: [:email_taken])
            end

            # Les habilitations et les sessions ouvertes sur ce rattachement suivent, par la base. La trace dit
            # l'accès retiré, lu avant la suppression.
            def remove(agent, entry)
              membership = entry.membership
              access = {role: membership.role, data_stream_codes: membership.data_stream_codes.sort}
              membership.destroy!
              trace_membership(agent, membership, "membership.deleted", **access)
            end

            def modify(agent, entry)
              changes = entry.changes
              return if changes.empty?

              membership = entry.membership
              membership.update!(entry.final_state.except(:data_stream_codes))
              replace_data_stream_codes(membership, changes[:data_stream_codes]) if changes.key?(:data_stream_codes)
              trace_membership(agent, membership, "membership.updated",
                before: changes.transform_values(&:first), after: changes.transform_values(&:last))
            end

            def replace_data_stream_codes(membership, (before, after))
              membership.data_stream_accesses.where(data_stream_code: before - after).delete_all
              (after - before).each { membership.data_stream_accesses.create!(data_stream_code: it) }
            end

            def create_membership(agent, entry)
              state = entry.final_state
              membership = attach(agent, entry, state)
              state[:data_stream_codes].each { membership.data_stream_accesses.create!(data_stream_code: it) }
              # La trace de l'enregistrement : les codes dans l'ordre de la demande, ni fonction ni téléphone.
              trace_membership(agent, membership, "membership.created", role: state[:role], data_stream_codes: entry.data_stream_codes)
            end

            # Sous le verrou de l'agent, le rejugement a déjà vu toute organisation présente : ce filet garde une
            # 422 sur la ligne, si le verrou disparaît un jour, plutôt qu'une 500.
            def attach(agent, entry, state)
              Membership.create!(agent:, organization_link: find_or_create_organization_link(entry), **state.except(:data_stream_codes))
            rescue ActiveRecord::RecordNotUnique
              refuse_line(entry, :organization_already_attached)
            rescue ActiveRecord::RecordInvalid => e
              if e.record.errors.of_kind?(:organization_link, :siret_already_attached)
                refuse_line(entry, :siret_already_attached)
              elsif e.record.errors.of_kind?(:agent_id, :taken)
                refuse_line(entry, :organization_already_attached)
              else
                raise
              end
            end

            def refuse_line(entry, reason)
              entry.errors.add(:siret, reason)
              context.fail!(form: @form)
            end

            # Deux premiers agents d'une organisation rattachés en parallèle créent le même lien.
            def find_or_create_organization_link(entry)
              OrganizationLink.insert({siret: entry.siret, insee_code: entry.insee_code}, unique_by: %i[siret insee_code])
              OrganizationLink.find_by!(siret: entry.siret, insee_code: entry.insee_code)
            end

            # L'adresse et l'organisation désignent l'objet, même après la suppression de l'agent. La suite
            # dépend de l'action (cf. docs/DATABASE.md) : l'état à plat pour une création ou un retrait,
            # l'avant et l'après des seuls champs changés pour une modification.
            def trace_membership(agent, membership, event_type, **content)
              link = membership.organization_link
              trace(membership, event_type, email: agent.email, siret: link.siret, insee_code: link.insee_code, **content)
            end

            def trace(eventable, event_type, **fields)
              Event.create!(eventable:, event_type:, metadata: {
                api_client: context.api_client.name,
                api_client_uid: context.api_client.uid,
                request_id: context.request_id,
                declared_actor: context.declared_actor,
                **fields
              })
            end
          end
        end
      end
    end
  end
end
