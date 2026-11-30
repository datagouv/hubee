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
                form = locked_form
                context.fail!(form:) unless form.valid?

                apply(form)
              end
              context.agent = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(context.form.agent.id)
            rescue ActiveRecord::RecordNotUnique
              context.fail!(refusals: [:email_taken])
            rescue ActiveRecord::RecordInvalid => e
              raise unless e.record.is_a?(Agent) && e.record.errors.of_kind?(:email, :taken)

              context.fail!(refusals: [:email_taken])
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

              form.agent.update!(email: form.email, civility: form.civility)
              trace(form.agent, "agent.updated", email: form.agent.email,
                before: changes.transform_values(&:first), after: changes.transform_values(&:last))
            end

            # Les habilitations et les sessions ouvertes sur ce rattachement suivent, par la base.
            def remove(agent, entry)
              membership = entry.membership
              before = MembershipEntryForm.state_of(membership)
              membership.destroy!
              trace_membership(agent, membership, "membership.deleted", before:, after: nil)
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
              membership = Membership.create!(agent:, organization_link: find_or_create_organization_link(entry),
                **state.except(:data_stream_codes))
              state[:data_stream_codes].each { membership.data_stream_accesses.create!(data_stream_code: it) }
              trace_membership(agent, membership, "membership.created", before: nil, after: state)
            end

            # Deux premiers agents d'une organisation rattachés en parallèle créent le même lien.
            def find_or_create_organization_link(entry)
              OrganizationLink.insert({siret: entry.siret, insee_code: entry.insee_code}, unique_by: %i[siret insee_code])
              OrganizationLink.find_by!(siret: entry.siret, insee_code: entry.insee_code)
            end

            # L'adresse et l'organisation désignent l'objet, même après la suppression de l'agent.
            def trace_membership(agent, membership, event_type, before:, after:)
              link = membership.organization_link
              trace(membership, event_type, email: agent.email, siret: link.siret, insee_code: link.insee_code,
                before:, after:)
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
