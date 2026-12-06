# frozen_string_literal: true

module Portail
  # L'historique d'un télédossier : la frise groupée par mois et la phrase de chaque event.
  module DeliveryEventsHelper
    include Portail::DeliveriesHelper

    # Par event et non par pièce : c'est la provenance, qui et quand, qui distingue ces pièces
    # de celles du dépôt.
    def delivery_events_with_attachments(delivery)
      delivery.events.select { |event| event.attachments.any? }
    end

    # Du plus récent au plus ancien, trié ici et non confié à l'amont ; à date égale, le rang
    # d'arrivée départage. Les events sans date restent en queue, hors du tri.
    def delivery_events_by_month(delivery)
      dated, undated = delivery.events.partition(&:created_at)
      newest_first = dated.sort_by.with_index { |event, rank| [event.created_at, rank] }.reverse

      (newest_first + undated).group_by { |event| event.created_at&.beginning_of_month }
    end

    # Capitalisé : un titre de groupe, pas une date dans une phrase.
    def delivery_event_month(month)
      return t("portail.deliveries.events.undated_month") if month.nil?

      l(month, format: :month).capitalize
    end

    DOWNLOAD_TYPES = %w[attachment.downloaded attachment.all_downloaded].freeze

    # Une phrase par type, et par metadata pour les messages. Clés `_html` : `tag.strong`
    # échappe l'auteur, qui vient de l'amont.
    def delivery_event_sentence(event)
      author = tag.strong(event.author.presence || t("portail.deliveries.events.unknown_author"))

      case event.event_type
      when "delivery.state_changed"
        delivery_state_change_sentence(event, author)
      when "attachment.downloaded"
        # Le texte d'une trace est le nom du fichier : il entre dans la phrase.
        if (filename = event.content.presence)
          t("portail.deliveries.events.downloaded_named_html", author: author, filename: filename)
        else
          t("portail.deliveries.events.downloaded_html", author: author)
        end
      when "attachment.all_downloaded"
        t("portail.deliveries.events.downloaded_all_html", author: author)
      when "attachment.created"
        t("portail.deliveries.events.attachment_created_html", author: author, count: [event.attachments.size, 1].max)
      when "message.created"
        t("portail.deliveries.events.#{event.metadata[:internal] ? "comment_added" : "message_sent"}_html",
          author: author)
      else
        # Même repli que les états : un type ajouté en amont ne fait pas tomber la page.
        t("portail.deliveries.events.#{event.event_type.tr(".", "_")}_html", author: author,
          default: t("portail.deliveries.events.unknown_html", author: author))
      end
    end

    # Hors trace de téléchargement, dont le texte est le nom du fichier, déjà dans la phrase.
    def delivery_event_message(event)
      event.content.presence unless event.event_type.in?(DOWNLOAD_TYPES)
    end

    # Le dernier changement d'état, pour dire depuis quand le télédossier est dans le sien.
    def delivery_last_state_change(delivery)
      delivery_events_by_month(delivery).values.flatten.find { |event| event.event_type == "delivery.state_changed" }
    end

    # Le même champ porte aussi un commentaire interne ou le nom de fichier d'une trace. `== false`
    # et non `!` : la clé n'existe que sur les messages, absente ne veut pas dire « diffusé ».
    def delivery_event_for_applicant?(event)
      event.event_type == "delivery.state_changed" || event.metadata[:internal] == false
    end

    # Depuis quand, et par qui sauf à l'arrivée du télédossier, diffusée par HubEE.
    def delivery_state_since(delivery)
      event = delivery_last_state_change(delivery)
      return if event&.created_at.nil?

      time = delivery_time(event.created_at)
      author = event.author.presence unless event.metadata[:from_state] == "internal"
      return t("portail.deliveries.show.state_since_by", time:, author:) if author

      t("portail.deliveries.show.state_since", time:)
    end

    # Un badge par état, aux couleurs du récapitulatif, pour repérer un changement d'un coup d'œil.
    def delivery_state_change_sentence(event, author)
      from_state, to_state = event.metadata.values_at(:from_state, :to_state)
      to = delivery_state_inline_badge(to_state)
      # La diffusion par HubEE part d'un statut interne : c'est l'arrivée du télédossier.
      return t("portail.deliveries.events.delivered") if from_state == "internal" && to_state == "transmitted"
      return t("portail.deliveries.events.state_set_html", author: author, to: to) if from_state.nil? || from_state == "internal"

      t("portail.deliveries.events.state_changed_html", author: author, from: delivery_state_inline_badge(from_state), to: to)
    end

    # Le jour de la semaine situe l'événement dans une instruction étalée sur plusieurs jours.
    def delivery_event_time(event)
      return MISSING if event.created_at.nil?

      l(event.created_at, format: :timeline).capitalize
    end
  end
end
