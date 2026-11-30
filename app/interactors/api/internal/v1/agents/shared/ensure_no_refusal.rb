# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        module Shared
          class EnsureNoRefusal
            include Interactor

            # La demande tient quand le form n'a aucun motif à rendre, ceux de ses éléments compris : la même
            # règle que le controller pour choisir la 503.
            def call
              context.fail! if context.form.error_details.present? || context.refusals.present? || context.unavailable
            end
          end
        end
      end
    end
  end
end
