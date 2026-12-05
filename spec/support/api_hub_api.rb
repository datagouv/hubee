# frozen_string_literal: true

# Le décor des specs de l'API qui accordent des habilitations : les flux auxquels hub-api dit l'organisation
# abonnée. Par défaut, l'organisation du cas standard, à Paris.
module APIHubAPIStubs
  def stub_subscribed_data_streams(*codes, siret: "21750056000016", insee_code: "75056")
    stub_hub_api_v2_subscriptions(siret:, code_insee: insee_code,
      subscriptions: codes.map { build_v2_subscription(data_stream_code: it) })
  end
end

RSpec.configure { it.include APIHubAPIStubs }
