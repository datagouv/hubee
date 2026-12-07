# frozen_string_literal: true

module Portail
  class DashboardController < Portail::BaseController
    allow_unauthenticated_access

    def index
      redirect_to landing_path if agent_signed_in?
    end

    private

    # Les télédossiers, sauf pour un administrateur local dont la structure ne reçoit rien par le
    # portail : la liste ne lui montrerait rien, les abonnements disent pourquoi et où agir. Un membre
    # a toujours une habilitation, rien à lire pour lui. Abonnements illisibles (nil) : la porte
    # d'entrée habituelle, qui dira elle-même la panne.
    def landing_path
      return teledossiers_path unless current_membership.local_administrator?

      link = current_membership.organization_link
      subscriptions = HubAPI::Subscriptions.fetch(siret: link.siret, insee_code: link.insee_code)
      subscriptions&.portal_data_stream_codes&.empty? ? abonnements_path : teledossiers_path
    end
  end
end
