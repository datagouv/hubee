# frozen_string_literal: true

module Portail
  class MembershipsController < Portail::BaseController
    # Un membre n'a pas à faire lire la base ni appeler l'amont pour une 404.
    before_action :require_local_administrator
    # L'ajout d'un agent est sensible : une réauthentification faite pour cette organisation, qui vaut
    # encore à l'envoi. Sans elle, l'administrateur part la faire et revient sur le formulaire. Sans marge :
    # celle de la page ne sert qu'à lui laisser le temps de remplir.
    requires_reauthentication :agent_addition, only: :create,
      subject: -> { current_membership.organization_link_id }, return_to: -> { new_agent_path }
    # Avant le garde : on ne part pas se réauthentifier pour un agent qu'on ne pourra pas modifier.
    before_action :set_membership, only: %i[show edit update]
    # La modification aussi, sur la même règle : la réauthentification sert 15 minutes, pour plusieurs agents d'affilée.
    requires_reauthentication :agent_update, only: :update,
      subject: -> { current_membership.organization_link_id }, return_to: -> { edit_agent_path(@membership) }

    def index
      # Le tableau `[:portail, …]` désigne Portail::MembershipPolicy : le modèle est ::Membership.
      authorize [:portail, Membership]

      # NULL en dernier, l'ordre par défaut de PostgreSQL : un agent sans nom ne passe pas devant.
      @memberships = policy_scope([:portail, Membership])
        .joins(:agent).includes(:agent, :data_stream_accesses)
        .order("agents.last_name", "agents.first_name", "agents.email")

      result = Memberships::Index.call(membership: current_membership)
      @data_stream_names = result.data_stream_names
      @subscribed_data_stream_codes = result.subscribed_data_stream_codes
      @api_only_data_stream_codes = result.api_only_data_stream_codes
      @portal_data_stream_codes = result.portal_data_stream_codes
    end

    # Sans garde : la page dit elle-même où en est l'administrateur. Verrouillée, elle ne lit pas l'amont.
    def new
      @membership = current_membership.organization_link.memberships.build(role: "member")
      authorize [:portail, @membership]

      @addition = addition_status(margin: 5.minutes)
      read_subscriptions if @addition.unlocked?
    end

    def create
      @membership = current_membership.organization_link.memberships.build(membership_params)
      authorize [:portail, @membership]
      return unless read_subscriptions

      @data_stream_scope = data_stream_scope
      result = Memberships::Create.call(membership: @membership, subscriptions: @subscriptions,
        data_stream_scope: @data_stream_scope, actor: current_agent, request_id: request.request_id)
      return redirect_to(agents_path, notice: t(".added", email: @membership.email)) if result.success?

      # Les erreurs sont sur le rattachement, que le formulaire ré-affiche avec la saisie.
      @addition = addition_status
      render :new, status: :unprocessable_content
    end

    # La fiche porte la confirmation avec ProConnect, comme celle d'un abonnement : verrouillée, elle propose
    # le départ, débloquée, le formulaire. Les noms des flux viennent de l'amont ; sans lui, les codes.
    def show
      authorize [:portail, @membership]

      @data_streams = Memberships::Index.call(membership: current_membership)
      @modification = modification_status(margin: 5.minutes)
    end

    # Sans garde : sans confirmation, retour à la fiche, qui la propose, sans lire l'amont.
    def edit
      authorize [:portail, @membership]

      @modification = modification_status(margin: 5.minutes)
      return redirect_to_confirmation unless @modification.unlocked?

      read_access
    end

    # Le rôle, les habilitations et l'état actif de son propre rattachement ne sont pas seulement absents du
    # formulaire : envoyés quand même, la requête est refusée sans rien écrire.
    def update
      authorize [:portail, @membership]
      authorize [:portail, @membership], :update_access? if access_submitted?
      return if access_editable? && !read_subscriptions

      @data_stream_scope = data_stream_scope
      result = Memberships::Update.call(membership: @membership, attributes: update_params,
        data_stream_codes: (submitted_data_stream_codes if access_editable?), data_stream_scope: @data_stream_scope,
        subscriptions: @subscriptions, actor: current_agent, request_id: request.request_id)
      if result.success?
        return redirect_to(agent_path(@membership), notice: t(".updated", name: helpers.membership_full_name(@membership)),
          status: :see_other)
      end

      @membership.errors.add(:base, t(".last_local_administrator")) if result.error == :last_local_administrator
      @modification = modification_status
      read_own_access unless access_editable?
      render :edit, status: :unprocessable_content
    end

    private

    # Hors périmètre ou inconnu, la même 404 : seul le journal les sépare.
    def set_membership
      @membership = policy_scope([:portail, Membership]).includes(:agent, :data_stream_accesses).find_by(id: params[:id])
      refuse_access if @membership.nil?
    end

    def access_editable? = policy([:portail, @membership]).update_access?

    def access_submitted?
      fields = params[:membership]
      params.key?(:data_stream_scope) ||
        (fields.is_a?(ActionController::Parameters) && fields.keys.intersect?(%w[role active data_stream_codes]))
    end

    def submitted_fields
      @submitted_fields ||= params.expect(membership: [:job_title, :phone_number, :mobile_phone_number,
        *([:role, :active, data_stream_codes: []] if access_editable?)])
    end

    def update_params
      attributes = submitted_fields.except(:data_stream_codes)
      unless attributes[:active].nil? || attributes[:active].in?(%w[true false])
        raise ActionController::BadRequest, "membership[active] must be true or false"
      end
      attributes.to_h
    end

    # Ni flux ni étendue : l'envoi ne touche pas aux habilitations (nil). Le modèle lève sur un code qui n'est
    # pas une chaîne, qu'un envoi JSON peut porter.
    def submitted_data_stream_codes
      return unless submitted_fields.key?(:data_stream_codes) || params.key?(:data_stream_scope)

      submitted_fields.fetch(:data_stream_codes, []).grep(String)
    end

    def read_access = access_editable? ? read_subscriptions : read_own_access

    def read_own_access
      @own_access = Memberships::Index.call(membership: current_membership)
    end

    def modification_status(margin: 0.seconds)
      reauthentication_status(:agent_update, current_membership.organization_link_id, margin:)
    end

    def membership_params
      params.expect(membership: [:email, :role, :job_title, :phone_number, :mobile_phone_number, data_stream_codes: []])
    end

    # L'étendue des flux d'un administrateur local, hors du rattachement : ce n'est pas un attribut, elle juge
    # seulement les codes. Absente quand le navigateur ne l'envoie pas ; toute autre valeur aussi.
    def data_stream_scope = params[:data_stream_scope].presence_in(%w[all some])

    # Les flux proposés, et ceux que l'envoi accepte, sont ceux de l'organisation : relus à chaque requête.
    # Faux quand l'amont ne répond pas : la page d'indisponibilité est rendue, rien n'est écrit.
    def read_subscriptions
      result = Subscriptions::Index.call(membership: current_membership)
      return @subscriptions = result.subscriptions if result.success?

      unavailable
      false
    end

    def addition_status(margin: 0.seconds)
      reauthentication_status(:agent_addition, current_membership.organization_link_id, margin:)
    end

    # Le refus ou la panne d'un départ vers ProConnect, revenu sur le formulaire, passe avant : c'est lui qui
    # dit ce qui s'est passé.
    def redirect_to_confirmation
      redirect_to agent_path(@membership), alert: flash[:alert] || t("portail.memberships.edit.confirmation_required")
    end
  end
end
