# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Le rattachement demandé, tel que Register l'enregistre, et les clés de trace propres à l'API.
          # L'identité n'est posée que sur un agent nouveau : celle d'un agent connu, rafraîchie par ProConnect
          # à la connexion, n'est jamais corrigée par l'enregistrement.
          class BuildMembership
            include Interactor

            def call
              membership = Membership.new(
                email: form.email, organization_link:, role: form.role, data_stream_codes: form.data_stream_codes,
                job_title: form.job_title, phone_number: form.phone_number, mobile_phone_number: form.mobile_phone_number
              )
              assign_identity(membership.agent) if membership.agent.new_record?
              context.membership = membership
              context.send_invitation = form.send_invitation
              context.source_info = form.source_info
            end

            private

            def form = context.form

            def assign_identity(agent)
              agent.assign_attributes(first_name: form.first_name, last_name: form.last_name, civility: form.civility)
            end

            # Le lien est une référence vers le référentiel : créé ici, hors de la transaction de Register, il
            # reste si l'enregistrement est refusé. Deux premiers agents d'une organisation enregistrés ensemble
            # le créent chacun. Si le premier n'a pas commité, l'index arrête le second : `find_or_create_by!`
            # crée dans un point de sauvegarde et relit alors la ligne lui-même. S'il a commité depuis la
            # recherche, c'est la validation d'unicité qui le voit : le lien est relu ici. Pas de
            # `create_or_find_by!` : cette validation passerait avant l'INSERT et lèverait.
            def organization_link
              OrganizationLink.find_or_create_by!(link_identity)
            rescue ActiveRecord::RecordInvalid => e
              raise unless e.record.errors.of_kind?(:siret, :taken)

              OrganizationLink.find_by!(link_identity)
            end

            def link_identity = {siret: form.siret, insee_code: form.insee_code}
          end
        end
      end
    end
  end
end
