# frozen_string_literal: true

module Portail
  # Le formulaire de réglages d'un abonnement : l'état de réception voulu et le canal, partis de
  # l'abonnement lu, qui reste tel que l'amont l'a servi. Ne porte que la saisie ; ce qui part à
  # l'amont se dit dans les mots de la lecture (`changed_settings`).
  class SubscriptionSettingsForm
    include ActiveModel::Model
    include ActiveModel::Attributes

    # L'état de réception : lit, lira à une date future, ne lit pas.
    ACTIVATIONS = %w[reading scheduled off].freeze
    # Jusqu'où une activation se planifie.
    SCHEDULING_WINDOW = 12.months

    attribute :activation, :string
    attribute :activation_date, :date
    attribute :access_mode, :string

    attr_reader :subscription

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

    # Sans saisie, le formulaire montre l'état lu.
    def initialize(subscription:, **input)
      @subscription = subscription
      super(activation: served_activation, activation_date: served_activation_date,
            access_mode: subscription.access_mode, **input)
    end

    # Un canal vide n'en est pas un : le formulaire n'envoie rien quand aucun n'est coché.
    def access_mode=(value)
      super(value.presence)
    end

    # Les états de réception permis depuis l'état lu : la date d'un abonnement qui lit déjà ne se
    # change pas.
    def activation_options = subscription.read_package ? %w[reading off] : ACTIVATIONS

    # Le dernier jour qu'une activation planifiée peut choisir.
    def latest_activation_date = Time.zone.today + SCHEDULING_WINDOW

    def access_mode_changed? = access_mode != subscription.access_mode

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
      changes
    end

    private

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
