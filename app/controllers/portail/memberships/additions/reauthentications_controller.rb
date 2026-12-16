# frozen_string_literal: true

module Portail
  module Memberships
    module Additions
      # Le départ vers ProConnect de l'ajout d'un agent, depuis le bouton du formulaire verrouillé. L'action
      # n'a pas d'effet propre : le garde fait tout, et part vers ProConnect quand la preuve manque. Avec
      # une preuve valable (un autre onglet vient de la poser), l'agent retrouve le formulaire.
      class ReauthenticationsController < Portail::BaseController
        # Un membre n'a pas à faire appeler ProConnect pour une 404.
        before_action :require_local_administrator
        # Même objet et même retour que l'envoi du formulaire ; la marge est celle de la page qui l'ouvre,
        # pour qu'elle ne propose pas un formulaire que le départ jugerait déjà périmé.
        requires_reauthentication :agent_addition, only: :create, margin: 5.minutes,
          subject: -> { current_membership.organization_link_id }, return_to: -> { new_agent_path }

        def create
          authorize [:portail, Membership], :new?
          redirect_to new_agent_path
        end
      end
    end
  end
end
