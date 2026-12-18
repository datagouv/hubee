# frozen_string_literal: true

module Portail
  class SubscriptionsController < Portail::BaseController
    # L'état de chaque abonnement est à l'écran : le bandeau d'activation ferait doublon.
    without_activation_notice

    # Un membre n'a pas à faire appeler l'amont pour une 404.
    before_action :require_local_administrator
    # Avant le garde : l'action qu'il protège dépend de l'abonnement lu. Lu ici et réglé à l'envoi, l'état
    # peut changer entre-temps (un autre administrateur choisit le canal) : accepté.
    before_action :set_subscription, only: %i[show edit update]
    # Les réglages ouvrent à l'organisation les télédossiers d'un flux : très sensibles. Le garde vérifie
    # la preuve sans la consommer ; `update` la consomme juste avant d'écrire, une fois la saisie valide
    # et non vide. Sans elle, l'administrateur part la faire et revient sur le formulaire. L'activation
    # initiale d'un flux de SECOND_FACTOR_ACTIVATION_DATA_STREAMS ne demande que le second facteur, dont
    # la preuve ne se consomme pas.
    requires_reauthentication :subscription_settings, only: :update, consume: false, unless: :second_factor_activation?,
      subject: -> { params[:id] }, return_to: -> { edit_abonnement_path(params[:id]) }
    requires_reauthentication :subscription_activation, only: :update, if: :second_factor_activation?,
      subject: -> { params[:id] }, return_to: -> { edit_abonnement_path(params[:id]) }
    helper_method :recipient_suggestions, :second_factor_activation?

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
      @settings_reauthentication = settings_reauthentication
      # Sans preuve, la fiche propose la reconnexion, comme pour un agent : sur le bloc du bouton, avec une
      # information. Une reconnexion refusée ou abandonnée revient ici : son alerte s'affiche en haut de la fiche.
      unless @settings_reauthentication.unlocked?
        return redirect_to(abonnement_path(@subscription.id), alert: flash[:alert]) if flash[:alert]

        confirmation = @subscription.awaiting_activation? ? "activation_confirmation_required" : "confirmation_required"
        return redirect_to(abonnement_path(@subscription.id, anchor: "reglages"), flash: {info: t(".#{confirmation}")})
      end
      editors = proposed_editors(fresh: false)
      return unless editors

      @settings = SubscriptionSettingsForm.new(subscription_detail: @subscription_detail, proposed_editors: editors)
    end

    def update
      authorize @subscription
      # hub-api ne contrôle pas le statut de l'éditeur : l'enregistrement relit le référentiel, sans cache.
      return unless (editors = proposed_editors(fresh: true))

      @settings = SubscriptionSettingsForm.new(subscription_detail: @subscription_detail, proposed_editors: editors,
        **settings_params)

      # Ni une saisie invalide ni une saisie sans changement ne consomment la preuve. Un autre envoi qui
      # l'a prise entre le garde et ici renvoie vers ProConnect : une seule écriture par preuve.
      if @settings.invalid?
        render_edit :unprocessable_content
      elsif @settings.changed_settings.empty?
        redirect_to abonnement_path(@subscription.id), notice: t(".unchanged"), status: :see_other
      elsif second_factor_activation? || consume_reauthentication!(:subscription_settings, @subscription.id)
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

    # Faux quand le référentiel ne répond pas : la page d'indisponibilité est rendue.
    def proposed_editors(fresh:)
      referential = HubAPI::Editors.fetch(fresh:)
      return ProposedEditors.for(@subscription.data_stream_code, referential:) if referential

      unavailable
      false
    end

    # Seuls l'état de réception, le canal, l'éditeur et les courriels se saisissent : les valeurs lues ne viennent
    # jamais du navigateur.
    def settings_params
      params.expect(subscription: [:activation, :activation_date, :access_mode, :editor, :notification_frequency,
        :notification_recipients_input, notification_recipients: []]).to_h.symbolize_keys
    end

    # Lues par la vue, quand le formulaire s'affiche : la page verrouillée ne les demande pas.
    def recipient_suggestions
      RecipientSuggestions.for(current_membership.organization_link, @subscription.data_stream_code)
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
        @support_situation = result.reason if result.reason == :editor_not_found
        render_edit UPDATE_FAILURE_STATUSES.fetch(result.error)
      end
    end

    def settings_reauthentication = reauthentication_status(settings_action, @subscription.id)

    def settings_action = Access::Reauthentication.subscription_action(@subscription)

    def second_factor_activation? = settings_action == :subscription_activation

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
      messages << t(".editor", editor: helpers.subscription_editor_name(@settings.chosen_editor)) if @settings.editor_changed?
      messages << notifications_notice if @settings.notifications_changed?
      messages.join(" ")
    end

    def notifications_notice
      return t(".notifications_off") if @settings.emails_off?

      t(".notifications", count: @settings.notification_recipients.size,
        frequency: t("portail.subscriptions.email_frequencies.#{@settings.notification_frequency}.label"))
    end

    def update_failure_message(result)
      return t(".unavailable") if result.error == :unavailable

      t(".refused.#{result.reason}", default: t(".refused.unknown"))
    end
  end
end
