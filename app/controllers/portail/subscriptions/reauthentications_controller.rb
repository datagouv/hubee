# frozen_string_literal: true

module Portail
  module Subscriptions
    # Le départ vers ProConnect des réglages d'un abonnement, depuis la fiche ou le formulaire verrouillé.
    # L'abonnement est relu et autorisé d'abord : on ne part pas se réauthentifier pour un abonnement
    # qu'on ne pourra pas régler. Puis le garde vérifie sans consommer, et part vers ProConnect quand la
    # preuve manque. Avec une preuve valable (un autre onglet vient de la poser), l'agent retrouve le
    # formulaire, et la preuve reste à l'envoi.
    class ReauthenticationsController < Portail::BaseController
      without_activation_notice

      # Un membre n'a pas à faire appeler l'amont ni ProConnect pour une 404.
      before_action :require_local_administrator
      # Avant le garde : on ne part pas se réauthentifier pour un abonnement qu'on ne pourra pas régler.
      before_action :set_subscription, :authorize_subscription
      requires_reauthentication :subscription_settings, only: :create, consume: false, unless: :second_factor_activation?,
        subject: -> { params[:id] }, return_to: -> { edit_abonnement_path(params[:id]) }
      requires_reauthentication :subscription_activation, only: :create, if: :second_factor_activation?,
        subject: -> { params[:id] }, return_to: -> { edit_abonnement_path(params[:id]) }

      def create
        redirect_to edit_abonnement_path(@subscription.id), status: :see_other
      end

      private

      # Comme le formulaire : relu, borné sur le rattachement. Introuvable ou amont en panne : la page
      # d'erreur arrête la requête, sans départ.
      def set_subscription
        result = Subscriptions::Show.call(membership: current_membership, id: params[:id])

        if result.success?
          @subscription = result.subscription_detail.subscription
        else
          (result.error == :not_found) ? not_found : unavailable
        end
      end

      # Le rôle et l'organisation servie, jugés par la règle de l'envoi du formulaire.
      def authorize_subscription = authorize(@subscription, :update?)

      def second_factor_activation? = Access::Reauthentication.subscription_action(@subscription) == :subscription_activation
    end
  end
end
