# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          class ValidatePayload
            include Interactor

            def call
              context.form.validate
            end
          end
        end
      end
    end
  end
end
