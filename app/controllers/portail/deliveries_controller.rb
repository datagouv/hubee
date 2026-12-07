# frozen_string_literal: true

module Portail
  class DeliveriesController < Portail::BaseController
    def index
      # Ce que l'URL demande, relu par la vue pour réécrire chaque lien. L'amont tranche, et son
      # refus est affiché plutôt que corrigé en douce ; seule la période inversée est refusée ici.
      @criteria = Delivery::Criteria.from_params(params)

      result = Deliveries::Index.call(
        membership: current_membership, criteria: @criteria, page: requested_page
      )

      unless result.success?
        # Rien à borner : aucune page n'a été lue.
        skip_policy_scope
        return explain_failure(result)
      end

      # Les flux que le formulaire propose : le périmètre, borné plus haut. Leurs intitulés, pour
      # les lire sans connaître les codes.
      @selectable_data_streams = result.selectable_data_streams
      @data_stream_names = result.data_stream_names

      # La requête était déjà bornée par le rattachement ; le scope borne ce que l'amont a
      # réellement servi, sans lui faire confiance. La policy est nommée : Pundit ne la
      # déduirait pas d'un tableau. La liste brute reste ici : la vue ne voit que le borné.
      @page = result.list.page
      @counts_by_state = @page.counts_by_state
      @deliveries = policy_scope(result.list.deliveries, policy_scope_class: DeliveryPolicy::Scope)

      # L'amont n'a pas tenu son contrat : signalé, pas refusé en bloc. Un filtre non respecté
      # est une anomalie amont, pas une raison de priver l'agent de sa page.
      report_upstream_mismatch(result.list.deliveries)
    end

    def show
      result = Deliveries::Show.call(membership: current_membership, id: params[:id])

      unless result.success?
        # Rien à autoriser : aucun télédossier n'a été trouvé.
        skip_authorization
        return (result.error == :not_found) ? not_found : unavailable
      end

      # Sans cette ligne, un identifiant connu ouvrirait un télédossier hors habilitation. La
      # policy vérifie aussi l'organisation servie : l'amont n'est pas cru sur parole.
      @delivery = authorize(result.delivery)
      # Une seule lecture par page : le nom du flux et les états proposés en vivent tous deux, et
      # une vue qui lirait l'amont elle-même paierait deux fois la même panne.
      @data_stream = HubAPI::DataStreams.fetch(@delivery.data_stream_code)
    end

    private

    def report_upstream_mismatch(served)
      dropped = served - @deliveries
      return if dropped.empty?

      Rails.event.notify(Access::Refusal.new(reason: :upstream_mismatch, path: request.path,
        membership_id: current_membership.id, dropped_ids: dropped.map(&:id)))
    end

    # Toujours 200, sur la page de la liste. Deux familles : le portail refuse de lui-même, ou
    # l'amont a échoué, et la vue ne dit alors que la conséquence, le flash portant le motif. Une
    # période inversée garde la page et le formulaire, qui porte l'erreur et permet de la corriger :
    # les flux proposés sont déjà résolus ; le menu, les états servis sans compteurs, que seul l'amont
    # donne.
    def explain_failure(result)
      case result.error
      when :no_habilitation
        # L'administrateur local ne peut se tourner vers personne : la page lui montre où voir les canaux.
        @failure = current_membership.local_administrator? ? :no_portal_data_stream : :no_habilitation
      when :inverted_period
        @failure = :inverted_period
        @counts_by_state = Access::StatePerimeter::SERVED_STATES.index_with(nil)
        @selectable_data_streams = result.selectable_data_streams
        @data_stream_names = result.data_stream_names
      else
        @failure = :upstream
        flash.now[:alert] = t("portail.deliveries.errors.#{result.error}")
      end
    end

    # `.presence` : `?page=` vide retombe sur la première page. Une valeur trafiquée donne 0,
    # donc un décalage négatif que l'amont refuse.
    def requested_page = params[:page].to_s.presence&.to_i || 1
  end
end
