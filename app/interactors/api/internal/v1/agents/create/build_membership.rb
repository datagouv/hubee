# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Le rattachement demandé, tel que l'écriture partagée l'enregistre, et les clés de trace propres à
          # l'API. L'identité n'est posée que sur un agent nouveau : celle d'un agent connu, rafraîchie par
          # ProConnect à la connexion, n'est jamais corrigée par l'enregistrement.
          class BuildMembership
            include Interactor

            def call
              context.membership = Membership.new(
                agent:, organization_link:, role: form.role, data_stream_codes: form.data_stream_codes,
                job_title: form.job_title, phone_number: form.phone_number, mobile_phone_number: form.mobile_phone_number
              )
              context.send_invitation = form.send_invitation
              context.source_info = form.source_info
            end

            private

            def form = context.form

            def agent
              Agent.find_or_initialize_by(email: form.email) do |agent|
                agent.assign_attributes(first_name: form.first_name, last_name: form.last_name, civility: form.civility)
              end
            end

            def organization_link = OrganizationLink.find_or_initialize_by(siret: form.siret, insee_code: form.insee_code)
          end
        end
      end
    end
  end
end
