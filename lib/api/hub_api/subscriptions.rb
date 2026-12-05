# frozen_string_literal: true

# La gem vit dans un groupe hors `default` : Bundler ne l'auto-requiert pas.
require "hub_api_v1"

module API
  module HubAPI
    module Subscriptions
      class << self
        # L'API ne lit des abonnements que leurs flux : de quoi borner les habilitations accordées. Sans
        # cache : un abonnement ajouté doit se voir dès l'appel suivant. Bornée sur le couple, pas sur le
        # seul SIRET, que deux organisations peuvent partager.
        def data_stream_codes(siret:, insee_code:, client: HubApiV1.client)
          HubApiV1::V2::Subscription.list(siret:, code_insee: insee_code, client:).map(&:data_stream_code).uniq
        rescue HubApiV1::Error => e
          raise HubAPI.translated(e)
        end
      end
    end
  end
end
