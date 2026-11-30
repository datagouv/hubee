# frozen_string_literal: true

module API
  module Internal
    module V1
      # Une vérification ne porte que sur des champs valides : les autres ont déjà leur motif, et un champ
      # n'en reçoit qu'un. Les règles qui croisent plusieurs champs (MembershipRulesValidator, la
      # confirmation de tous les flux) et les étapes réseau lisent ce contrat sur le form.
      #
      # Il fait dépendre une règle de celles déclarées avant elle : chaque form déclare d'abord les contrôles
      # d'un seul champ (type, format), dont l'ordre est indifférent, puis les règles qui en croisent plusieurs.
      module FieldValidity
        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }
      end
    end
  end
end
