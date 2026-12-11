# frozen_string_literal: true

module Portail
  # Le navigateur ne dit pas à la page qu'un téléchargement a démarré. La page qui a demandé le
  # fichier tire un jeton, l'ajoute au lien, et guette un cookie de ce nom : la réponse qui remet
  # le fichier le pose, elle seule. Posé après la trace écrite, juste avant l'envoi : quand la
  # page le lit, l'historique a déjà bougé.
  module DownloadStartSignal
    extend ActiveSupport::Concern

    # Le jeton entre dans un nom de cookie : un format fermé, sinon rien n'est posé.
    TOKEN = /\A\h{32}\z/
    COOKIE_PREFIX = "telechargement-"

    private

    # Lisible par la page qui le guette, donc sans HttpOnly : il ne porte qu'un jeton aléatoire
    # et ne vit qu'une minute.
    def signal_download_start
      token = params[:jeton]
      return unless token.is_a?(String) && TOKEN.match?(token)

      cookies["#{COOKIE_PREFIX}#{token}"] = {value: "1", expires: 1.minute, path: "/", same_site: :lax,
        httponly: false, secure: request.ssl?}
    end
  end
end
