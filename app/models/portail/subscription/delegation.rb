# frozen_string_literal: true

module Portail
  class Subscription
    # L'éditeur qui se connecte à l'API pour l'organisation. Son nom vient du référentiel des
    # organisations et peut manquer : le couple seul l'identifie alors.
    Delegation = Data.define(:editor_siret, :editor_insee_code, :editor_name) do
      def internal_solution?
        editor_siret == Editor::INTERNAL_SOLUTION_SIRET && editor_insee_code == Editor::INTERNAL_SOLUTION_INSEE_CODE
      end
    end
  end
end
