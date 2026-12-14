# frozen_string_literal: true

module Portail
  # Les refus d'un téléchargement sous un télédossier, pièce seule ou archive : même refus d'une
  # requête HEAD, mêmes pages, mêmes statuts. Seuls le sujet nommé par la page et l'alerte du compte
  # sans nom changent.
  module DownloadRefusals
    extend ActiveSupport::Concern

    included do
      # Avant la lecture du télédossier : rien à lire pour une requête qui ne remet rien.
      before_action :refuse_head, only: :show
    end

    private

    # 405 et non un 200 vide : en donner les en-têtes obligerait à lire le contenu, donc à le
    # tracer sans le remettre.
    def refuse_head
      head(:method_not_allowed, allow: "GET") if request.head?
    end

    def render_failure(error, subject:, unknown_author_alert:)
      case error
      when :not_found then not_found
      when :event_limit_reached then event_limit_reached(subject)
      when :content_unavailable then content_unavailable(subject)
      when :unknown_author then refuse_unknown_author(unknown_author_alert)
      else unavailable
      end
    end

    # Ce que le courriel au support dit du téléchargement refusé. L'archive n'a pas de pièce.
    def support_facts = {delivery: @delivery.number, attachment: @attachment&.filename}

    # La référence part avec l'alerte : la page qui l'affiche n'est pas la requête refusée. Le nom de la
    # pièce est tronqué dès ici : le flash vit dans le cookie de session, limité à 4 Ko.
    def refuse_unknown_author(alert)
      flash[:support] = {"situation" => "unknown_author", "reference" => request.request_id,
        "delivery" => @delivery.number,
        "attachment" => @attachment&.filename&.truncate(Portail::SupportHelper::TRUNCATED_LENGTH)}
      redirect_to teledossier_path(@delivery.id), alert: t(alert)
    end

    # 409 et non 503 : l'état de la ressource s'oppose à la demande, aucun réessai n'y changera rien.
    def event_limit_reached(subject)
      render("portail/errors/delivery_event_limit_reached", status: :conflict,
        locals: {delivery_path: teledossier_path(@delivery.id), subject:, support_facts:})
    end

    # 503, faute de savoir : l'amont ne distingue pas une pièce purgée d'un stockage en panne. La
    # page le dit à l'agent au lieu d'annoncer un service qui ne répond pas.
    def content_unavailable(subject)
      render("portail/errors/attachment_content_unavailable", status: :service_unavailable,
        locals: {delivery_path: teledossier_path(@delivery.id), subject:, support_facts:})
    end
  end
end
