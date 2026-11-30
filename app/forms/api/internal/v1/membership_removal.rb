# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de `memberships` avec l'`id` d'un rattachement de l'agent et `"_destroy": true` : son
      # retrait. Le reste de l'élément est ignoré, il ne décrit plus rien. Aucune règle d'état n'est jugée :
      # un rattachement qui n'en tient plus une (un membre sans code) doit pouvoir être retiré.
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
