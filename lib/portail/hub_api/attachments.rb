# frozen_string_literal: true

# La gem vit dans un groupe hors `default` : Bundler ne l'auto-requiert pas.
require "hub_api_v1"

module Portail
  module HubAPI
    # Le contenu des pièces d'un télédossier, remis avec la trace de sa récupération.
    module Attachments
      # hub-api refuse tout événement à un télédossier qui en compte autant, tous types confondus.
      # Relevé amont que la gem garde privé : recopié pour refuser sans lire la pièce, la trace
      # restant l'arbitre si l'historique s'est rempli entre-temps.
      EVENT_LIMIT = 57

      class << self
        # La pièce, relayée vers l'agent dès son premier bloc : le relais rendu est le corps de la
        # réponse, à fermer par l'appelant. La trace est écrite avant que rien ne parte ; sans elle,
        # rien ne part. `delivery` porte `attachment`, état et droits de l'agent vérifiés par
        # l'appelant ; `agent_id` ne sert qu'à la ligne de suivi.
        def download(delivery:, attachment:, filename:, author:, siret:, insee_code:, agent_id:,
          client: HubApiV1.client)
          relay = AttachmentRelay.new(size: attachment.byte_size, delivery_id: delivery.id,
            attachment_id: attachment.id, agent_id:)
          refuse_full_history!(delivery)
          refuse_unknown_size!(delivery, attachment)
          relay.start { relay_content(relay, delivery, attachment, client) }.wait_first_block
          record(delivery.id, filename, author, siret, insee_code, client)
          relay
        rescue => error
          relay&.refuse(error)
          raise
        end

        # Le zip des pièces reçues, tracé avant d'être rendu, à fermer par l'appelant. `delivery`
        # vient de la lecture bornée ET de la policy : la trace ne rejoue que l'organisation.
        def download_all(delivery:, archive_filename:, author:, siret:, insee_code:, client: HubApiV1.client)
          attachments = delivery.all_received_attachments
          raise InvalidRequest, "No received attachment in delivery #{delivery.id}" if attachments.empty?

          file = unnamed_file("archive")
          Archive.write(file, File.basename(archive_filename, ".zip")) do |archive|
            attachments.each { |attachment| add_content(archive, delivery, attachment, client) }
          end
          record_all(delivery.id, archive_filename, author, siret, insee_code, client)
          file.tap(&:rewind)
        rescue
          # La copie du descripteur tenue par rubyzip garderait sinon l'espace disque jusqu'au GC.
          file&.truncate(0)
          file&.close!
          raise
        end

        private

        def refuse_full_history!(delivery)
          return if delivery.events.size < EVENT_LIMIT

          raise EventLimitReached, "#{delivery.events.size} events in delivery #{delivery.id}"
        end

        # Sans taille, pas de Content-Length, donc pas de coupure visible chez l'agent.
        def refuse_unknown_size!(delivery, attachment)
          return if attachment.byte_size.is_a?(Integer) && !attachment.byte_size.negative?

          incomplete!(:size_mismatch, delivery.id, attachment, 0)
        end

        # Une pièce plus longue que l'annonce s'arrête au bloc qui la dépasse.
        def relay_content(relay, delivery, attachment, client)
          receive(delivery, attachment, client) do |chunk, received|
            incomplete!(:size_mismatch, delivery.id, attachment, received) if received > attachment.byte_size
            relay.write(chunk)
          end
        end

        # Retiré de son répertoire dès sa création, lu par son descripteur : rien ne reste après un
        # arrêt brutal, et une purge du répertoire ne peut pas le couper en cours d'envoi.
        def unnamed_file(basename) = Tempfile.new(basename, binmode: true).tap(&:unlink)

        def event_carrying(delivery, id)
          delivery.events.find { |event| event.attachments.any? { |attachment| attachment.id == id } }
        end

        def add_content(archive, delivery, attachment, client)
          archive.add(attachment.filename) do |entry|
            receive(delivery, attachment, client) { |chunk| entry << chunk }
          end
        end

        # En BINARY, bloc par bloc, jamais la pièce entière en mémoire ; ni conservés ni journalisés.
        # Seule une pièce entière rend la main.
        def receive(delivery, attachment, client)
          received = 0
          read(delivery, attachment.id, client) do |chunk|
            received += chunk.bytesize
            yield chunk, received
          end
          incomplete!(:size_mismatch, delivery.id, attachment, received) unless received == attachment.byte_size
        rescue HubApiV1::V2::AttachmentTransferInterruptedError => e
          incomplete!(:transfer_interrupted, delivery.id, attachment, received, interruption: e)
        rescue HubApiV1::V2::AttachmentUnavailableError => e
          # L'amont rend la même réponse pour une pièce purgée et pour une panne de la route :
          # seule la fréquence de cette ligne distingue l'une de l'autre. Message stable, à compter.
          Rails.logger.warn("Contenu de pièce non servi par l'amont", delivery_id: delivery.id, attachment_id: attachment.id)
          raise HubAPI.translated(e)
        rescue HubApiV1::V2::AttachmentNotFoundError => e
          Rails.logger.warn("Pièce introuvable chez l'amont", delivery_id: delivery.id, attachment_id: attachment.id)
          raise HubAPI.translated(e)
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # L'amont sert une pièce ajoutée sur la route de l'événement qui la porte.
        def read(delivery, id, client, &)
          if (event = event_carrying(delivery, id))
            HubApiV1::V2::Attachment.download_from_event(delivery_id: delivery.id, event_id: event.id, id:, client:, &)
          else
            HubApiV1::V2::Attachment.download(delivery_id: delivery.id, id:, client:, &)
          end
        end

        # Un incident, pas un refus : signalé ici, `translated` ne signalant que les pannes. Ni l'agent
        # ni le nom de la pièce : la supervision tourne sans donnée personnelle. D'une coupure, la
        # classe seule de l'erreur d'origine : délai entre blocs ou réseau.
        def incomplete!(reason, delivery_id, attachment, received, interruption: nil)
          details = {delivery_id:, attachment_id: attachment.id, reason:, expected_size: attachment.byte_size,
                     received_size: received}
          details[:cause] = origin(interruption).class.name if interruption
          Rails.logger.warn("Pièce reçue incomplète", **details)
          raise IncompleteContent, reason.to_s, cause: interruption
        rescue IncompleteContent => e
          # Ruby n'attache la cause qu'au `raise` : signalée avant, l'erreur partirait sans elle.
          Rails.error.report(e, handled: true, context: details)
          raise
        end

        def origin(error) = error.cause ? origin(error.cause) : error

        # `notify: false` explicite : c'est une décision, pas un défaut hérité.
        def record(delivery_id, filename, author, siret, insee_code, client)
          HubApiV1::V2::Delivery.record_attachment_download(
            id: delivery_id, filename: filename, author: author, siret: siret,
            code_insee: insee_code, notify: false, client: client
          )
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end

        # La trace « toutes les pièces » : `filename` y porte le nom de l'archive, pas celui d'une
        # pièce.
        def record_all(delivery_id, filename, author, siret, insee_code, client)
          HubApiV1::V2::Delivery.record_all_attachments_download(
            id: delivery_id, filename: filename, author: author, siret: siret,
            code_insee: insee_code, notify: false, client: client
          )
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end
      end
    end
  end
end
