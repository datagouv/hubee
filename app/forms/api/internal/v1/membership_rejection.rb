# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de la liste `memberships` qui ne désigne rien d'examinable : pas un objet, ou un `id`
      # invalide, inconnu ou déjà cité. Il garde sa place dans la liste et porte son seul motif ; le reste
      # de l'élément n'est pas jugé.
      class MembershipRejection
        include ActiveModel::Validations

        # L'`id` reçu : ActiveModel doit le lire pour composer le message d'un motif sur `id`.
        attr_reader :id

        validate :rejected

        def initialize(attribute, reason, id: nil)
          @attribute = attribute
          @reason = reason
          @id = id
        end

        private

        # Posé à la validation et non à la construction : la validation efface d'abord les motifs.
        def rejected
          errors.add(@attribute, @reason)
        end
      end
    end
  end
end
