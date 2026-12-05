# frozen_string_literal: true

module Portail
  # Adresses publiques où l'agent trouve de l'aide : le support, à qui il écrit depuis toutes
  # les pages et que rappellent celles où il est bloqué, et le centre d'aide, offert sur toutes
  # les pages. Elles vivent ici plutôt que dans un contrôleur : c'est du contenu, pas du comportement.
  module SupportHelper
    SUPPORT_EMAIL = "support@hubee.numerique.gouv.fr"
    HELP_URL = "https://hubee.crisp.help/fr/"

    def support_email = SUPPORT_EMAIL

    def help_url = HELP_URL
  end
end
