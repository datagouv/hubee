# frozen_string_literal: true

module Portail
  # Les champs d'un télédossier à l'écran, une méthode par champ avec son repli : une seule
  # fonction sert la liste et le détail. Un helper et non un mixin : il est indifférent au
  # type reçu. L'historique et la navigation ont leur propre helper, qui incluent celui-ci.
  module DeliveriesHelper
    # Un tiret et non un vide : une cellule blanche se lit comme une colonne cassée.
    MISSING = "—"

    # Table fermée, repli neutre : un état inconnu ne fait pas tomber le détail. `closed` est
    # neutre à dessein, un télédossier clos n'est ni un succès ni un échec.
    STATE_BADGES = {
      "transmitted" => "fr-badge--new",
      "acknowledged" => "fr-badge--info",
      "in_progress" => "fr-badge--info",
      "awaiting_attachments" => "fr-badge--warning",
      "done" => "fr-badge--success",
      "refused" => "fr-badge--error",
      "closed" => nil
    }.freeze

    # Même politique. `deleted` n'est pas une erreur : la pièce a été retirée, pas refusée.
    ATTACHMENT_BADGES = {
      "pending" => "fr-badge--info",
      "received" => "fr-badge--success",
      "corrupted" => "fr-badge--error",
      "rejected" => "fr-badge--error",
      "deleted" => nil
    }.freeze

    def delivery_state_label(state) = Portail::Delivery.state_label(state) || MISSING

    def delivery_state(delivery) = delivery_state_label(delivery.state)

    def delivery_offered_states(delivery, data_stream)
      Access::StateTransitions.offered_from(delivery, data_stream)
    end

    # Une alternative : l'agent en choisira un seul.
    def delivery_states_sentence(states)
      states.map { |state| delivery_state_label(state) }
        .to_sentence(two_words_connector: " ou ", last_word_connector: " ou ")
    end

    # Une seule proposition à la fois. Sans pièce reçue, la table offre « En cours » sans lecture :
    # la proposition attend, elle, une récupération.
    def delivery_proposed_state(delivery, data_stream)
      offered = delivery_offered_states(delivery, data_stream)
      if delivery.retrieved? && offered.include?(Access::StateTransitions::INSTRUCTION)
        Access::StateTransitions::INSTRUCTION
      elsif offered.include?(Access::StateTransitions::RECEIPT)
        Access::StateTransitions::RECEIPT
      end
    end

    def delivery_retrieval_callout(delivery, data_stream)
      # Historique presque plein : inviter à télécharger contredirait des liens grisés, l'annonce
      # dit déjà quoi faire.
      return if delivery.history_nearly_full?

      states = Access::StateTransitions.withheld_until_retrieved(delivery, data_stream)
      return if states.empty?

      render "portail/deliveries/retrieval_callout", delivery:, states:
    end

    # Sans flux lisible, pas de champ : une réponse ne part que sur un accord explicite du flux.
    def delivery_accepts_attachment?(delivery, data_stream)
      data_stream.present? && data_stream.v1.allows_attachment_from?(delivery.state)
    end

    def delivery_accepts_message?(data_stream)
      data_stream.present? && data_stream.v1.allows_message_with_state_change?
    end

    # L'extension parle à l'agent mieux que le type ; un type sans extension connue reste tel quel.
    def delivery_attachment_formats(v1_attachment_rules)
      v1_attachment_rules.attachment_content_types.map { |type|
        Rack::Mime::MIME_TYPES.key(type)&.delete_prefix(".")&.upcase || type
      }.join(", ")
    end

    def delivery_state_badge(delivery)
      tag.p(delivery_state(delivery),
        class: ["fr-badge", STATE_BADGES[delivery.state]].compact)
    end

    # Le même badge, dans une phrase : petit, et en ligne.
    def delivery_state_inline_badge(state)
      tag.span(delivery_state_label(state), class: ["fr-badge", "fr-badge--sm", STATE_BADGES[state]].compact)
    end

    def delivery_transmitted_at(delivery) = delivery_time(delivery.transmitted_at)

    def delivery_updated_at(delivery) = delivery_time(delivery.updated_at)

    # Format court, pour la liste : elle tient à côté du menu des états sans défilement.
    def delivery_list_time(value) = value ? l(value, format: :list) : MISSING

    # Le code reste, après un tiret : c'est lui qui sert au support. Sans nom, le code seul, jamais
    # une ligne vide ni une page en moins.
    def data_stream_label(code, name)
      name ? "#{name} – #{code}" : code
    end

    # Le nom seul là où le flux se répète d'une ligne à l'autre, listes, filtres et agents : le code
    # reste au détail et sur les abonnements, que le support relève. Sans nom, le code, jamais une
    # ligne vide.
    def data_stream_name(code, name) = name || code

    # Le nom puis l'adresse, ce qui manque en moins. Jamais vide : masquer la ligne cacherait que
    # l'information manque.
    def delivery_applicant_lines(delivery)
      applicant = delivery.applicant
      [applicant&.full_name, applicant&.email].compact_blank.presence || [t("portail.deliveries.show.applicant_unset")]
    end

    def delivery_attachment_state(attachment)
      tag.p(t("portail.deliveries.attachment_states.#{attachment.state}", default: MISSING),
        class: ["fr-badge", "fr-badge--sm", ATTACHMENT_BADGES[attachment.state]].compact)
    end

    def delivery_attachment_name(attachment)
      attachment.filename.presence || Delivery::Attachment::FALLBACK_FILENAME
    end

    # Une pièce du service instructeur n'a pas de type métier.
    def delivery_attachment_kind(attachment) = attachment.kind.presence || MISSING

    # Le lien quand la pièce se remet, sinon son état, qui est la raison. Une pièce ajoutée
    # ensuite s'adresse comme une pièce du dépôt : l'événement qui la porte ne regarde pas l'agent.
    # RGAA : le nom accessible porte la pièce, un même intitulé par ligne ne suffisant pas. Le nom
    # du fichier vient après le texte visible, que le nom accessible doit contenir d'un bloc.
    def delivery_attachment_access(attachment, delivery)
      return delivery_attachment_state(attachment) unless attachment.state_received?

      label = safe_join([t("portail.deliveries.attachments.download"),
        tag.span(", #{delivery_attachment_name(attachment)}", class: "fr-sr-only")])
      # Historique presque plein : un téléchargement y ajouterait un événement. Le DSFR désactive un
      # lien en lui ôtant son `href`, `role` et `aria-disabled` le disant aux lecteurs d'écran.
      if delivery.history_nearly_full?
        return tag.a(label, class: "fr-link fr-link--download delivery-download-link", role: "link",
          aria: {disabled: true})
      end

      link_to teledossier_piece_path(delivery.id, attachment.id),
        class: "fr-link fr-link--download delivery-download-link",
        # Surtout pas `download` : il enregistrerait la réponse quelle qu'elle soit, page d'erreur
        # comprise. `turbo: false` : Turbo ne sait pas suivre une réponse qui n'est pas du HTML.
        data: download_wait_link_data(kind: "piece", name: delivery_attachment_name(attachment),
          byte_size: attachment.byte_size) do
        label
      end
    end

    # L'agent sait avant le clic combien de pièces reçues, et sur quel total. La taille est tue :
    # on connaît la somme de celles des pièces, pas la taille compressée.
    def delivery_archive_access(delivery)
      return if delivery.all_received_attachments.none?

      render "portail/deliveries/archive_access", delivery:, label: delivery_archive_label(delivery),
        complete: delivery_archive_complete?(delivery)
    end

    # Ce que la fenêtre d'attente dit de l'archive : son contenu, et la somme des tailles des pièces
    # reçues, inconnue dès qu'une manque. La taille compressée, elle, ne se sait qu'à la fin.
    def delivery_archive_wait_data(delivery)
      received = delivery.all_received_attachments
      sizes = received.map(&:byte_size)
      download_wait_link_data(kind: "archive",
        name: t("portail.download_wait.archive_name", count: received.size),
        byte_size: (sizes.sum unless sizes.include?(nil)))
    end

    def delivery_archive_label(delivery)
      received = delivery.all_received_attachments.size
      if delivery_archive_complete?(delivery)
        t("portail.deliveries.archives.download.complete", count: received)
      else
        t("portail.deliveries.archives.download.partial", count: received, total: delivery.all_attachments.size)
      end
    end

    # Déclarative tant que la pièce n'est pas reçue : approximative vaut mieux qu'absente.
    def delivery_attachment_size(attachment)
      return MISSING if attachment.byte_size.blank?

      number_to_human_size(attachment.byte_size)
    end

    # Rendu sur le seul chemin réussi : la frontière a déjà refusé toute date illisible.
    def delivery_period_label(criteria)
      from = criteria.transmitted_from && l(Date.iso8601(criteria.transmitted_from))
      to = criteria.transmitted_to && l(Date.iso8601(criteria.transmitted_to))
      if from && to
        t("portail.deliveries.active_filters.between", from: from, to: to)
      elsif from
        t("portail.deliveries.active_filters.from", from: from)
      else
        t("portail.deliveries.active_filters.to", to: to)
      end
    end

    private

    def delivery_archive_complete?(delivery) = delivery.all_received_attachments.size == delivery.all_attachments.size

    # Format long : le jour et l'année situent une transmission relue des semaines après.
    def delivery_time(value) = value ? l(value, format: :long) : MISSING
  end
end
