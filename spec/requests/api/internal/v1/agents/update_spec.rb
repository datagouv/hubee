# frozen_string_literal: true

require "rails_helper"

# Le décor (habilitated_agent, attach_agent) vient de spec/support/agent_update_helpers.rb : par défaut, un membre
# habilité sur un flux, à Paris.
RSpec.describe "PATCH /api/internal/v1/agents/:id", type: :request do
  let(:admin_portal) { create(:oauth_application, :admin_portal, name: "admin-portal") }
  let(:json) { JSON.parse(response.body) }

  def modify(agent_id, body, application: admin_portal, actor: "admin:42")
    headers = bearer(application)
    headers["X-Actor-Id"] = actor if actor
    patch "/api/internal/v1/agents/#{agent_id}", params: body, headers:, as: :json
  end

  # Ce que la représentation de `GET /agents/:id` répond pour cet agent.
  def representation(agent)
    get "/api/internal/v1/agents/#{agent.id}", headers: bearer(admin_portal)
    JSON.parse(response.body)
  end

  # Tout ce qu'un refus ne doit pas écrire.
  def written
    [Agent.pluck(:email, :civility), OrganizationLink.count, Membership.pluck(:role, :job_title),
      DataStreamAccess.pluck(:data_stream_code), Event.count]
  end

  def creation(siret: "21130055300016", insee_code: "13055", codes: ["CERTDC"])
    {siret:, insee_code:, role: "member", data_stream_codes: codes}
  end

  it "corrects the address and the civility, answering the full representation" do
    agent = habilitated_agent

    modify(agent.id, {agent: {email: "a.martin@ville.fr", civility: "ms"}})

    expect(response).to have_http_status(:ok)
    expect(json).to include("email" => "a.martin@ville.fr", "civility" => "ms")
    expect(json).to eq(representation(agent))
  end

  it "changes the role and the habilitations of a membership" do
    agent = habilitated_agent
    membership = agent.memberships.sole
    stub_subscribed_data_streams("DECES")

    modify(agent.id, {agent: {memberships: [{id: membership.id, role: "local_administrator", data_stream_codes: ["CERTDC", "DECES"]}]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"]).to contain_exactly(
      include("id" => membership.id, "role" => "local_administrator", "data_stream_codes" => contain_exactly("CERTDC", "DECES"))
    )
  end

  it "adds a membership, checking its organisation and its codes" do
    agent = habilitated_agent
    stub_hub_api_organization_found(siret: "21130055300016", type: "SI", branch_code: "13055")
    stub_subscribed_data_streams("DECES", siret: "21130055300016", insee_code: "13055")

    modify(agent.id, {agent: {memberships: [creation(codes: ["DECES"])]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"].map { it.slice("siret", "insee_code", "role", "data_stream_codes") }).to eq([
      {"siret" => "21750056000016", "insee_code" => "75056", "role" => "member", "data_stream_codes" => ["CERTDC"]},
      {"siret" => "21130055300016", "insee_code" => "13055", "role" => "member", "data_stream_codes" => ["DECES"]}
    ])
  end

  it "removes a membership" do
    agent = habilitated_agent
    lyon = attach_agent(agent, siret: "21690123100011", insee_code: "69123")

    modify(agent.id, {agent: {memberships: [{id: lyon.id, _destroy: true}]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"].map { it["siret"] }).to eq(["21750056000016"])
    expect(Membership.exists?(lyon.id)).to be(false)
  end

  # Désactivé, le rattachement reste, habilitations comprises : il n'ouvre plus de session, et se réactive.
  it "deactivates a membership, then reactivates it, keeping its habilitations" do
    agent = habilitated_agent
    membership = agent.memberships.sole

    modify(agent.id, {agent: {memberships: [{id: membership.id, active: false}]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"].sole).to include("id" => membership.id, "active" => false, "data_stream_codes" => ["CERTDC"])
    expect(membership.reload.active).to be(false)

    modify(agent.id, {agent: {memberships: [{id: membership.id, active: true}]}})

    expect(response).to have_http_status(:ok)
    expect(membership.reload.active).to be(true)
    expect(Event.where(event_type: "membership.updated").order(:created_at).map { it.metadata.slice("before", "after") }).to eq([
      {"before" => {"active" => true}, "after" => {"active" => false}},
      {"before" => {"active" => false}, "after" => {"active" => true}}
    ])
  end

  # Comme au portail : les sessions sont fermées à la désactivation, une réactivation ne les rouvre pas.
  it "makes a deactivated then reactivated agent sign in again" do
    agent = create(:agent)
    agent_browser = open_session
    agent_browser.sign_in_via_proconnect(agent:)
    membership = agent.memberships.sole

    modify(agent.id, {agent: {memberships: [{id: membership.id, active: false}]}})
    expect(response).to have_http_status(:ok)
    modify(agent.id, {agent: {memberships: [{id: membership.id, active: true}]}})
    expect(response).to have_http_status(:ok)
    agent_browser.get "/teledossiers"

    expect(membership.reload.active).to be(true)
    expect(ProviderSession.where(membership:)).to be_empty
    # `redirect_to` lirait la réponse de l'API, pas celle de ce navigateur.
    expect(agent_browser.response).to have_http_status(:found)
    expect(agent_browser.response.location).to eq(root_url)
  end

  it "refuses an active a form never sends, rather than reading it as an activation" do
    agent = habilitated_agent

    expect {
      modify(agent.id, {agent: {memberships: [{id: agent.memberships.sole.id, active: "oui"}]}})
    }.not_to change { [written, Membership.pluck(:active)] }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {"0" => {"active" => ["doit valoir true ou false, ou \"1\" ou \"0\" comme dans un formulaire"]}})
  end

  it "moves the agent to another organisation of the same SIRET in one call" do
    agent = habilitated_agent
    stub_hub_api_organization_found(siret: "21750056000016", type: "SI", branch_code: "75101")
    stub_subscribed_data_streams("CERTDC", siret: "21750056000016", insee_code: "75101")

    modify(agent.id, {agent: {memberships: [
      {id: agent.memberships.sole.id, _destroy: true}, creation(siret: "21750056000016", insee_code: "75101")
    ]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"].map { it.slice("siret", "insee_code") })
      .to eq([{"siret" => "21750056000016", "insee_code" => "75101"}])
  end

  it "ignores first_name and last_name" do
    agent = habilitated_agent

    modify(agent.id, {agent: {first_name: "Alicia", last_name: "Durand"}})

    expect(response).to have_http_status(:ok)
    expect(json).to include("first_name" => "Camille", "last_name" => "Martin")
    expect(Event.count).to eq(0)
  end

  it "answers 200 without writing anything for a call without effect" do
    agent = habilitated_agent
    membership = agent.memberships.sole

    expect {
      modify(agent.id, {agent: {email: "ALICE.martin@ville.fr", memberships: [
        {id: membership.id, siret: "21750056000016", insee_code: "75056", role: "member", data_stream_codes: ["CERTDC"]}
      ]}})
    }.not_to change { [written, agent.reload.updated_at, membership.reload.updated_at] }

    expect(response).to have_http_status(:ok)
    expect(json).to include("id" => agent.id, "email" => "alice.martin@ville.fr")
  end

  it "refuses a membership on a SIRET already attached, with its reason, and writes nothing" do
    agent = habilitated_agent
    stub_hub_api_organization_found(siret: "21750056000016", type: "SI", branch_code: "75101")

    expect {
      modify(agent.id, {agent: {civility: "ms", memberships: [creation(siret: "21750056000016", insee_code: "75101")]}})
    }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {"0" => {"siret" => [
      "désigne un SIRET auquel l'agent est déjà rattaché sous un autre code INSEE : retirez l'autre rattachement " \
      "pour changer d'organisation"
    ]}})
  end

  it "refuses to remove the last membership" do
    agent = habilitated_agent

    expect { modify(agent.id, {agent: {memberships: [{id: agent.memberships.sole.id, _destroy: true}]}}) }
      .not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq(
      "memberships" => {"base" => ["doit compter au moins un rattachement : pour retirer tout accès, supprimez l'agent"]}
    )
  end

  # Une ligne ajoutée puis supprimée dans un formulaire, ou une ligne neuve sérialisée avec son `id` vide.
  it "refuses a null id, never answering 500 nor dropping the element" do
    agent = habilitated_agent

    expect {
      modify(agent.id, {agent: {memberships: [{id: nil, _destroy: true}, creation.merge(id: nil)]}})
    }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {"0" => {"id" => ["doit être rempli(e)"]}, "1" => {"id" => ["doit être rempli(e)"]}})
  end

  # Un formulaire HTML envoie ses cases à cocher en chaînes.
  it "accepts \"_destroy\": \"1\" from a form" do
    agent = habilitated_agent
    lyon = attach_agent(agent, siret: "21690123100011", insee_code: "69123")

    modify(agent.id, {agent: {memberships: [{id: lyon.id, _destroy: "1"}]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"].map { it["siret"] }).to eq(["21750056000016"])
    expect(Membership.exists?(lyon.id)).to be(false)
  end

  it "reads \"job_title\": 12 as \"12\"" do
    agent = habilitated_agent

    modify(agent.id, {agent: {memberships: [{id: agent.memberships.sole.id, job_title: 12}]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"].sole).to include("job_title" => "12")
  end

  # Retirer puis recréer la même organisation reviendrait à la modifier : la demande se corrige en une modification.
  it "refuses to remove and recreate the same organisation in one call" do
    agent = habilitated_agent
    stub_hub_api_organization_found(siret: "21750056000016", type: "SI", branch_code: "75056")
    stub_subscribed_data_streams("CERTDC")

    expect {
      modify(agent.id, {agent: {memberships: [{id: agent.memberships.sole.id, _destroy: true}, creation(siret: "21750056000016", insee_code: "75056")]}})
    }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {"1" => {"siret" => ["désigne une organisation à laquelle l'agent est déjà rattaché"]}})
  end

  it "asks to confirm all data streams for a local administrator left without data stream" do
    agent = habilitated_agent

    expect {
      modify(agent.id, {agent: {memberships: [{id: agent.memberships.sole.id, role: "local_administrator", data_stream_codes: []}]}})
    }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {"0" => {"all_data_streams" => [
      "doit être confirmé pour donner à cet administrateur local l'accès à tous les flux de l'organisation"
    ]}})
  end

  # Un formulaire renvoie toute la fiche, lue par GET : rien n'a changé, rien n'est écrit ni tracé.
  it "answers 200 and traces nothing for the full record sent back unchanged" do
    agent = habilitated_agent(civility: "ms")
    record = representation(agent).slice("email", "civility", "first_name", "last_name")
    record["memberships"] = representation(agent)["memberships"].map {
      it.slice("id", "siret", "insee_code", "role", "data_stream_codes", "job_title", "phone_number", "mobile_phone_number")
    }

    expect { modify(agent.id, {agent: record}) }.not_to change { [written, agent.reload.updated_at] }

    expect(response).to have_http_status(:ok)
    expect(json).to eq(representation(agent))
  end

  it "refuses a code list that is not one, never answering 200 for a change it ignores" do
    agent = habilitated_agent

    expect { modify(agent.id, {agent: {memberships: [{id: agent.memberships.sole.id, data_stream_codes: nil}]}}) }
      .not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => ["doit être une liste de codes"]}})
  end

  it "clears a job title given empty, and traces nothing when it was already empty" do
    agent = habilitated_agent
    membership = agent.memberships.sole
    membership.update!(job_title: "DGS")

    modify(agent.id, {agent: {memberships: [{id: membership.id, job_title: ""}]}})
    expect { modify(agent.id, {agent: {memberships: [{id: membership.id, job_title: ""}]}}) }.not_to change { written }

    expect(response).to have_http_status(:ok)
    expect(json["memberships"].sole).to include("job_title" => nil)
    expect(Event.sole.metadata).to include("before" => {"job_title" => "DGS"}, "after" => {"job_title" => nil})
  end

  it "answers 409 for an address carried by another agent" do
    agent = habilitated_agent
    create(:agent, email: "bob.durand@ville.fr")

    expect { modify(agent.id, {agent: {email: "bob.durand@ville.fr"}}) }.not_to change { written }

    expect(response).to have_http_status(:conflict)
    expect(json).to eq("email" => ["est déjà celle d'un autre agent"])
  end

  # Une organisation inconnue n'est abonnée à rien : ses codes ne reçoivent pas de second motif.
  it "answers 422 indexed by position for an unknown organisation and a code unknown to the referential" do
    agent = habilitated_agent
    stub_hub_api_organization_not_found(siret: "21130055300016")
    stub_subscribed_data_streams("CERTDC")

    modify(agent.id, {agent: {memberships: [
      {id: agent.memberships.sole.id, job_title: "DGS", data_stream_codes: ["CERTDC", "INCONNU"]}, creation
    ]}})

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {
      "0" => {"data_stream_codes" => ["contient un code de flux auquel l'organisation n'est pas abonnée : « INCONNU »"]},
      "1" => {"siret" => ["ne désigne, avec ce code INSEE, aucune organisation du référentiel"]}
    })
  end

  it "answers 503 when the V1 referential is unavailable" do
    agent = habilitated_agent
    stub_hub_api_organization_error(siret: "21130055300016")

    expect { modify(agent.id, {agent: {memberships: [creation]}}) }.not_to change { written }

    expect(response).to have_http_status(:service_unavailable)
    expect(json).to eq(
      "error" => "service_unavailable", "message" => "Le référentiel V1 ne répond pas. Réessayez dans quelques instants."
    )
  end

  # Une habilitation ne s'accorde que sur un flux auquel l'organisation est abonnée.
  it "refuses to grant a data stream the organisation is not subscribed to" do
    agent = habilitated_agent
    stub_hub_api_organization_found(siret: "21130055300016", type: "SI", branch_code: "13055")
    stub_subscribed_data_streams("CERTDC")
    stub_subscribed_data_streams("DECES", siret: "21130055300016", insee_code: "13055")

    expect {
      modify(agent.id, {agent: {memberships: [
        {id: agent.memberships.sole.id, data_stream_codes: ["CERTDC", "DECES"]}, creation(codes: ["DECES", "AEC"])
      ]}})
    }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("memberships" => {
      "0" => {"data_stream_codes" => ["contient un code de flux auquel l'organisation n'est pas abonnée : « DECES »"]},
      "1" => {"data_stream_codes" => ["contient un code de flux auquel l'organisation n'est pas abonnée : « AEC »"]}
    })
  end

  # Seuls les codes ajoutés se vérifient : l'abonnement disparu ne bloque pas la modification du rattachement.
  it "keeps a held habilitation whose subscription has ended" do
    agent = habilitated_agent
    membership = agent.memberships.sole
    stub_subscribed_data_streams("DECES")

    modify(agent.id, {agent: {memberships: [{id: membership.id, job_title: "DGS", data_stream_codes: ["CERTDC", "DECES"]}]}})

    expect(response).to have_http_status(:ok)
    expect(json["memberships"]).to contain_exactly(
      include("id" => membership.id, "job_title" => "DGS", "data_stream_codes" => contain_exactly("CERTDC", "DECES"))
    )
  end

  it "answers 503 when the subscriptions cannot be read" do
    agent = habilitated_agent
    stub_hub_api_v2_subscriptions_error(siret: "21750056000016")

    expect {
      modify(agent.id, {agent: {memberships: [{id: agent.memberships.sole.id, data_stream_codes: ["CERTDC", "DECES"]}]}})
    }.not_to change { written }

    expect(response).to have_http_status(:service_unavailable)
    expect(json).to eq(
      "error" => "service_unavailable", "message" => "Le référentiel V1 ne répond pas. Réessayez dans quelques instants."
    )
  end

  # hub-api ne détient que le droit d'enregistrer.
  it "refuses hub-api, even on an unknown agent" do
    hub_api = create(:oauth_application, :with_agent_registration_right, name: "hub-api")

    modify(habilitated_agent.id, {agent: {civility: "ms"}}, application: hub_api)
    expect(response).to have_http_status(:forbidden)
    modify("0190a0a0-0000-7000-8000-000000000000", {agent: {civility: "ms"}}, application: hub_api)

    expect(response).to have_http_status(:forbidden)
    expect(json).to eq("error" => "forbidden", "message" => "Ce client n'a pas le droit d'effectuer cette opération.")
    expect(Agent.sole.civility).to be_nil
  end

  {
    "without X-Actor-Id" => {actor: nil, error: "missing_actor"},
    "with an empty X-Actor-Id" => {actor: "", error: "missing_actor"},
    "with an X-Actor-Id holding a space" => {actor: "admin 42", error: "invalid_actor"},
    "with an X-Actor-Id holding an accented letter" => {actor: "élodie@ville.fr", error: "invalid_actor"},
    "with an X-Actor-Id holding a character outside the identifier set" => {actor: "admin<42>", error: "invalid_actor"},
    "with an X-Actor-Id longer than 255 characters" => {actor: "a" * 256, error: "invalid_actor"}
  }.each do |case_name, data|
    it "answers 400 #{case_name}" do
      agent = habilitated_agent

      expect { modify(agent.id, {agent: {civility: "ms"}}, actor: data[:actor]) }.not_to change { written }

      expect(response).to have_http_status(:bad_request)
      expect(json).to eq("error" => data[:error], "message" => I18n.t("api.internal.v1.agents.#{data[:error]}"))
    end
  end

  it "says what X-Actor-Id must hold" do
    agent = habilitated_agent

    modify(agent.id, {agent: {civility: "ms"}}, actor: nil)
    missing = JSON.parse(response.body)["message"]
    modify(agent.id, {agent: {civility: "ms"}}, actor: "admin 42")

    expect(response).to have_http_status(:bad_request)
    expect(missing).to eq("La demande doit désigner dans l'en-tête X-Actor-Id la personne ou le traitement qui agit.")
    expect(json["message"]).to eq(
      "L'en-tête X-Actor-Id ne doit contenir que des lettres ASCII sans accent, des chiffres et les caractères . _ : @ + - " \
      "(de 1 à 255 caractères)."
    )
  end

  it "accepts an X-Actor-Id made of letters, digits and . _ : @ -" do
    agent = habilitated_agent

    modify(agent.id, {agent: {civility: "ms"}}, actor: "job:purge_2026-11.v2@admin-portal")

    expect(response).to have_http_status(:ok)
    expect(Event.sole.metadata["declared_actor"]).to eq("job:purge_2026-11.v2@admin-portal")
  end

  # admin-portal déclare l'adresse de l'administrateur connecté, sous-adresse comprise : le `+`, qu'un
  # en-tête ne décode pas en espace, est recopié tel quel.
  it "accepts an X-Actor-Id holding an address with a sub-address" do
    agent = habilitated_agent

    modify(agent.id, {agent: {civility: "ms"}}, actor: "prenom+alias@ville.fr")

    expect(response).to have_http_status(:ok)
    expect(Event.sole.metadata["declared_actor"]).to eq("prenom+alias@ville.fr")
  end

  # L'ordre des contrôles fait partie du contrat : l'en-tête est jugé avant la recherche de l'agent.
  it "answers 400 without X-Actor-Id, even on an unknown agent" do
    modify("0190a0a0-0000-7000-8000-000000000000", {agent: {civility: "ms"}}, actor: nil)

    expect(response).to have_http_status(:bad_request)
    expect(json).to include("error" => "missing_actor")
  end

  it "answers 404 for an unknown agent" do
    modify("0190a0a0-0000-7000-8000-000000000000", {agent: {civility: "ms"}})

    expect(response).to have_http_status(:not_found)
    expect(json).to eq("error" => "not_found", "message" => "Ressource introuvable.")
  end

  it "answers 400 without the agent envelope" do
    agent = habilitated_agent

    modify(agent.id, {civility: "ms"})

    expect(response).to have_http_status(:bad_request)
    expect(json).to eq("error" => "missing_agent", "message" => "La demande doit porter l'agent sous la clé « agent ».")
  end

  it "answers 400 for an unreadable body, even on an unknown agent", :production_exceptions do
    patch "/api/internal/v1/agents/0190a0a0-0000-7000-8000-000000000000", params: "{agent",
      headers: bearer(admin_portal).merge("X-Actor-Id" => "admin:42", "Content-Type" => "application/json")

    expect(response).to have_http_status(:bad_request)
    expect(json).to eq("error" => "bad_request", "message" => "La requête est mal formée.")
  end

  it "does not route PUT" do
    agent = habilitated_agent

    put "/api/internal/v1/agents/#{agent.id}", params: {agent: {civility: "ms"}},
      headers: bearer(admin_portal).merge("X-Actor-Id" => "admin:42"), as: :json

    expect(response).to have_http_status(:not_found)
    expect(json).to eq("error" => "not_found", "message" => "Ressource introuvable.")
  end

  it "records who asked, when, and what changed" do
    agent = habilitated_agent(civility: "mr")
    membership = agent.memberships.sole

    modify(agent.id, {agent: {civility: "ms", memberships: [{id: membership.id, job_title: "DGS"}]}})

    expect(response).to have_http_status(:ok)
    events = Event.order(:created_at)
    expect(events.map { [it.event_type, it.created_at.to_date] }).to eq([
      ["agent.updated", Date.current], ["membership.updated", Date.current]
    ])
    expect(events.map { it.metadata.slice("api_client", "declared_actor", "before", "after") }).to eq([
      {"api_client" => "admin-portal", "declared_actor" => "admin:42",
       "before" => {"civility" => "mr"}, "after" => {"civility" => "ms"}},
      {"api_client" => "admin-portal", "declared_actor" => "admin:42",
       "before" => {"job_title" => nil}, "after" => {"job_title" => "DGS"}}
    ])
    expect(events.map { it.metadata["request_id"] }.uniq).to eq([response.request.request_id])
  end
end
