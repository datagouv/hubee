# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          class EnsureNoRefusal
            include Interactor

            def call
              context.fail! if context.form.rejected? || context.refusals.present? || context.unavailable
            end
          end
        end
      end
    end
  end
end
