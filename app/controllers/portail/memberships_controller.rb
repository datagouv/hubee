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

    private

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
  end
end
