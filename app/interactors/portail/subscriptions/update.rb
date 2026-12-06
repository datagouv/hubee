# frozen_string_literal: true

module Portail
  module Subscriptions
    # Les réglages d'un abonnement déjà autorisé : l'écriture, puis sa trace. La trace suit
    # l'écriture : un refus n'a rien modifié, donc rien à tracer.
    class Update
      include Interactor::Organizer

      organize Update::UpdateSubscription,
        Update::RecordUpdate
    end
  end
end
