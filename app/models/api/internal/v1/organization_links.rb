# frozen_string_literal: true

module API
  module Internal
    module V1
      # Le lien d'une organisation, créé au rattachement de son premier agent, par l'enregistrement comme par la
      # modification d'un agent.
      module OrganizationLinks
        # Deux premiers agents d'une organisation rattachés ensemble créent chacun le lien. Si le premier n'a pas
        # commité, l'index arrête le second : `find_or_create_by!` crée dans un point de sauvegarde et relit
        # alors la ligne lui-même. S'il a commité depuis la recherche, c'est la validation d'unicité qui le voit :
        # le lien est relu ici. Pas de `create_or_find_by!` : cette validation passerait avant l'INSERT et lèverait.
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
