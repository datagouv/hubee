# frozen_string_literal: true

module Portail
  # Le titre de l'onglet. Un formulaire revenu en erreur l'annonce dès ce titre, que le lecteur d'écran
  # lit au chargement : l'agent sait que son envoi n'est pas passé avant d'avoir parcouru la page.
  module PageTitleHelper
    def page_title(title, error:)
      error ? t("portail.shared.page_title.error", title:) : title
    end
  end
end
