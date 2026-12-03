# frozen_string_literal: true

module Portail
  module Access
    # Exigé de tout agent du portail : ce module dit si un jeton vérifié en atteste. La règle ne peut
    # pas vivre sur Membership : un modèle AR de `::` ne porte pas de logique d'un seul module.
    module SecondFactor
      # Certains fournisseurs d'identité imposent leur propre MFA sans être qualifiés pour
      # l'attester en niveau : l'acr reste eidas1, mais l'amr du jeton vérifié en témoigne.
      MFA_METHOD = "mfa"

      class << self
        # Attesté par le niveau, ou par la méthode — les deux sortent du même jeton signé.
        def satisfied?(acr:, amr: [])
          AuthenticationLevels.second_factor?(acr) || Array(amr).include?(MFA_METHOD)
        end
      end
    end
  end
end
