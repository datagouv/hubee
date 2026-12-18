# frozen_string_literal: true

module Portail
  # Les champs d'un abonnement à l'écran, avec leur repli.
  module SubscriptionsHelper
    # nil : canal non renseigné, des abonnements inactifs en ont en production. Une valeur inconnue
    # n'arrive pas jusqu'ici, la gem la refuse. Le tiret sied à une colonne de liste ; le détail
    # passe son propre repli.
    def subscription_access_mode(subscription, missing: DeliveriesHelper::MISSING)
      return missing if subscription.access_mode.nil?

      t("portail.subscriptions.access_modes.#{subscription.access_mode}")
    end

    # Le nom vient du référentiel et peut manquer : le couple désigne alors l'éditeur.
    def subscription_editor_name(editor)
      editor.name.presence ||
        t("portail.subscriptions.show.editor_identifiers", siret: editor.siret, insee_code: editor.insee_code)
    end

    # Une valeur hors de la table n'arrive pas : la gem rend alors sa sentinelle `unknown`.
    def subscription_email_frequency(configuration)
      t("portail.subscriptions.email_frequencies.#{configuration.frequency}.label")
    end

    # Ce que la fréquence envoie, quand le libellé ne le dit pas déjà ; nil sinon.
    def subscription_email_frequency_hint(configuration)
      t("portail.subscriptions.email_frequencies.#{configuration.frequency}.hint", default: nil)
    end

    # Combien d'adresses seront prévenues. Le français met 0 au singulier : « aucune » se dit à part.
    def subscription_recipients_count(count)
      return t("portail.subscriptions.settings_form.recipients_count.zero") if count.zero?

      t("portail.subscriptions.settings_form.recipients_count", count:)
    end

    # Un identifiant de connexion à l'écran : de quoi le reconnaître, pas de quoi le recopier. Le
    # masque est fixe, il ne trahit pas la longueur ; la valeur entière ne sert qu'à la copie.
    def masked_credential(value) = "#{value.first(4)}••••••••"

    # Actif : l'organisation reçoit les télédossiers du flux (read_package). Une activation planifiée
    # se distingue d'un abonnement inactif par sa date, un abonnement jamais activé par l'invitation à le faire.
    def subscription_activity(subscription)
      if subscription.read_package
        tag.p(t("portail.subscriptions.activity.active"), class: "fr-badge fr-badge--sm fr-badge--success")
      elsif subscription.scheduled_activation?
        tag.p(t("portail.subscriptions.activity.scheduled", date: subscription_activation_day(subscription)),
          class: "fr-badge fr-badge--sm fr-badge--info")
      elsif subscription.awaiting_activation?
        tag.p(t("portail.subscriptions.activity.awaiting_activation"), class: "fr-badge fr-badge--sm fr-badge--warning")
      else
        tag.p(t("portail.subscriptions.activity.inactive"), class: "fr-badge fr-badge--sm")
      end
    end

    # Le jour, à Paris : une activation planifiée commence à minuit, heure de Paris.
    def subscription_activation_day(subscription) = l(subscription.read_package_from.in_time_zone.to_date, format: :day)
  end
end
