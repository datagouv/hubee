# frozen_string_literal: true

module Portail
  module Memberships
    # Reçoit le rattachement construit par le contrôleur depuis l'organisation de l'administrateur
    # (`membership`), les abonnements relus à l'envoi (`subscriptions`, un Portail::Subscription::List),
    # l'étendue choisie pour un administrateur local (`data_stream_scope`, « all », « some » ou nil),
    # l'administrateur qui ajoute (`actor`, un Agent) et `request_id`. Échec : les erreurs sont sur le
    # rattachement, celles d'un ajout simultané comprises.
    class Create
      include Interactor::Organizer

      # Le référentiel se lit après l'écriture, qui ne dépend pas de lui : son indisponibilité
      # prive l'invitation du nom de l'organisation, sans retenir l'ajout.
      organize Create::ValidateMembership, Create::ResolveOrigin, Create::Register,
        Create::ResolveOrganizationName, Create::EnqueueInvitation
    end
  end
end
