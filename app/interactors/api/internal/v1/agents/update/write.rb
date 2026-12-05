# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction.
          #
          # L'agent puis ses rattachements sont verrouillés, dans l'ordre de tout écrivain (cf. Membership),
          # et la demande est rejugée sur l'état verrouillé : un autre appel a pu retirer, modifier ou ajouter un
          # rattachement depuis la validation. Les codes de flux déjà détenus alors ne sont pas revérifiés : ils
          # l'ont été à leur attribution.
          class Write
            include Interactor
            include TraceOrigin

            def call
              ActiveRecord::Base.transaction do
                form = locked_form
                context.fail!(form:) unless form.valid?

                apply(form)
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
              form.removals.each { remove(form.agent, it) }
              form.updates.each { modify(form.agent, it) }
              form.creations.each { create_membership(form.agent, it) }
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
            def remove(agent, removal)
              membership = removal.membership
              access = {role: membership.role, data_stream_codes: membership.data_stream_codes.sort}
              membership.destroy!
              trace_membership(agent, membership, "membership.deleted", **access)
            end

            # Les codes ajoutés avant le rôle, les retirés après : l'enregistrement du rôle valide qu'un membre a
            # une habilitation (Membership#member_habilitated), et un administrateur local sans habilitation
            # devenu membre n'en aurait encore aucune.
            def modify(agent, update)
              changes = update.changes
              return if changes.empty?

              membership = update.membership
              codes_before, codes_after = changes.fetch(:data_stream_codes, [[], []])
              add_data_stream_codes(membership, codes_after - codes_before)
              membership.update!(update.final_state.except(:data_stream_codes))
              remove_data_stream_codes(membership, codes_before - codes_after)
              trace_membership(agent, membership, "membership.updated",
                before: changes.transform_values(&:first), after: changes.transform_values(&:last))
            end

            # Créés par l'association : la validation du rôle lit aussitôt les codes ajoutés.
            def add_data_stream_codes(membership, codes)
              codes.each { membership.data_stream_accesses.create!(data_stream_code: it) }
            end

            def remove_data_stream_codes(membership, codes)
              membership.data_stream_accesses.where(data_stream_code: codes).delete_all if codes.any?
            end

            # Pas de filet sur les index uniques : sous le verrou de l'agent, que tout écrivain prend en premier,
            # le rejugement a vu tout rattachement présent. Une collision trahirait un invariant cassé : elle
            # remonte en 500 plutôt que d'être masquée en refus.
            def create_membership(agent, creation)
              state = creation.final_state
              organization_link = find_or_create_organization_link(creation)
              membership = Membership.create!(agent:, organization_link:, **state)
              # La trace de l'enregistrement : les codes dans l'ordre de la demande, ni fonction ni téléphone.
              trace_membership(agent, membership, "membership.created", role: state[:role], data_stream_codes: creation.data_stream_codes)
            end

            # Deux premiers agents d'une organisation rattachés en parallèle créent le même lien.
            def find_or_create_organization_link(creation)
              OrganizationLink.insert({siret: creation.siret, insee_code: creation.insee_code}, unique_by: %i[siret insee_code])
              OrganizationLink.find_by!(siret: creation.siret, insee_code: creation.insee_code)
            end

            # L'adresse et l'organisation désignent l'objet, même après la suppression de l'agent. La suite
            # dépend de l'action (cf. docs/DATABASE.md) : l'état à plat pour une création ou un retrait,
            # l'avant et l'après des seuls champs changés pour une modification.
            def trace_membership(agent, membership, event_type, **content)
              link = membership.organization_link
              trace(membership, event_type, email: agent.email, siret: link.siret, insee_code: link.insee_code, **content)
            end

            def trace(eventable, event_type, **fields)
              Event.create!(eventable:, event_type:, metadata: {**trace_origin, **fields})
            end
          end
        end
      end
    end
  end
end
