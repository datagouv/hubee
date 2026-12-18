# frozen_string_literal: true

module Portail
  # Le bandeau qui invite l'administrateur local à activer un abonnement de SECOND_FACTOR_ACTIVATION_DATA_STREAMS
  # resté sans activation. Lu au rendu, et seulement s'il peut paraître : ni un membre, ni un visiteur, ni
  # une page qui s'en exempte ne font lire les abonnements.
  module ActivationNotice
    extend ActiveSupport::Concern

    # hub-api en panne : le bandeau ne la relance pas à chaque page. Une clé à lui, les autres lectures des
    # abonnements gardent leur comportement.
    UNAVAILABLE_TTL = 1.minute
    UNAVAILABLE_CACHE_NAMESPACE = "portail/activation_notice/unavailable"

    included do
      class_attribute :activation_notice, default: true, instance_accessor: false
      helper_method :activation_notice_subscription
    end

    class_methods do
      def without_activation_notice = self.activation_notice = false
    end

    private

    # Pour une seule réponse, comme la page relais vers ProConnect, qu'on ne fait que traverser.
    def skip_activation_notice = @activation_notice_subscription = nil

    # Le premier dans l'ordre de la liste des abonnements ; nil sans bandeau.
    def activation_notice_subscription
      return @activation_notice_subscription if defined?(@activation_notice_subscription)

      @activation_notice_subscription = (subscription_awaiting_activation if activation_notice_possible?)
    end

    def activation_notice_possible?
      self.class.activation_notice && agent_signed_in? && current_membership.local_administrator?
    end

    def subscription_awaiting_activation
      link = current_membership.organization_link
      unavailable_key = [UNAVAILABLE_CACHE_NAMESPACE, link.siret, link.insee_code]
      return if Rails.cache.exist?(unavailable_key)

      subscriptions = HubAPI::Subscriptions.fetch(siret: link.siret, insee_code: link.insee_code)
      unless subscriptions
        Rails.cache.write(unavailable_key, true, expires_in: UNAVAILABLE_TTL)
        return
      end

      subscriptions.by_data_stream_name.find do |subscription|
        SECOND_FACTOR_ACTIVATION_DATA_STREAMS.include?(subscription.data_stream_code) &&
          subscription.awaiting_activation? && SubscriptionPolicy.readable?(current_membership, subscription)
      end
    end
  end
end
