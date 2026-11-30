# frozen_string_literal: true

module Portail
  # Remet un fichier temporaire par blocs, sans jamais le charger entier.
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

    # Fichier ouvert et rembobiné, confié d'abord à `Rack::TempfileReaper`, qui le supprime
    # même sur erreur. `sending_file` après le type : avant, Rails y remettrait un charset.
    def send_in_chunks(file, filename:, type:)
      request.env[Rack::RACK_TEMPFILES] << file
      self.content_type = type
      response.sending_file = true
      headers["Content-Disposition"] =
        ActionDispatch::Http::ContentDisposition.format(disposition: "attachment", filename:)
      headers["Content-Length"] = file.size.to_s
      self.response_body = Body.new(file)
    end
  end
end
