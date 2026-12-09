# frozen_string_literal: true

# La gem vit dans un groupe hors `default` : Bundler ne l'auto-requiert pas.
require "hub_api_v1"

module Portail
  module HubAPI
    # Les organisations éditrices actives du référentiel de hub-api, traduites en modèles du portail.
    module Editors
      EDITOR_TYPE = "EDT"
      # La gem sert le statut tel que le référentiel l'écrit, sans prédicat.
      ACTIVE_STATUS = "Actif"
      PAGE_SIZE = 100

      # Un éditeur s'ajoute rarement au référentiel, et jamais sans qu'on l'attende.
      CACHE_TTL = 15.minutes

      # La valeur est sérialisée : la clé porte la forme, le passé se met hors jeu tout seul.
      CACHE_NAMESPACE = "portail/editors/#{Portail::Editor.members.join("-")}"

      class << self
        def list(client: HubApiV1.client)
          records = []
          loop do
            page = HubApiV1::Organization.search({type: EDITOR_TYPE}, offset: records.size, per_page: PAGE_SIZE,
              client:)
            records.concat(page.records)
            break if page.records.size < PAGE_SIZE || records.size >= page.total
          end
          records.select { it.status == ACTIVE_STATUS }.map { editor_from(it) }
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # `nil` quand l'amont ne répond pas : chaque usage en décide.
        def fetch(fresh: false)
          Rails.cache.fetch(CACHE_NAMESPACE, expires_in: CACHE_TTL, force: fresh) { list }
        rescue HubAPI::Error => e
          Rails.logger.error("Éditeurs indisponibles — #{e.class} : #{e.message}")
          nil
        end

        private

        def editor_from(record)
          Portail::Editor.new(siret: record.siret, insee_code: record.branch_code, name: record.name)
        end
      end
    end
  end
end
