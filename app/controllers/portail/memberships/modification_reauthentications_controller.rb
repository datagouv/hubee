# frozen_string_literal: true

module Portail
  module Memberships
    # Le départ vers ProConnect de la modification d'un agent, depuis le formulaire verrouillé. Le rattachement
    # est lu et autorisé d'abord : on ne part pas se réauthentifier pour un agent qu'on ne pourra pas modifier.
    # Avec une preuve valable (un autre onglet vient de la poser), l'administrateur retrouve le formulaire.
    class ModificationReauthenticationsController < Portail::BaseController
      before_action :require_local_administrator
      before_action :set_membership
      # Même objet que l'envoi du formulaire ; la marge est celle de la page qui l'ouvre.
      requires_reauthentication :agent_update, only: :create, margin: 5.minutes,
        subject: -> { current_membership.organization_link_id }, return_to: -> { edit_agent_path(@membership) }

      def create
        redirect_to edit_agent_path(@membership)
      end

      private

      def set_membership
        @membership = policy_scope([:portail, Membership]).find_by(id: params[:id])
        return refuse_access if @membership.nil?

        authorize [:portail, @membership], :edit?
      end
    end
  end
end
