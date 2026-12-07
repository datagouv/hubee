# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction.
          #
          # L'agent est verrouillé, comme par tout écrivain de ses rattachements (cf. Membership), et la demande
          # est rejugée sur l'état verrouillé : un autre appel a pu retirer, modifier ou ajouter un rattachement
          # depuis la validation. `agent.save!` écrit le tout, retraits d'abord : un changement d'organisation
          # sous le même SIRET libère le SIRET avant de le reprendre.
          class Write
            include Interactor
            include TraceOrigin

            # Les champs d'un rattachement que trace une modification, ses codes de flux en plus.
            TRACED_MEMBERSHIP_FIELDS = %w[role job_title phone_number mobile_phone_number active].freeze

            def call
              ActiveRecord::Base.transaction do
                form = locked_form
                refuse(form) unless form.valid?
                refuse_codes_added_meanwhile(form)
                link_new_organizations(form.agent)
                traces = pending_traces(form)
                save(form)
                traces.each(&:call)
              end
              context.agent = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(context.form.agent.id)
            end

            private

            def locked_form
              agent = Agent.lock.includes(memberships: %i[organization_link data_stream_accesses]).find(context.form.agent.id)
              AgentUpdateForm.new(agent:, payload: context.form.payload)
            end

            def refuse(form)
              context.fail!(form:, refusals: form.email_taken? ? [:email_taken] : [])
            end

            # Les codes ajoutés ont été confrontés aux abonnements avant le verrou. Un code alors détenu, retiré
            # depuis par un autre appel, est devenu un ajout que personne n'a vérifié : la demande est à rejouer.
            def refuse_codes_added_meanwhile(form)
              verified = context.form.codes_to_verify
              refusals = form.codes_to_verify.filter_map do |position, codes|
                next if (codes - verified.fetch(position, [])).empty?

                [:changed_meanwhile, {on: form.requested_membership_at(position)}]
              end
              context.fail!(form:, refusals:) if refusals.any?
            end

            # Une organisation sans lien n'en a qu'un, même rattachée à deux agents en même temps.
            def link_new_organizations(agent)
              agent.memberships.select { it.new_record? && it.organization_link.new_record? }.each do |membership|
                link = membership.organization_link
                membership.organization_link = OrganizationLinks.find_or_create!(siret: link.siret, insee_code: link.insee_code)
              end
            end

            # L'état d'avant se lit avant l'écriture, les traces s'écrivent après : l'identité, puis les retraits,
            # les modifications et les créations. Un rattachement que la demande ne cite pas n'a rien à tracer.
            def pending_traces(form)
              requested = form.agent.memberships.target.filter_map { form.requested_membership_of(it) }
              [
                identity_trace(form.agent),
                *requested.select(&:removal?).map { removal_trace(it) },
                *requested.select { it.membership.persisted? && !it.removal? }.map { modification_trace(it) },
                *requested.reject { it.membership.persisted? }.map { creation_trace(it.membership) }
              ].compact
            end

            def identity_trace(agent)
              changes = agent.changes_to_save.slice("email", "civility")
              return if changes.empty?

              -> { trace(agent, "agent.updated", email: agent.email, **before_after(changes)) }
            end

            # Les habilitations et les sessions ouvertes sur ce rattachement suivent, par la base. La trace dit
            # l'accès retiré, lu avant la suppression. Elle désigne le rattachement relu avant l'écriture : celui
            # de l'agent reste marqué pour destruction (`becomes` en garde la marque), et la validation de la
            # trace le tiendrait pour absent.
            def removal_trace(requested)
              membership = requested.membership
              access = {role: membership.attribute_in_database(:role), data_stream_codes: requested.data_stream_codes_before.sort}
              removed = Membership.find(membership.id)
              -> { trace_membership(removed, "membership.deleted", **access) }
            end

            def modification_trace(requested)
              membership = requested.membership
              changes = membership.changes_to_save.slice(*TRACED_MEMBERSHIP_FIELDS)
              codes = [requested.data_stream_codes_before.sort, membership.data_stream_codes.sort]
              changes["data_stream_codes"] = codes unless codes.first == codes.last
              return if changes.empty?

              -> { trace_membership(membership, "membership.updated", **before_after(changes)) }
            end

            # La trace de l'enregistrement : les codes dans l'ordre de la demande, ni fonction ni téléphone.
            def creation_trace(membership)
              -> { trace_membership(membership, "membership.created", role: membership.role, data_stream_codes: membership.data_stream_codes) }
            end

            def before_after(changes) = {before: changes.transform_values(&:first), after: changes.transform_values(&:last)}

            # Sous le verrou de l'agent, le rejugement a vu tout rattachement présent : une collision sur
            # l'index des rattachements trahirait un invariant cassé, et remonte en 500. Seule l'adresse peut
            # être prise par un appel simultané non encore commité, que l'index seul voit.
            def save(form)
              form.agent.save!
            rescue ActiveRecord::RecordNotUnique => e
              raise unless e.message.include?("index_agents_on_email")

              context.fail!(form:, refusals: [:email_taken])
            end

            # L'adresse et l'organisation désignent l'objet, même après la suppression de l'agent. La suite
            # dépend de l'action (cf. docs/DATABASE.md) : l'état à plat pour une création ou un retrait,
            # l'avant et l'après des seuls champs changés pour une modification.
            def trace_membership(membership, event_type, **content)
              trace(membership, event_type, **membership.event_subject, **content)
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
