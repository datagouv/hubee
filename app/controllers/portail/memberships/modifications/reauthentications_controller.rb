# frozen_string_literal: true

module Portail
  module Memberships
    module Modifications
      # Le rattachement est autorisé avant le garde : on ne part pas se réauthentifier pour un agent qu'on ne
      # pourra pas modifier. Avec une preuve déjà valable (posée dans un autre onglet), retour à la fiche.
      class ReauthenticationsController < Portail::BaseController
        before_action :require_local_administrator
        before_action :set_membership
        # La marge de la fiche qui ouvre ce départ.
        requires_reauthentication :agent_update, only: :create, margin: 5.minutes,
          subject: -> { current_membership.organization_link_id }, return_to: -> { agent_path(@membership) }

        def create
          redirect_to agent_path(@membership)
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
end
