# frozen_string_literal: true

module Portail
  # Le formulaire de réglages d'un abonnement : l'état de réception voulu, le canal, l'éditeur délégué et les
  # courriels de télédossiers, partis du détail lu, qui reste tel que l'amont l'a servi. Ne porte que la saisie ; ce
  # qui part à l'amont se dit dans les mots de la lecture (`changed_settings`).
  class SubscriptionSettingsForm
    include ActiveModel::Model
    include ActiveModel::Attributes
    include ActiveModel::Attributes::Normalization

    # L'état de réception : lit, lira à une date future, ne lit pas.
    ACTIVATIONS = %w[reading scheduled off].freeze
    # Jusqu'où une activation se planifie.
    SCHEDULING_WINDOW = 12.months
    # Douze adresses au plus : elles tiennent largement dans le champ de 10 000 caractères où hub-api les joint
    # par « ; ».
    RECIPIENTS_MAX = 12
    RECIPIENT_SEPARATORS = /[\s,;]+/

    attribute :activation, :string
    attribute :activation_date, :date
    attribute :access_mode, :string
    attribute :notification_frequency, :string
    attribute :notification_recipients
    # L'identifiant d'un éditeur (Portail::Editor#key), jamais décomposé : il se retrouve parmi les options.
    attribute :editor, :string

    # Un champ vide vaut absence : le formulaire n'envoie rien quand aucun canal n'est coché, et « Non renseigné »
    # n'est pas un éditeur.
    normalizes :access_mode, :editor, with: -> { it.presence }
    # Le champ caché vide qui dit « liste vidée » n'est pas une adresse. `to_s` : un corps JSON peut envoyer un
    # nombre, que le contrôle de format refuse.
    normalizes :notification_recipients, with: ->(addresses) { Array(addresses).map { it.to_s.strip }.compact_blank }

    attr_reader :subscription_detail

    validates :activation, inclusion: {in: ->(form) { form.activation_options }}
    # Une activation « aujourd'hui » se choisit par `reading`. Seule une date saisie se juge : celle d'une
    # planification faite hors du portail, à une heure du jour même, ne bloque pas un autre réglage.
    validates :activation_date, presence: true, if: :scheduling?
    with_options if: -> { scheduling? && (activation_changed? || activation_date_changed?) } do
      validates :activation_date, comparison: {greater_than: -> { Time.zone.today }, allow_nil: true}
      validate :activation_date_within_scheduling_window
    end
    # Lire, maintenant ou plus tard, exige un canal ; un canal choisi ne se retire pas.
    validates :access_mode, inclusion: {in: Subscription::ACCESS_MODES},
      unless: -> { access_mode.nil? && !channel_required? }
    # Seul ce qui part se contrôle : une adresse ancienne non conforme ne bloque pas un autre réglage. Ce qui
    # part, en revanche, part entier, et hub-api contrôle chaque adresse quelle que soit la fréquence.
    with_options if: :notifications_changed? do
      validates :notification_frequency, inclusion: {in: Subscription::DeliveryEmailConfiguration::FREQUENCIES}
      validates :notification_recipients, presence: true, unless: :emails_off?
      validate :notification_recipients_well_formed
    end
    # En mode API, quelqu'un consomme toujours : un éditeur se remplace, il ne se retire pas, et un abonnement
    # sans éditeur proposé pour la démarche n'enregistre rien tant qu'il n'en a pas choisi un.
    validates :editor, presence: true, if: :api_access?
    validate :editor_proposed, if: -> { api_access? && editor.present? }

    # Sans saisie, le formulaire montre l'état lu. Le texte du champ des adresses, envoyé sans JavaScript ou
    # collé, s'ajoute à la liste.
    def initialize(subscription_detail:, proposed_editors:, notification_recipients_input: nil, **input)
      @subscription_detail = subscription_detail
      @proposed_editors = proposed_editors
      @typed_recipients = notification_recipients_input.to_s.split(RECIPIENT_SEPARATORS).compact_blank
      super(activation: served_activation, activation_date: served_activation_date,
            access_mode: subscription.access_mode, notification_frequency: served_emails.frequency,
            notification_recipients: served_emails.recipients, editor: current_editor&.key, **input)
      self.notification_recipients = notification_recipients + typed_recipients
    end

    def subscription = subscription_detail.subscription

    # Les états de réception permis depuis l'état lu : la date d'un abonnement qui lit déjà ne se
    # change pas.
    def activation_options = subscription.read_package ? %w[reading off] : ACTIVATIONS

    # Le dernier jour qu'une activation planifiée peut choisir.
    def latest_activation_date = Time.zone.today + SCHEDULING_WINDOW

    def access_mode_changed? = access_mode != subscription.access_mode

    # Ni l'ordre ni la casse ne changent une liste : hub-api stocke les adresses en minuscules.
    def notifications_changed?
      notification_frequency != served_emails.frequency ||
        comparable(notification_recipients) != comparable(served_emails.recipients)
    end

    def emails_off? = notification_frequency == Subscription::DeliveryEmailConfiguration::NO_EMAIL

    def api_access? = access_mode == Subscription::API_ACCESS

    def editor_options = proposed_editors

    def current_editor?(editor) = editor.key == current_editor&.key

    # Une valeur hors des options ne se réaffiche pas : le navigateur montrerait la première, que l'envoi
    # suivant désignerait sans choix explicite.
    def selected_editor_key
      return editor if editor_options.any? { it.key == editor }

      current_editor&.key
    end

    # Hors mode API, la gem ne sert pas l'éditeur que hub-api conserve : le retour en API le choisit de nouveau.
    def editor_unset? = current_editor.nil?

    # Seul l'éditeur d'un abonnement en mode API compte : hub-api refuse d'en désigner un autrement.
    def editor_changed? = api_access? && editor.present? && editor != current_editor&.key

    def chosen_editor = proposed_editors.find { it.key == editor }

    # Une saisie refusée se réaffiche comme le navigateur l'aurait laissée : une adresse tapée invalide, déjà
    # retenue ou au-delà du maximum reste dans le champ, où elle se corrige sans JavaScript ; les autres font des tags.
    def recipient_tags = placed_recipients.first

    def recipient_input = placed_recipients.last.join(", ")

    # Chaque message des adresses, avec ce qu'il juge : le navigateur retire un message du champ (`field`) à la
    # saisie suivante, celui d'une adresse retenue (`tag`) avec elle, celui de la liste (`list`) dès qu'elle change.
    # Le maximum dépassé par une adresse tapée se dit sur le champ, comme dans le navigateur.
    def recipient_messages
      errors.where(:notification_recipients).map do |error|
        address = error.options[:address]
        place = if address.nil? then (error.type == :too_many && recipient_input.present?) ? :field : :list
        elsif placed_recipients.last.include?(address) then :field
        else :tag
        end
        [error.full_message, place, (address if place == :tag)]
      end
    end

    # Le message d'une adresse refusée, l'adresse à placer : le navigateur dit ses refus dans ces mots.
    def recipient_message_template(kind)
      ActiveModel::Error.new(self, :notification_recipients, kind, address: "%{address}", count: RECIPIENTS_MAX).full_message
    end

    # Ce que la saisie fait de la réception, pour le dire : activated, scheduled (date nouvelle ou
    # déplacée), cancelled (activation planifiée annulée) ou deactivated ; nil si elle n'y touche pas.
    def activation_change
      return unless changed_settings.key?(:read_package)

      case activation
      when "reading" then :activated
      when "scheduled" then :scheduled
      else (served_activation == "scheduled") ? :cancelled : :deactivated
      end
    end

    # Les réglages à envoyer à l'amont, dans les mots de la lecture : seulement ce que la saisie a
    # changé. read_package et read_package_from partent ensemble, l'amont refusant l'un sans l'autre.
    def changed_settings
      changes = {}
      changes.merge!(activation_settings) if activation_changed? || (scheduling? && activation_date_changed?)
      changes[:access_mode] = access_mode if access_mode_changed?
      if notifications_changed?
        changes[:delivery_email_configuration] = Subscription::DeliveryEmailConfiguration.new(
          frequency: notification_frequency, recipients: notification_recipients
        )
      end
      if editor_changed?
        changes[:delegation] = Subscription::Delegation.new(editor_siret: chosen_editor.siret,
          editor_insee_code: chosen_editor.insee_code, editor_name: chosen_editor.name)
      end
      changes
    end

    private

    attr_reader :proposed_editors, :typed_recipients

    def served_emails = subscription_detail.delivery_email_configuration

    # L'éditeur servi, parmi ceux proposés pour la démarche : un autre, venu du V1 hors de la correspondance ou
    # devenu inactif au référentiel, ne se garde pas.
    def current_editor
      delegation = subscription_detail.delegation
      delegation && proposed_editors.find do
        it.siret == delegation.editor_siret && it.insee_code == delegation.editor_insee_code
      end
    end

    def editor_proposed
      errors.add(:editor, :inclusion) if chosen_editor.nil?
    end

    def comparable(addresses) = addresses.map(&:downcase).sort

    def served_activation
      if subscription.read_package then "reading"
      elsif subscription.scheduled_activation? then "scheduled"
      else "off"
      end
    end

    def served_activation_date
      subscription.read_package_from.in_time_zone.to_date if subscription.scheduled_activation?
    end

    def activation_changed? = activation != served_activation

    def activation_date_changed? = activation_date != served_activation_date

    def scheduling? = activation == "scheduled"

    def channel_required? = activation != "off" || subscription.access_mode.present?

    def activation_date_within_scheduling_window
      return if activation_date.nil? || activation_date <= latest_activation_date

      errors.add(:activation_date, :too_far, latest: I18n.l(latest_activation_date, format: :day))
    end

    def notification_recipients_well_formed
      notification_recipients.grep_v(URI::MailTo::EMAIL_REGEXP).each do |address|
        errors.add(:notification_recipients, :invalid, address:)
      end
      duplicated_recipients.each { errors.add(:notification_recipients, :taken, address: it) }
      return if notification_recipients.size <= RECIPIENTS_MAX

      errors.add(:notification_recipients, :too_many, count: RECIPIENTS_MAX)
    end

    # Chaque adresse répétée, nommée comme à sa dernière saisie.
    def duplicated_recipients
      notification_recipients.group_by(&:downcase).values.filter_map { it.last if it.size > 1 }
    end

    def placed_recipients
      @placed_recipients ||= begin
        tags = notification_recipients.take(notification_recipients.size - typed_recipients.size)
        input = []
        typed_recipients.each do |address|
          kept = address.match?(URI::MailTo::EMAIL_REGEXP) && tags.none? { it.casecmp?(address) } && tags.size < RECIPIENTS_MAX
          (kept ? tags : input) << address
        end
        [tags, input]
      end
    end

    # Lire maintenant : l'amont date l'activation à l'instant. Planifier : minuit, heure de Paris, du
    # jour choisi.
    def activation_settings
      case activation
      when "reading" then {read_package: true, read_package_from: nil}
      when "scheduled" then {read_package: false, read_package_from: activation_date.in_time_zone}
      else {read_package: false, read_package_from: nil}
      end
    end
  end
end
