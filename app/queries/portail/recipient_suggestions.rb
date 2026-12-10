# frozen_string_literal: true

module Portail
  # Les adresses à suggérer comme destinataires des courriels d'un abonnement : ceux qui pourraient lire ses
  # télédossiers, les agents actifs de l'organisation que leurs habilitations autorisent sur le flux. En base
  # seulement : la saisie n'attend pas l'amont.
  class RecipientSuggestions
    def self.for(organization_link, data_stream_code)
      organization_link.memberships.where(active: true).includes(:agent, :data_stream_accesses)
        .select { Access::DataStreamPerimeter.covers?(it, data_stream_code) }.map(&:email).sort
    end
  end
end
