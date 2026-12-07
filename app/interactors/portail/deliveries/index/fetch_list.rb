# frozen_string_literal: true

module Portail
  module Deliveries
    class Index
      class FetchList
        include Interactor

        PER_PAGE = 25

        def call
          # Un filtre vide vaudrait toute l'organisation en aval ; vérifié ici aussi, l'étape
          # doit rester réutilisable seule.
          context.fail!(error: :no_habilitation) if Access::DataStreamPerimeter.none?(context.membership)

          # Avant l'appel : l'amont sert cet état, et la policy viderait la page en silence.
          context.fail!(error: :invalid_request) unless Access::StatePerimeter.covers?(criteria.state)

          # Avant l'appel : l'amont la refuserait sous un motif générique, que l'agent ne saurait corriger.
          context.fail!(error: :inverted_period) if criteria.inverted_period?

          context.list = fetch
        end

        private

        def criteria = context.criteria

        # La requête est bornée par le filtre résolu à l'étape précédente ; ce que l'amont
        # renvoie est ensuite borné par la policy, qui ne lui fait pas confiance.
        def fetch
          link = context.membership.organization_link
          HubAPI::Deliveries.list(
            siret: link.siret, insee_code: link.insee_code, state: criteria.state,
            data_stream_codes: context.requested_data_streams, number: criteria.number,
            transmitted_from: criteria.transmitted_from, transmitted_to: criteria.transmitted_to,
            sort: criteria.sort, direction: criteria.direction,
            page: context.page, per_page: PER_PAGE
          )
        rescue HubAPI::InvalidRequest => e
          # `inspect` : le message amont cite le paramètre refusé, qui vient de l'URL.
          Rails.logger.info("Filtre de télédossiers refusé — #{e.message.inspect}")
          context.fail!(error: :invalid_request)
        rescue HubAPI::Error => e
          # L'incident est déjà signalé par Portail::HubAPI, qui a traduit la panne : il ne
          # reste qu'à la journaliser et à échouer.
          Rails.logger.error("Télédossiers indisponibles — #{e.class} : #{e.message}")
          context.fail!(error: :unavailable)
        end
      end
    end
  end
end
