# frozen_string_literal: true

module API
  module Internal
    module V1
      class AgentsController < API::Internal::V1::BaseController
        # Ce que devient chaque refus d'un interactor : le champ où ranger son motif et le statut. Un refus qui
        # nomme une entrée (`on:`) se range sur elle, sur le form sinon.
        REFUSALS = {
          already_attached: {attribute: :email, status: :conflict},
          siret_already_attached: {attribute: :insee_code, status: :conflict},
          email_taken: {attribute: :email, status: :conflict},
          changed_meanwhile: {attribute: :data_stream_codes, status: :conflict},
          unknown_organization: {attribute: :siret, status: :unprocessable_content},
          not_subscribed: {attribute: :data_stream_codes, status: :unprocessable_content}
        }.freeze

        # Qui, chez le client, demande l'opération : un identifiant de personne ou de traitement
        # (`admin:<id>`, une adresse, `job:<nom>`…), recopié tel quel dans les traces. Un identifiant, pas un
        # texte : rien n'est nettoyé ni tronqué, la trace porte la valeur exacte ou l'écriture n'a pas lieu. Le
        # `+` laisse passer une adresse à sous-adresse (prenom.nom+hubee@…).
        ACTOR_FORMAT = /\A[A-Za-z0-9._:@+-]{1,255}\z/

        # Sans quoi Rails envelopperait lui-même un payload qui a oublié la clé `agent`.
        wrap_parameters false

        # L'autorisation passe avant la recherche : un client sans le droit reçoit 403 même sur un agent inconnu.
        before_action :authorize_agent
        # Un contrôle de la requête, comme le jeton et le droit : avant la recherche de l'agent et la lecture du
        # corps (cf. « Ordre des contrôles », docs/API.md), et valable pour une action sans interactor.
        before_action :require_declared_actor, only: %i[update]
        before_action :set_agent, only: %i[show update]
        rescue_from ActionController::ParameterMissing, with: :missing_envelope

        # La chaîne de requête seule : un corps de GET n'a pas à compter. Pagy compose les liens de l'en-tête Link
        # avec les paramètres que le form a validés.
        def index
          form = AgentSearchForm.from_query(request.query_parameters)
          result = Agents::Index.call(form:)
          return render json: form.error_details, status: :unprocessable_content unless result.success?

          link_request = {base_url: request.base_url, path: request.path, params: form.pagination_link_params}
          @pagy, @agents = pagy(result.agents, page: form.pagination[:page], request: link_request)
        end

        def show
        end

        def create
          form = AgentCreateForm.new(**agent_params, **source_info_param)
          result = Agents::Create.call(form:, api_client: current_api_client, request_id: request.request_id)

          if result.success?
            @membership = result.membership
            render :create, status: :created
          else
            render_refusal(form, Array(result.refusals))
          end
        end

        # Une mise à jour partielle : seul ce que la demande cite change. Lue dans le JSON brut, comme
        # les codes de flux de l'enregistrement : le form affecte la demande à l'agent et rend ses motifs.
        def update
          form = AgentUpdateForm.new(agent: @agent, payload: update_payload)
          result = Agents::Update.call(form:, api_client: current_api_client, request_id: request.request_id,
            declared_actor:)

          if result.success?
            @agent = result.agent
            render :show
          else
            render_refusal(result.form, Array(result.refusals))
          end
        end

        private

        def declared_actor = request.headers["X-Actor-Id"]

        def require_declared_actor
          return render_actor_refusal(:missing_actor) if declared_actor.blank?

          render_actor_refusal(:invalid_actor) unless declared_actor.match?(ACTOR_FORMAT)
        end

        def render_actor_refusal(error)
          render json: {error:, message: I18n.t("api.internal.v1.agents.#{error}")}, status: :bad_request
        end

        # Pundit juge la question de l'action : `index?`, `show?`, `create?` ou `update?`.
        def authorize_agent = authorize(:agent, policy_class: AgentPolicy)

        # Les rattachements, leur organisation et leurs flux d'un coup : la représentation les parcourt tous.
        def set_agent
          @agent = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(params[:id])
        end

        # Lu dans le JSON brut et non par params.expect, qui écarterait en silence une valeur mal typée (la
        # réponse dirait « rien ne change »), retirerait un élément de la liste en décalant les positions des
        # motifs, et refuserait en 400 une enveloppe vide. Seule une enveloppe absente est mal formée.
        def update_payload
          payload = raw_body["agent"]
          raise ActionController::ParameterMissing, :agent unless payload.is_a?(Hash)

          payload
        end

        def agent_params
          params.expect(agent: [
            :email, :first_name, :last_name, :civility,
            membership: [:siret, :insee_code, :role, :job_title, :phone_number, :mobile_phone_number]
          ]).to_h.deep_symbolize_keys.deep_merge(membership: data_stream_codes_param).merge(send_invitation_param)
        end

        # Lus dans le JSON brut : les paramètres de Rails font de [null] une liste vide, et leur filtrage
        # écarte une liste mal formée. L'une ou l'autre donnerait tous les flux à un administrateur
        # local ; le form refuse ce qui n'est pas une liste de chaînes, et une liste absente. Hors d'un
        # corps JSON objet (l'agent peut venir de l'URL), la liste est absente.
        def data_stream_codes_param
          membership = raw_agent["membership"]
          return {} unless membership.is_a?(Hash) && membership.key?("data_stream_codes")

          {data_stream_codes: membership["data_stream_codes"]}
        end

        # Lue dans le JSON brut, comme data_stream_codes : le filtrage de Rails écarterait une valeur non
        # scalaire avant que le form ne la refuse. Hors d'un corps JSON objet, elle est absente, donc fausse.
        def send_invitation_param
          raw_agent.slice("send_invitation").symbolize_keys
        end

        def source_info_param
          raw_body.slice("source_info").symbolize_keys
        end

        def raw_agent
          agent = raw_body["agent"]
          agent.is_a?(Hash) ? agent : {}
        end

        def raw_body
          @raw_body ||= begin
            body = JSON.parse(request.raw_post) if request.media_type == Mime[:json]
            body.is_a?(Hash) ? body : {}
          rescue JSON::ParserError
            {}
          end
        end

        # Un refus est un motif, ou un motif et les paramètres de son message. Un conflit
        # l'emporte ; l'indisponibilité seule n'est rendue que sans aucun motif.
        def render_refusal(form, refusals)
          refusals.each { |reason, options = {}| add_refusal(form, reason, **options) }
          details = form.error_details

          if details.empty?
            render json: {error: "service_unavailable", message: I18n.t("api.internal.v1.agents.unavailable")}, status: :service_unavailable
          elsif refusals.any? { |reason, _| REFUSALS.fetch(reason)[:status] == :conflict }
            render json: details, status: :conflict
          else
            render json: details, status: :unprocessable_content
          end
        end

        def add_refusal(form, reason, on: form, **options)
          on.errors.add(REFUSALS.fetch(reason)[:attribute], reason, **options)
        end

        def missing_envelope
          render json: {error: "missing_agent", message: I18n.t("api.internal.v1.agents.missing_envelope")}, status: :bad_request
        end
      end
    end
  end
end
