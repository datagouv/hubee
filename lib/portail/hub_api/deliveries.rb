# frozen_string_literal: true

# La gem vit dans un groupe hors `default` : Bundler ne l'auto-requiert pas.
require "hub_api_v1"

module Portail
  module HubAPI
    # Les télédossiers, traduits dans les deux sens : entrées vers les mots-clés de la gem,
    # sorties en modèles du portail, erreurs en erreurs de Portail::HubAPI.
    module Deliveries
      # La borne de l'amont, reprise ici pour que le champ de recherche ne nomme pas la gem.
      NUMBER_MAX_LENGTH = HubApiV1::V2::Delivery::MAX_NUMBER_LENGTH

      class << self
        # Un filtre de flux vide, la gem l'omet et l'amont sert toute l'organisation, flux reçus par
        # l'API compris : jamais envoyé, quel que soit l'appelant.
        def list(siret:, insee_code:, state:, data_stream_codes:, number:, transmitted_from:,
          transmitted_to:, sort:, direction:, page:, per_page:, client: HubApiV1.client)
          raise ArgumentError, "Filtre de flux vide : l'amont servirait toute l'organisation" if data_stream_codes.blank?

          list = HubApiV1::V2::Delivery.list(
            siret: siret,
            code_insee: insee_code,
            # String dans le portail, Symbol en amont : la conversion vit ici seulement.
            state: state.to_sym,
            data_stream_codes: data_stream_codes,
            number: number,
            transmitted_from: day_start(transmitted_from),
            transmitted_to: day_end(transmitted_to),
            sort: sort.to_sym,
            direction: direction.to_sym,
            offset: offset_for(page, per_page),
            per_page: per_page,
            client: client
          )

          Portail::Delivery::List.new(
            deliveries: list.deliveries.map { |summary| summary_from(summary) },
            page: page_of(list)
          )
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        def find(id:, siret:, insee_code:, client: HubApiV1.client)
          delivery_from(
            HubApiV1::V2::Delivery.find(id: id, siret: siret, code_insee: insee_code, client: client)
          )
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # `notify` n'est pas laissé au défaut de la gem : c'est ici que se lit la décision de
        # prévenir l'émetteur, et un changement d'état est ce qu'il doit apprendre.
        def change_state(id:, state:, author:, siret:, insee_code:, message: nil, client: HubApiV1.client)
          event_from(
            HubApiV1::V2::Delivery.change_state(
              id: id, state: state.to_sym, author: author, message: message,
              siret: siret, code_insee: insee_code, notify: true, client: client
            )
          )
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # L'émetteur doit apprendre qu'une réponse l'attend : `notify` se lit ici, pas au défaut de la gem.
        def reply_with_attachment(id:, reply:, author:, siret:, insee_code:, client: HubApiV1.client)
          event_from(
            HubApiV1::V2::Delivery.reply_with_attachment(
              id: id, filename: reply.filename, content_type: reply.content_type, bytes: reply.bytes,
              author: author, siret: siret, code_insee: insee_code, notify: true, client: client
            )
          )
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        private

        # Une date de l'URL devient un instant en heure de Paris, bornes incluses : « jusqu'au
        # 31 » couvre toute la journée du 31. Illisible, elle est refusée avant tout appel.
        def day_start(date) = date && CalendarDay.parse!(date).in_time_zone.beginning_of_day

        def day_end(date) = date && CalendarDay.parse!(date).in_time_zone.end_of_day

        # `to_i` : la page peut arriver en String. Trafiquée, elle donne 0, donc un décalage
        # négatif que l'amont refuse.
        def offset_for(page, per_page) = (page.to_i - 1) * per_page

        def page_of(list)
          Portail::Delivery::Page.new(
            pagination: pagination_from(list.pagination),
            # `transform_keys` préserve l'ordre des états. Les états hors périmètre tombent ici :
            # le menu se construit sur ces compteurs, que la policy ne voit pas.
            counts_by_state: list.counts_by_state.transform_keys(&:to_s)
              .select { |state, _| Portail::Access::StatePerimeter.covers?(state) }
          )
        end

        def summary_from(summary)
          Portail::Delivery::Summary.new(
            id: summary.id,
            number: summary.number,
            state: summary.state.to_s,
            data_stream_code: summary.data_stream_code,
            recipient: organization_from(summary.recipient),
            transmitted_at: summary.transmitted_at,
            updated_at: summary.updated_at
          )
        end

        def delivery_from(delivery)
          Portail::Delivery.new(
            id: delivery.id,
            number: delivery.number,
            state: delivery.state.to_s,
            data_stream_code: delivery.data_stream_code,
            recipient: organization_from(delivery.recipient),
            transmitted_at: delivery.transmitted_at,
            updated_at: delivery.updated_at,
            applicant: applicant_from(delivery.data_package&.applicant),
            # Les pièces du dépôt seulement : celles d'un event restent sur lui, l'écran montre
            # leur provenance.
            attachments: attachments_from(delivery.data_package&.attachments),
            events: delivery.events.map { |event| event_from(event) }
          )
        end

        # `Array()` : le paquet de données peut manquer entièrement.
        def attachments_from(attachments)
          Array(attachments).map { |attachment| attachment_from(attachment) }
        end

        def attachment_from(attachment)
          Portail::Delivery::Attachment.new(
            id: attachment.id,
            filename: attachment.filename,
            content_type: attachment.content_type,
            byte_size: attachment.byte_size,
            kind: attachment.kind,
            state: attachment.state.to_s
          )
        end

        def event_from(event)
          Portail::Delivery::Event.new(
            id: event.id,
            event_type: event.event_type.to_s,
            created_at: event.created_at,
            author: event.author,
            content: event.content,
            si_comment: event.si_comment,
            metadata: metadata_from(event.metadata),
            attachments: attachments_from(event.attachments)
          )
        end

        # `transform_values` et non une liste de clés : l'amont peut ajouter une metadata sans
        # nous prévenir. Ce qui n'est pas un Symbol traverse intact.
        def metadata_from(metadata)
          metadata.transform_values { |value| value.is_a?(Symbol) ? value.to_s : value }
        end

        def organization_from(organization)
          Portail::Organization.new(siret: organization.siret, insee_code: organization.code_insee)
        end

        def applicant_from(applicant)
          return if applicant.nil?

          Portail::Delivery::Applicant.new(
            first_name: applicant.first_name, last_name: applicant.last_name, email: applicant.email
          )
        end

        def pagination_from(pagination)
          Portail::Pagination.new(
            current_page: pagination.current_page, total_pages: pagination.total_pages,
            total: pagination.total
          )
        end
      end
    end
  end
end
