# frozen_string_literal: true

module Portail
  # Adresses publiques où l'agent trouve de l'aide : le support, à qui il écrit depuis toutes
  # les pages et que rappellent celles où il est bloqué, et le centre d'aide, offert sur toutes
  # les pages. Elles vivent ici plutôt que dans un contrôleur : c'est du contenu, pas du comportement.
  module SupportHelper
    SUPPORT_EMAIL = "support@hubee.numerique.gouv.fr"
    HELP_URL = "https://hubee.crisp.help/fr/"

    # Ce que seul l'agent peut dire, en tête du courriel pour qu'il le voie avant d'envoyer.
    AGENT_ENTRIES = %i[context screenshot].freeze
    # Les lignes du courriel, dans cet ordre.
    SUPPORT_REQUEST_FACTS = %i[message reason email organization siret data_stream editor delivery attachment
      time reference].freeze
    # Outlook n'ouvre plus un mailto de plus de 2 000 caractères : seuls ces faits ont une longueur libre.
    TRUNCATED_FACTS = %i[editor attachment].freeze
    TRUNCATED_LENGTH = 80

    def support_email = SUPPORT_EMAIL

    def help_url = HELP_URL

    # Un courriel au support prérempli de ce que le portail sait de la situation, que l'agent relit
    # avant l'envoi. La page passe ses faits ; un fait passé, même nil, remplace celui du socle.
    def support_mail_to(situation, text = support_email, **facts)
      mail_to(SUPPORT_EMAIL, text, subject: t("portail.support_requests.#{situation}.subject"),
        body: support_request_body(situation, support_request_base.merge(facts)))
    end

    private

    def support_request_base
      {time: Time.current, reference: request.request_id, **signed_in_agent_facts}
    end

    def signed_in_agent_facts
      membership = Current.membership
      return {} unless membership

      link = membership.organization_link
      {email: membership.agent.email,
       organization: t("portail.support_requests.signed_in_organization", siret: link.siret, insee_code: link.insee_code)}
    end

    def support_request_body(situation, facts)
      lines = SUPPORT_REQUEST_FACTS.filter_map do |key|
        value = support_request_fact(key, facts[key])
        "#{t("portail.support_requests.facts.#{key}")} : #{value}" if value.present?
      end
      entries = AGENT_ENTRIES.map do |key|
        "#{t("portail.support_requests.agent_entries.#{key}")} : #{t("portail.support_requests.to_fill")}"
      end
      [t("portail.support_requests.greeting"), t("portail.support_requests.#{situation}.intro"), entries.join("\n"),
        lines.join("\n")].join("\n\n")
    end

    # Une ligne par fait : un retour à la ligne dans un nom de pièce ne la coupe pas.
    def support_request_fact(key, value)
      return l(value, format: :support) if key == :time && value
      return value.to_s.squish.truncate(TRUNCATED_LENGTH) if TRUNCATED_FACTS.include?(key)

      value.to_s.squish
    end
  end
end
