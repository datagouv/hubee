# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Pose l'origine que l'écriture partagée met en tête de ses traces.
          class ResolveOrigin
            include Interactor
            include TraceOrigin

            def call
              context.origin = trace_origin
            end
          end
        end
      end
    end
  end
end
