# frozen_string_literal: true

module Portail
  # Remet un fichier temporaire, ou une pièce relayée, par blocs, sans jamais la charger entière.
  # Jamais `send_data`, `send_file` ni X-Sendfile.
  module ChunkedSending
    extend ActiveSupport::Concern

    # Sans `to_path`, le serveur ne cherche pas le fichier sur le disque et lit ce corps.
    class Body
      CHUNK_SIZE = 64.kilobytes

      def initialize(file)
        @file = file
      end

      def each
        while (chunk = @file.read(CHUNK_SIZE))
          yield chunk
        end
      end
    end

    private

    # Fichier ouvert et rembobiné, confié d'abord à `Rack::TempfileReaper`, qui le ferme
    # même sur erreur.
    def send_in_chunks(file, filename:, type:)
      request.env[Rack::RACK_TEMPFILES] << file
      describe_download(filename:, type:, size: file.size)
      self.response_body = Body.new(file)
    end

    # Le relais annonce la taille de la pièce, pas ce qu'il a déjà reçu : un corps plus court que
    # l'annonce est un échec chez l'agent. `Rack::TempfileReaper` le ferme comme un fichier.
    def send_relayed(relay, filename:, type:)
      request.env[Rack::RACK_TEMPFILES] << relay
      describe_download(filename:, type:, size: relay.size)
      self.response_body = relay
    end

    # `sending_file` après le type : avant, Rails y remettrait un charset.
    def describe_download(filename:, type:, size:)
      self.content_type = type
      response.sending_file = true
      headers["Content-Disposition"] =
        ActionDispatch::Http::ContentDisposition.format(disposition: "attachment", filename:)
      headers["Content-Length"] = size.to_s
    end
  end
end
