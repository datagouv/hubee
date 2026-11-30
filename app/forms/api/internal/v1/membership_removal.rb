# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de la liste `memberships` avec `id` et `_destroy: true` : le retrait du rattachement
      # qu'il désigne. Le reste de l'élément est ignoré : il ne décrit plus rien. Aucune règle d'état n'est
      # jugée : un rattachement qui ne tient plus une règle (un membre sans code) doit pouvoir être retiré.
      class MembershipRemoval
        include ActiveModel::Validations

        attr_reader :membership

        def initialize(membership)
          @membership = membership
        end
      end
    end
  end
end
