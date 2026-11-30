# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de `memberships` qu'on ne peut lire ni comme une création, ni comme une modification, ni
      # comme un retrait : pas un objet, un `_destroy` qui n'est pas un booléen, un `id` nul, mal typé,
      # inconnu ou déjà cité. Il garde sa place dans la liste et porte son seul motif ; ce que l'élément
      # demande par ailleurs n'est pas jugé.
      class MembershipRejection
        include ActiveModel::Validations

        validate :rejected

        def initialize(element, attribute, reason, **options)
          @element = element
          @attribute = attribute
          @reason = reason
          @options = options
        end

        # La valeur reçue, que les messages citent.
        def read_attribute_for_validation(attribute) = @element.is_a?(Hash) ? @element[attribute.to_s] : nil

        private

        # Posé à la validation et non à la construction : la validation efface d'abord les motifs.
        def rejected
          errors.add(@attribute, @reason, **@options)
        end
      end
    end
  end
end
