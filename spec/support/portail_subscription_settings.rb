# frozen_string_literal: true

# Les réglages d'un abonnement, coupés comme en production tant que l'éditeur délégué et les
# notifications ne se règlent pas avec eux. Allumés partout ailleurs dans la suite.
RSpec.shared_context "with the subscription settings switched off" do
  around do |example|
    switch = Rails.configuration.x.portail_subscription_settings
    Rails.configuration.x.portail_subscription_settings = false
    example.run
  ensure
    Rails.configuration.x.portail_subscription_settings = switch
  end
end
