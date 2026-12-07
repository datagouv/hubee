# frozen_string_literal: true

module API
  module Internal
    module V1
      # Le lien d'une organisation, créé au rattachement de son premier agent.
      module OrganizationLinks
        # Deux premiers agents d'une organisation rattachés ensemble créent chacun le lien. `find_or_create_by!`
        # relit lui-même après une collision d'index ; celle que voit la validation d'unicité (l'autre a commité
        # depuis la recherche) est relue ici. Pas de `create_or_find_by!` : la validation lèverait avant l'INSERT.
        def self.find_or_create!(siret:, insee_code:)
          OrganizationLink.find_or_create_by!(siret:, insee_code:)
        rescue ActiveRecord::RecordInvalid => e
          raise unless e.record.errors.of_kind?(:siret, :taken)

          OrganizationLink.find_by!(siret:, insee_code:)
        end
      end
    end
  end
end
