# frozen_string_literal: true

module Portail
  class SubscriptionsController < Portail::BaseController
    # Un membre n'a pas à faire appeler l'amont pour une 404.
    before_action :require_local_administrator
    # Les réglages ouvrent à l'organisation les télédossiers d'un flux : très sensibles. Le garde vérifie
    # la preuve sans la consommer ; `update` la consomme juste avant d'écrire, une fois la saisie valide
    # et non vide. Sans elle, l'administrateur part la faire et revient sur le formulaire.
    requires_reauthentication :subscription_settings, only: :update, consume: false,
      subject: -> { params[:id] }, return_to: -> { edit_abonnement_path(params[:id]) }
    # Après le garde : sans preuve, l'envoi part vers ProConnect sans lire l'amont.
    before_action :set_subscription, only: %i[show edit update]

    UPDATE_FAILURE_STATUSES = {refused: :conflict, unavailable: :service_unavailable}.freeze

    def index
      authorize Subscription

      result = Subscriptions::Index.call(membership: current_membership)

      unless result.success?
        # Rien à borner : aucune liste n'a été lue.
        skip_policy_scope
        @failure = result.error
        return
      end

      # La requête était bornée sur l'organisation ; le scope vérifie que l'amont l'a tenue.
      @subscriptions = policy_scope(result.subscriptions.by_data_stream_name,
        policy_scope_class: SubscriptionPolicy::Scope)
    end

    def show
      authorize @subscription
      @emails = @subscription_detail.delivery_email_configuration
      @delegation = @subscription_detail.delegation
      # Pour l'affichage seulement : chaque action reste gardée par sa preuve.
      @credentials_reauthentication = reauthentication_status(:credentials, @subscription.id)
      @settings_reauthentication = settings_reauthentication
    end

    def edit
      authorize @subscription
      @settings = SubscriptionSettingsForm.new(subscription: @subscription)
      @settings_reauthentication = settings_reauthentication
    end

    def update
      authorize @subscription
      @settings = SubscriptionSettingsForm.new(subscription: @subscription, **settings_params)

      # Ni une saisie invalide ni une saisie sans changement ne consomment la preuve. Un autre envoi qui
      # l'a prise entre le garde et ici renvoie vers ProConnect : une seule écriture par preuve.
      if @settings.invalid?
        render_edit :unprocessable_content
      elsif @settings.changed_settings.empty?
        redirect_to abonnement_path(@subscription.id), notice: t(".unchanged"), status: :see_other
      elsif consume_reauthentication!(:subscription_settings, @subscription.id)
        save_settings
      else
        start_settings_reauthentication
      end
    end

    private

    # Relu à chaque requête, borné sur le rattachement : la policy juge ensuite le rôle et l'organisation
    # servie, comme pour un télédossier. Introuvable ou amont en panne : la page d'erreur arrête la requête
    # avant l'action. Rien n'est servi, et `verify_authorized`, un `after_action`, ne tourne pas : pas de
    # `skip_authorization` ici, chaque action autorise ce qu'elle sert.
    def set_subscription
      result = Subscriptions::Show.call(membership: current_membership, id: params[:id])

      if result.success?
        @subscription_detail = result.subscription_detail
        @subscription = @subscription_detail.subscription
      else
        (result.error == :not_found) ? not_found : unavailable
      end
    end

    # Seuls l'état de réception et le canal se saisissent : les valeurs lues ne viennent jamais du navigateur.
    def settings_params
      params.expect(subscription: [:activation, :activation_date, :access_mode]).to_h.symbolize_keys
    end

    def save_settings
      result = Subscriptions::Update.call(membership: current_membership, settings: @settings,
        request_id: request.request_id)

      if result.success?
        redirect_to abonnement_path(@subscription.id), notice: settings_notice, status: :see_other
      elsif result.error == :not_found
        not_found
      else
        # La preuve est consommée : la page le dit en alerte et propose de se réauthentifier.
        @settings.errors.add(:base, update_failure_message(result))
        render_edit UPDATE_FAILURE_STATUSES.fetch(result.error)
      end
    end

    def settings_reauthentication = reauthentication_status(:subscription_settings, @subscription.id)

    def render_edit(status)
      @settings_reauthentication = settings_reauthentication
      render :edit, status:
    end

    def start_settings_reauthentication
      start_reauthentication(action: :subscription_settings,
        purpose: Access::Reauthentication.purpose(:subscription_settings, @subscription.id),
        return_to: edit_abonnement_path(@subscription.id))
    end

    # Ce qui a changé, dit depuis la saisie que l'amont vient d'accepter.
    def settings_notice
      messages = []
      if (change = @settings.activation_change)
        messages << t(".#{change}", date: @settings.activation_date&.then { l(it, format: :day) })
      end
      if @settings.access_mode_changed?
        messages << t(".access_mode", mode: t("portail.subscriptions.access_modes.#{@settings.access_mode}"))
      end
      messages.join(" ")
    end

    def update_failure_message(result)
      return t(".unavailable") if result.error == :unavailable

      t(".refused.#{result.reason}", default: t(".refused.unknown"))
    end
  end
end
