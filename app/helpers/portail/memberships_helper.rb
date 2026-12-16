# frozen_string_literal: true

module Portail
  # Les champs d'un rattachement dans la liste des agents, une méthode par champ avec son repli.
  module MembershipsHelper
    include Portail::DeliveriesHelper

    # Le nom de famille d'abord, comme le tri, et en capitales pour qu'on ne le prenne pas pour
    # un prénom. Les capitales ne valent qu'à l'affichage : la donnée garde sa casse. Il mène à la fiche de
    # l'agent, comme le nom d'un abonnement ; à défaut, l'adresse, pour que le lien dise qui. Sans
    # préchargement : la fiche lit l'amont.
    #
    # Un rattachement désactivé reste listé, un badge sous le nom : l'administrateur local sait pourquoi
    # l'agent n'entre plus, et pourquoi il ne peut pas l'ajouter de nouveau. Sous le nom plutôt qu'à côté
    # du rôle : c'est la colonne qu'on parcourt, et le statut ne se lit pas comme un second rôle.
    def membership_agent_name(membership)
      agent = membership.agent
      name = [agent.last_name&.upcase, agent.first_name].compact_blank.join(" ").presence || agent.email
      name = link_to(name, agent_path(membership), class: "fr-link", data: {turbo_prefetch: false})
      return name if membership.active?

      # Un saut de ligne : le badge du DSFR est en ligne, et collerait au nom.
      safe_join([name, tag.br, tag.p(t("portail.memberships.deactivated"),
        class: "fr-badge fr-badge--sm fr-badge--error fr-badge--no-icon fr-mt-1v")])
    end

    # Dans l'ordre de la phrase, l'adresse à défaut de nom.
    def membership_full_name(membership) = agent_full_name(membership.agent) || membership.agent.email

    # Le tiret de la liste à défaut de nom : l'adresse se lit déjà à côté.
    def membership_name(membership) = agent_full_name(membership.agent) || MISSING

    # Enregistré, la forme qu'on saisit à l'ajout ; saisi, tel qu'envoyé.
    def membership_phone_input(membership, attribute)
      if membership.new_record? || membership.attribute_changed?(attribute)
        return membership.read_attribute_before_type_cast(attribute)
      end

      PhoneNumber.national(membership.public_send(attribute))
    end

    # Sans repli : l'adresse est obligatoire, c'est elle qui résout l'agent à la connexion.
    def membership_email(membership) = membership.agent.email

    def membership_job_title(membership) = membership.job_title.presence || MISSING

    # Dans la liste et sur la fiche, la forme du formulaire.
    def membership_national_phone_number(membership, attribute) = PhoneNumber.national(membership.public_send(attribute)) || MISSING

    # Des couleurs illustratives : un rôle n'est pas un état, et le vert, le rouge ou le bleu info
    # disent déjà des statuts dans le portail.
    ROLE_BADGE_COLORS = {
      Membership.roles.fetch(:member) => "fr-badge--blue-cumulus",
      Membership.roles.fetch(:local_administrator) => "fr-badge--purple-glycine"
    }.freeze

    def membership_role(membership)
      tag.p(t("portail.memberships.roles.#{membership.role}"),
        class: "fr-badge fr-badge--sm #{ROLE_BADGE_COLORS.fetch(membership.role)}")
    end

    def membership_every_data_stream?(membership) = Access::DataStreamPerimeter.unrestricted?(membership)

    # Le rôle enregistré, et non celui qu'une saisie refusée a pu choisir.
    def membership_member_in_database?(membership)
      membership.persisted? && membership.role_in_database == Membership.roles.fetch(:member)
    end

    def membership_role_rights
      safe_join(Membership.roles.each_key.map do |role|
        safe_join([tag.strong(t("portail.memberships.roles.#{role}")), " : ", t("portail.memberships.role_rights.#{role}")])
      end, tag.br)
    end

    # Le statut d'un flux proposé à l'habilitation, dans sa case et dans la note qui l'explique : un badge
    # neutre, qui se repère sans alerter. `status` : :channel_undecided ou :not_in_force ; `spaced` : un
    # blanc avant le badge, qui suit le nom dans la case.
    def data_stream_status_badge(status, spaced: false)
      tag.span(t("portail.memberships.form.data_stream_statuses.#{status}"),
        class: class_names("fr-badge fr-badge--sm", "fr-ml-1w" => spaced))
    end

    def membership_last_signed_in_at(membership)
      return t("portail.memberships.never_signed_in") if membership.last_signed_in_at.nil?

      l(membership.last_signed_in_at, format: :long)
    end

    def membership_last_connection(membership)
      signed_in_at = membership.last_signed_in_at
      return t("portail.memberships.last_connection.never") if signed_in_at.nil?

      t("portail.memberships.last_connection.at", date: l(signed_in_at.to_date, format: :day), time: l(signed_in_at, format: :hour))
    end

    def membership_access(membership)
      tag.p(t("portail.memberships.access.#{membership.active?}"),
        class: "fr-badge fr-badge--sm #{membership.active? ? "fr-badge--success" : "fr-badge--error"}")
    end

    # Au-delà, le reste se déplie : une cellule de douze tags étirait la ligne de l'agent.
    VISIBLE_DATA_STREAMS = 5

    # Un administrateur local sans habilitation voit les flux que l'organisation reçoit par le portail,
    # comme le filtre de ses télédossiers : son périmètre réel, sans les flux par l'API, qui ne lui
    # ouvrent rien. `portal_codes` nil : les abonnements n'ont pas pu être lus, la règle reste dite, et
    # le lien vers les abonnements dit lesquels. Un membre sans habilitation ne voit rien (cas qui ne
    # s'enregistre pas, gardé en défense). `subscribed_codes` nil : on n'accuse pas une habilitation
    # qu'on n'a pas vérifiée. Des tags au nom seul : ils passent à la ligne dans la cellule au lieu
    # d'étirer la ligne, et les flux se répètent d'un agent à l'autre.
    def membership_data_streams(membership, names:, subscribed_codes:, api_only_codes:, portal_codes:)
      if Access::DataStreamPerimeter.unrestricted?(membership)
        return all_data_streams_link if portal_codes.nil?
        return t("portail.memberships.data_streams.none") if portal_codes.empty?

        return data_stream_tags(membership, portal_codes, names) { |name, _code| tag.p(name, class: "fr-tag") }
      end
      return t("portail.memberships.data_streams.none") if Access::DataStreamPerimeter.none?(membership)

      data_stream_tags(membership, membership.data_stream_codes, names) do |name, code|
        data_stream_tag(name, code, subscribed_codes, api_only_codes)
      end
    end

    private

    def agent_full_name(agent) = [agent.first_name, agent.last_name].compact_blank.join(" ").presence

    def all_data_streams_link
      link_to(t("portail.memberships.data_streams.all"), abonnements_path,
        class: "fr-link fr-link--sm", aria: {label: t("portail.memberships.data_streams.all_label")})
    end

    # Rangés par nom, sans accent ni casse ; au-delà de VISIBLE_DATA_STREAMS, le reste dans un repli DSFR
    # que son bouton déplie. Un identifiant par rattachement : plusieurs replis sur la page. Le bouton
    # sous la liste entière, pour que les flux dépliés suivent les cinq premiers ; ses deux libellés, et
    # celui que montre l'état porté par `aria-expanded` (application.css) : déplié, il propose de réduire.
    def data_stream_tags(membership, codes, names)
      named = codes.map { |code| [code, data_stream_name(code, names[code])] }
        .sort_by { |_code, name| I18n.transliterate(name).downcase }
      items = named.map { |code, name| tag.li(yield(name, code)) }
      visible, folded = items.first(VISIBLE_DATA_STREAMS), items.drop(VISIBLE_DATA_STREAMS)
      list = tag.ul(safe_join(visible), class: "fr-tags-group fr-tags-group--sm membership-data-streams")
      return list if folded.empty?

      id = "membership-data-streams-more-#{membership.id}"
      labels = safe_join([
        tag.span(t("portail.memberships.data_streams.more", count: folded.size), class: "membership-data-streams__more"),
        tag.span(t("portail.memberships.data_streams.less"), class: "membership-data-streams__less")
      ])
      safe_join([
        list,
        tag.div(tag.ul(safe_join(folded), class: "fr-tags-group fr-tags-group--sm membership-data-streams"),
          id:, class: "fr-collapse"),
        tag.button(labels, type: "button", class: "fr-btn fr-btn--tertiary-no-outline fr-btn--sm membership-data-streams__toggle",
          aria: {expanded: "false", controls: id})
      ])
    end

    # Un tag « par l'API » est dans la liste : celui d'une habilitation sur un flux que la structure ne reçoit que
    # par l'API. Un administrateur local sans habilitation n'en montre pas, il n'a pas de code ; abonnements
    # illisibles (`api_only_codes` nil), aucun tag ne le dit.
    def api_only_data_streams_listed?(memberships, api_only_codes:)
      return false if api_only_codes.blank?

      memberships.any? { it.data_stream_codes.intersect?(api_only_codes) }
    end

    # Hors abonnement, ou abonné seulement par l'API, le tag lui-même change d'allure : un badge à côté se
    # perdait parmi douze tags. Le texte le dit aussi, la couleur seule ne suffit pas. Par l'API, une
    # information et non une alerte : l'abonnement existe, ses télédossiers ne passent pas par le portail.
    def data_stream_tag(name, code, subscribed_codes, api_only_codes)
      return tag.p(name, class: "fr-tag") if subscribed_codes.nil?

      unless subscribed_codes.include?(code)
        return tag.p(t("portail.memberships.data_streams.unsubscribed", name:),
          class: "fr-tag fr-tag--icon-left fr-icon-warning-fill membership-data-streams__unsubscribed")
      end
      return tag.p(name, class: "fr-tag") unless Array(api_only_codes).include?(code)

      tag.p(t("portail.memberships.data_streams.api_only", name:),
        class: "fr-tag fr-tag--icon-left fr-icon-information-fill membership-data-streams__api")
    end
  end
end
