# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          # Le modèle voit une adresse prise par un autre agent : le contrat la rend en 409, par un refus.
          class ValidatePayload
            include Interactor

            def call
              context.form.validate
              context.refusals = [:email_taken] if context.form.email_taken?
            end
          end
        end
      end
    end
  end
end
