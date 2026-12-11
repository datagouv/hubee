# frozen_string_literal: true

module Portail
  module Deliveries
    # L'archive des pièces reçues d'un télédossier. Une seule action, et rien à rendre : la réponse
    # est le zip lui-même. Mêmes refus que la pièce seule.
    class ArchivesController < Portail::BaseController
      include NestedInDelivery
      include DownloadRefusals
      include ChunkedSending
      include DownloadStartSignal

      before_action :set_delivery, only: :show

      def show
        # Sans cette ligne, un identifiant connu livrerait les pièces d'un télédossier hors
        # habilitation.
        authorize(@delivery, :show?)

        result = Archives::Show.call(delivery: @delivery, membership: current_membership)
        unless result.success?
          return render_failure(result.error, subject: :archive,
            unknown_author_alert: "portail.deliveries.archives.unknown_author")
        end

        signal_download_start
        send_in_chunks(result.archive, filename: result.archive_filename, type: "application/zip")
      end
    end
  end
end
