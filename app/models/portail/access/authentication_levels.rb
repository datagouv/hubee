# frozen_string_literal: true

module Portail
  module Access
    # Le vocabulaire `acr` de ProConnect et ce que le portail en fait : ce qu'on exige au
    # départ, ce qu'on accepte au retour, ce qui vaut second facteur ou identité vérifiée.
    module AuthenticationLevels
      # Le plancher sans second facteur, accepté seulement si l'amr atteste une MFA (cf. SecondFactor).
      # Au niveau 0, l'identité ou le lien à l'organisation peut n'être que déclaré : `eidas0` n'est
      # accepté qu'avec un second facteur, `eidas0-mfa`.
      MINIMUM = "eidas1"

      # Ceux qui attestent un second facteur, et que toute connexion exige : la liste que ProConnect
      # recommande pour forcer la double authentification. `eidas1` seul est mono-facteur.
      SECOND_FACTOR = %w[eidas0-mfa eidas1-mfa eidas2 eidas3].freeze

      # Ceux qui attestent une identité vérifiée, avec un second facteur : ce qu'exige une action
      # sensible. Écrite à part, jamais tirée de SECOND_FACTOR : un niveau accepté à la connexion ne
      # doit pas devenir valable ici par ricochet.
      VERIFIED_IDENTITY = %w[eidas1-mfa eidas2 eidas3].freeze

      # Dérivé, jamais recopié.
      ACCEPTED = [MINIMUM, *SECOND_FACTOR].freeze

      class << self
        def accepted?(acr) = ACCEPTED.include?(acr)

        def second_factor?(acr) = SECOND_FACTOR.include?(acr)

        def verified_identity?(acr) = VERIFIED_IDENTITY.include?(acr)
      end
    end
  end
end
