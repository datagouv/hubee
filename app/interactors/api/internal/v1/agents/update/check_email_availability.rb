# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          # L'adresse résout l'agent à sa connexion : deux agents ne la partagent jamais.
          class CheckEmailAvailability
            include Interactor

            def call
              return unless form.email_changed? && form.valid_on?(:email)

              context.refusals = [:email_taken] if Agent.where.not(id: form.agent.id).exists?(email: form.email)
            end

            private

            def form = context.form
          end
        end
      end
    end
  end
end
