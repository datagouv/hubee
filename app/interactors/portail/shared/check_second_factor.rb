# frozen_string_literal: true

module Portail
  module Shared
    # Exigé de toute connexion, et de toute réauthentification quel que soit son niveau. Le niveau est
    # lu dans le jeton vérifié, jamais ailleurs : ce qui a été demandé au départ ne prouve rien de ce
    # qui a été atteint.
    class CheckSecondFactor
      include Interactor

      def call
        return if Access::SecondFactor.satisfied?(acr: context.claims[:acr], amr: context.claims[:amr])

        context.fail!(error: :second_factor_required)
      end
    end
  end
end
