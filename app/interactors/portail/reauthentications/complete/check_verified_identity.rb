# frozen_string_literal: true

module Portail
  module Reauthentications
    class Complete
      # eidas1 avec un `amr` à `mfa` passe aussi : certains fournisseurs imposent leur propre MFA sans
      # pouvoir l'attester en niveau, et leurs agents ne doivent pas rester bloqués. Pas eidas0-mfa :
      # l'identité n'y est que déclarée.
      class CheckVerifiedIdentity
        include Interactor

        def call
          claims = context.claims
          return if Access::AuthenticationLevels.verified_identity?(claims[:acr])
          return if claims[:acr] == Access::AuthenticationLevels::MINIMUM &&
            Array(claims[:amr]).include?(Access::SecondFactor::MFA_METHOD)

          context.fail!(error: :identity_not_verified)
        end
      end
    end
  end
end
