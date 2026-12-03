# frozen_string_literal: true

module Portail
  module Reauthentications
    class Complete
      # L'acr seul fait foi : un `amr` à `mfa` sous eidas1 atteste un second facteur, pas l'identité
      # vérifiée.
      class CheckVerifiedIdentity
        include Interactor

        def call
          return if Access::AuthenticationLevels.verified_identity?(context.claims[:acr])

          context.fail!(error: :identity_not_verified)
        end
      end
    end
  end
end
