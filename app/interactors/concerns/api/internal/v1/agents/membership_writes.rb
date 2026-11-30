# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        # Ce que l'enregistrement et la modification d'un agent partagent pour le rattacher à une
        # organisation. Aucun refus ici : l'étape qui inclut ce concern garde les siens.
        module MembershipWrites
          extend ActiveSupport::Concern

          private

          # Deux premiers agents d'une organisation enregistrés en parallèle créent le même lien. Aucun code
          # ne supprime ni ne modifie un lien : contrairement à l'agent, il ne peut pas disparaître avant
          # d'être relu.
          def find_or_create_organization_link(siret:, insee_code:)
            OrganizationLink.insert({siret:, insee_code:}, unique_by: %i[siret insee_code])
            OrganizationLink.find_by!(siret:, insee_code:)
          end
        end
      end
    end
  end
end
