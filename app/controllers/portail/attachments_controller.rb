# frozen_string_literal: true

module Portail
  # Le contenu d'une pièce d'un télédossier, du dépôt ou ajoutée ensuite. Une seule action, et rien
  # à rendre : la réponse est le fichier lui-même.
  class AttachmentsController < Portail::BaseController
    include NestedInDelivery
    include DownloadRefusals
    include ChunkedSending

    # Un seul callback pour les deux : la pièce se cherche dans le télédossier, l'ordre est ici.
    before_action :set_delivery_and_attachment, only: :show

    def show
      # Sans cette ligne, un identifiant connu livrerait une pièce hors habilitation. L'accès à
      # une pièce est celui de son télédossier, et la policy vérifie aussi l'organisation servie.
      authorize(@delivery, :show?)

      # Avant la lecture : entre le relais rendu et son inscription auprès de Rack, rien ne doit lever.
      filename = SafeFilename.for(@attachment.filename)
      result = Attachments::Show.call(delivery: @delivery, attachment: @attachment,
        membership: current_membership)
      unless result.success?
        return render_failure(result.error, subject: :attachment,
          unknown_author_alert: "portail.deliveries.attachments.unknown_author")
      end

      # Un type neutre : le type annoncé par l'amont ne décide pas qu'un fichier s'ouvre dans
      # l'onglet de l'agent. Le contenu ne fait que traverser, sous `no-store`.
      send_relayed(result.relay, filename:, type: "application/octet-stream")
    end

    private

    # `performed?` : le télédossier a pu rendre son refus, la pièce ne se cherche pas dans le vide.
    def set_delivery_and_attachment
      set_delivery
      set_attachment unless performed?
    end

    # Un identifiant que le télédossier ne porte pas, malformé compris, vaut introuvable, sans rien
    # à autoriser ni à demander à l'amont.
    def set_attachment
      @attachment = @delivery.find_attachment(params[:id])
      return if @attachment

      Rails.logger.info("Pièce non livrable", delivery_id: @delivery.id, id: params[:id], reason: :unknown)
      not_found
    end
  end
end
