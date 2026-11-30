# frozen_string_literal: true

require "rails_helper"

RSpec.describe "PATCH /api/internal/v1/agents/:id", type: :request do
  def correct(agent_id, body, application: admin_portal, actor: declared_actor)
    patch "/api/internal/v1/agents/#{agent_id}", params: body, headers: {**bearer(application), **actor}, as: :json
  end

  # Le cas standard : un membre habilité sur un flux.
  def attach(agent, siret: "21750056000016", insee_code: "75056", codes: ["CERTDC"])
    membership = create(:membership, agent:, organization_link: create(:organization_link, siret:, insee_code:))
    codes.each { create(:data_stream_access, membership:, data_stream_code: it) }
    membership
  end

  # Les rattachements d'une demande, sous l'enveloppe `agent`.
  def change_memberships(*elements, agent_id: agent.id, application: admin_portal, actor: declared_actor)
    correct(agent_id, {agent: {memberships: elements}}, application:, actor:)
  end

  # Tout ce qu'un refus ne doit pas écrire : l'agent, les rattachements de tous les agents, leurs
  # habilitations et leurs sessions, les organisations et les traces.
  def written
    [
      agent.reload.attributes,
      Membership.order(:id).map(&:attributes),
      DataStreamAccess.order(:membership_id, :data_stream_code).pluck(:membership_id, :data_stream_code),
      ProviderSession.count,
      OrganizationLink.count,
      Event.count
    ]
  end

  let(:admin_portal) { create(:oauth_application, :admin_portal, name: "admin-portal") }
  let!(:agent) { create(:agent, email: "alice.martin@ville.fr", provider_sub: "sub-alice") }
  let!(:membership) { attach(agent) }
  let(:json) { JSON.parse(response.body) }

  # Les sessions ouvertes ne sont pas l'affaire de l'API : le portail ferme à la requête suivante celle
  # dont l'adresse n'est plus celle de l'agent (cf. agents_management_access_spec).
  it "corrects the email and answers the registered state" do
    correct(agent.id, {agent: {email: "Alice.Dupont@Ville.fr", civility: "ms"}})

    expect(response).to have_http_status(:ok)
    expect(json).to eq(
      "id" => agent.id,
      "email" => "alice.dupont@ville.fr",
      "first_name" => "Camille",
      "last_name" => "Martin",
      "civility" => "ms",
      "has_signed_in" => true,
      "created_at" => agent.created_at.as_json,
      "memberships" => [
        {
          "id" => membership.id,
          "siret" => "21750056000016",
          "insee_code" => "75056",
          "role" => "member",
          "job_title" => nil,
          "phone_number" => nil,
          "mobile_phone_number" => nil,
          "data_stream_codes" => ["CERTDC"],
          "last_signed_in_at" => nil
        }
      ]
    )
    expect(Event.sole).to have_attributes(
      event_type: "agent.updated",
      eventable: agent,
      metadata: {
        "api_client" => "admin-portal",
        "api_client_uid" => admin_portal.uid,
        "request_id" => response.headers["X-Request-Id"],
        "declared_actor" => "admin-national-42",
        "email" => "alice.dupont@ville.fr",
        "changes" => {
          "email" => ["alice.martin@ville.fr", "alice.dupont@ville.fr"],
          "civility" => [nil, "ms"]
        }
      }
    )
  end

  it "erases the civility with a null" do
    agent.update!(civility: "ms")

    correct(agent.id, {agent: {civility: nil}})

    expect(response).to have_http_status(:ok)
    expect(json).to include("civility" => nil, "email" => "alice.martin@ville.fr")
    expect(Event.sole.metadata).to include("changes" => {"civility" => ["ms", nil]})
  end

  # admin-portal journalise qui a agi sous l'identifiant qu'il envoie : la trace doit porter le même.
  it "traces the request id sent by the client, stripped of the characters it may not hold" do
    patch "/api/internal/v1/agents/#{agent.id}", params: {agent: {civility: "ms"}},
      headers: {"X-Request-Id" => "admin-portal_42@op:é", **bearer(admin_portal), **declared_actor}, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.headers["X-Request-Id"]).to eq("admin-portal_42@op")
    expect(Event.sole.metadata["request_id"]).to eq("admin-portal_42@op")
  end

  it "ignores first_name and last_name" do
    correct(agent.id, {agent: {first_name: "Zoé", last_name: "Durand", civility: "mr"}})

    expect(response).to have_http_status(:ok)
    expect(agent.reload).to have_attributes(first_name: "Camille", last_name: "Martin", civility: "mr")
    expect(Event.sole.metadata).to include("changes" => {"civility" => [nil, "mr"]})
  end

  it "writes nothing for the same email in another case" do
    expect { correct(agent.id, {agent: {email: "ALICE.Martin@ville.fr"}}) }.not_to change { written }

    expect(response).to have_http_status(:ok)
    expect(json).to include("email" => "alice.martin@ville.fr")
  end

  [{}, {first_name: "Zoé"}].each do |identity|
    it "answers the current state without writing for an envelope holding nothing to correct (#{identity})" do
      expect { correct(agent.id, {agent: identity}) }.not_to change { written }

      expect(response).to have_http_status(:ok)
      expect(json).to include("id" => agent.id, "email" => "alice.martin@ville.fr", "civility" => nil)
    end
  end

  it "refuses a malformed email and an unknown civility together" do
    expect { correct(agent.id, {agent: {email: "pas-une-adresse", civility: "x"}}) }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("email" => ["n'est pas valide"], "civility" => ["n'est pas inclus(e) dans la liste"])
  end

  [["alice.dupont@ville.fr"], {}, 5, true].each do |email|
    it "refuses a non-scalar email instead of dropping it (#{email.inspect})" do
      expect { correct(agent.id, {agent: {email:}}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json.keys).to eq(["email"])
    end
  end

  [["mr"], {}].each do |civility|
    it "refuses a non-scalar civility instead of dropping it (#{civility.inspect})" do
      expect { correct(agent.id, {agent: {civility:}}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("civility" => ["n'est pas inclus(e) dans la liste"])
    end
  end

  it "refuses an email longer than 254 characters" do
    email = "#{"a" * 65}@#{"b" * 63}.#{"c" * 63}.#{"d" * 58}.fr"

    expect { correct(agent.id, {agent: {email:}}) }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("email" => ["est trop long (pas plus de 254 caractères)"])
  end

  it "refuses a blank email" do
    expect { correct(agent.id, {agent: {email: ""}}) }.not_to change { written }

    expect(response).to have_http_status(:unprocessable_content)
    expect(json).to eq("email" => ["doit être rempli(e)"])
  end

  [nil, "alice", ["alice"]].each do |envelope|
    it "refuses an agent that is not an object (#{envelope.inspect})" do
      expect { correct(agent.id, {agent: envelope}) }.not_to change { written }

      expect(response).to have_http_status(:bad_request)
      expect(json).to include("error" => "missing_agent")
    end
  end

  it "refuses a request without the agent envelope" do
    expect { correct(agent.id, {email: "alice.dupont@ville.fr"}) }.not_to change { written }

    expect(response).to have_http_status(:bad_request)
    expect(json).to eq("error" => "missing_agent", "message" => "La demande doit porter l'agent sous la clé « agent ».")
  end

  [SecureRandom.uuid, "pas-un-uuid"].each do |id|
    it "answers 404 for an unknown agent (#{id})" do
      correct(id, {agent: {civility: "ms"}})

      expect(response).to have_http_status(:not_found)
      expect(json).to eq("error" => "not_found", "message" => "Ressource introuvable.")
    end
  end

  it "refuses a client holding only internal:agents:read, even on an unknown agent" do
    reader = create(:oauth_application, :with_agent_read_right)

    correct(SecureRandom.uuid, {agent: {civility: "ms"}}, application: reader)

    expect(response).to have_http_status(:forbidden)
    expect(json).to eq("error" => "forbidden", "message" => "Ce client n'a pas le droit d'effectuer cette opération.")
  end

  it "refuses a client holding only internal:agents:read without writing" do
    reader = create(:oauth_application, :with_agent_read_right)

    expect { correct(agent.id, {agent: {civility: "ms"}}, application: reader) }.not_to change { written }

    expect(response).to have_http_status(:forbidden)
  end

  # hub-api n'a que le droit d'enregistrer : il ne corrige pas un agent.
  it "refuses a client holding only internal:agents:create, even on an unknown agent" do
    registrar = create(:oauth_application, :with_agent_registration_right)

    correct(SecureRandom.uuid, {agent: {civility: "ms"}}, application: registrar)

    expect(response).to have_http_status(:forbidden)
    expect(json).to eq("error" => "forbidden", "message" => "Ce client n'a pas le droit d'effectuer cette opération.")
  end

  it "refuses a client holding only internal:agents:create without writing" do
    registrar = create(:oauth_application, :with_agent_registration_right)

    expect { correct(agent.id, {agent: {email: "alice.dupont@ville.fr", civility: "ms"}}, application: registrar) }.not_to change { written }

    expect(response).to have_http_status(:forbidden)
  end

  it_behaves_like "a write requiring the declared actor" do
    def write_as(actor) = correct(agent.id, {agent: {civility: "ms"}}, actor:)
  end

  it "answers 403 to a client without the right before asking for the declared actor" do
    reader = create(:oauth_application, :with_agent_read_right)

    correct(agent.id, {agent: {civility: "ms"}}, application: reader, actor: {})

    expect(response).to have_http_status(:forbidden)
  end

  it "asks for the declared actor before looking for the agent" do
    correct(SecureRandom.uuid, {agent: {civility: "ms"}}, actor: {})

    expect(response).to have_http_status(:bad_request)
    expect(json).to include("error" => "missing_actor")
  end

  # L'autorisation passe avant l'en-tête d'acteur, qui passe avant la lecture du corps, qui passe avant la
  # recherche de l'agent.
  context "with an unreadable body", :production_exceptions do
    def correct_unreadable(application, actor: declared_actor)
      patch "/api/internal/v1/agents/#{SecureRandom.uuid}", params: "{pas du json",
        headers: {"CONTENT_TYPE" => "application/json", **bearer(application), **actor}
    end

    it "asks for the declared actor before reading the body" do
      correct_unreadable(admin_portal, actor: {})

      expect(response).to have_http_status(:bad_request)
      expect(json).to include("error" => "missing_actor")
    end

    it "answers 403 to a client without the right, even on an unknown agent" do
      correct_unreadable(create(:oauth_application))

      expect(response).to have_http_status(:forbidden)
      expect(json).to eq("error" => "forbidden", "message" => "Ce client n'a pas le droit d'effectuer cette opération.")
    end

    it "answers 400 to a client with the right, before looking for the unknown agent" do
      correct_unreadable(admin_portal)

      expect(response).to have_http_status(:bad_request)
      expect(json).to eq("error" => "bad_request", "message" => "La requête est mal formée.")
    end
  end

  it "refuses without a token" do
    patch "/api/internal/v1/agents/#{agent.id}", params: {agent: {civility: "ms"}}, as: :json

    expect(response).to have_http_status(:unauthorized)
    expect(json).to eq("error" => "invalid_token", "message" => "Le jeton d'accès est absent, inconnu, expiré ou révoqué.")
  end

  it "refuses an email taken by another agent, writing none of the memberships of the request" do
    create(:agent, email: "alice.dupont@ville.fr")

    expect {
      correct(agent.id, {agent: {email: "alice.dupont@ville.fr", memberships: [{id: membership.id, job_title: "Officier"}]}})
    }.not_to change { written }

    expect(response).to have_http_status(:conflict)
    expect(json).to eq("email" => ["désigne déjà un autre agent"])
  end

  describe "memberships" do
    def organization_record(siret, insee_code) = build_organization_record(siret:, type: "SI", branch_code: insee_code)

    def grants_all_message = "donnerait accès à tous les flux de l'organisation : envoyez all_data_streams à true pour le confirmer"

    def unknown_id_message = "ne désigne aucun rattachement de cet agent"

    # La liste vide ouvre tous les flux : le drapeau confirme que c'est voulu, sans figurer dans la trace.
    it "promotes a member to local administrator with access to every data stream once confirmed" do
      change_memberships({id: membership.id, role: "local_administrator", data_stream_codes: [], all_data_streams: true})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"]).to eq([
        {
          "id" => membership.id,
          "siret" => "21750056000016",
          "insee_code" => "75056",
          "role" => "local_administrator",
          "job_title" => nil,
          "phone_number" => nil,
          "mobile_phone_number" => nil,
          "data_stream_codes" => [],
          "last_signed_in_at" => nil
        }
      ])
      expect(membership.reload.data_stream_accesses).to be_empty
      expect(Event.sole).to have_attributes(
        event_type: "membership.updated",
        eventable: membership,
        metadata: {
          "api_client" => "admin-portal",
          "api_client_uid" => admin_portal.uid,
          "request_id" => response.headers["X-Request-Id"],
          "declared_actor" => "admin-national-42",
          "email" => "alice.martin@ville.fr",
          "siret" => "21750056000016",
          "insee_code" => "75056",
          "changes" => {
            "role" => ["member", "local_administrator"],
            "data_stream_codes" => [["CERTDC"], []]
          }
        }
      )
    end

    # Seul DECES, ajouté, est demandé au référentiel : CERTDC est gardé, AEC retiré.
    it "replaces the habilitations, verifying only the added codes" do
      create(:data_stream_access, membership:, data_stream_code: "AEC")
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "DECES", client:)
        .and_return(build_v2_data_stream(code: "DECES"))

      change_memberships({id: membership.id, job_title: "Officier d'état civil", data_stream_codes: ["CERTDC", "DECES"]})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("job_title" => "Officier d'état civil", "data_stream_codes" => contain_exactly("CERTDC", "DECES"))
      expect(membership.data_stream_accesses.pluck(:data_stream_code)).to contain_exactly("CERTDC", "DECES")
      expect(Event.sole.metadata["changes"]).to eq(
        "job_title" => [nil, "Officier d'état civil"],
        "data_stream_codes" => [["AEC", "CERTDC"], ["CERTDC", "DECES"]]
      )
    end

    it "corrects the job title and the phones, and erases them with a null" do
      membership.update!(job_title: "Agent", phone_number: "+33123456789")

      change_memberships({id: membership.id, job_title: nil, phone_number: nil, mobile_phone_number: "06 12 34 56 78"})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include(
        "job_title" => nil, "phone_number" => nil, "mobile_phone_number" => "+33612345678", "data_stream_codes" => ["CERTDC"]
      )
      expect(Event.sole.metadata["changes"]).to eq(
        "job_title" => ["Agent", nil],
        "phone_number" => ["+33123456789", nil],
        "mobile_phone_number" => [nil, "+33612345678"]
      )
    end

    it "erases the job title with a blank one" do
      membership.update!(job_title: "Agent")

      change_memberships({id: membership.id, job_title: ""})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("job_title" => nil)
      expect(Event.sole.metadata["changes"]).to eq("job_title" => ["Agent", nil])
    end

    it "keeps the habilitations of a member promoted without data_stream_codes" do
      change_memberships({id: membership.id, role: "local_administrator"})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("role" => "local_administrator", "data_stream_codes" => ["CERTDC"])
    end

    it "empties the list of a local administrator with the flag, and traces the list before and after" do
      membership.update!(role: "local_administrator")

      change_memberships({id: membership.id, data_stream_codes: [], all_data_streams: true})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("role" => "local_administrator", "data_stream_codes" => [])
      expect(membership.data_stream_accesses).to be_empty
      expect(Event.sole.metadata["changes"]).to eq("data_stream_codes" => [["CERTDC"], []])
    end

    # Le rejeu d'une demande confirmée trouve l'état déjà atteint : il répond sans erreur ni écriture.
    it "replays a confirmed request without error nor write" do
      membership.update!(role: "local_administrator")
      DataStreamAccess.where(membership:).delete_all

      expect { change_memberships({id: membership.id, data_stream_codes: [], all_data_streams: true}) }.not_to change { written }

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("role" => "local_administrator", "data_stream_codes" => [])
    end

    # L'organisation renvoyée telle que lue ne demande aucun changement.
    it "writes nothing for an unchanged membership sent back with its organization" do
      expect {
        change_memberships({id: membership.id, siret: "21750056000016", insee_code: "75056", role: "member", phone_number: nil, data_stream_codes: ["CERTDC"]})
      }.not_to change { written }

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("id" => membership.id, "role" => "member", "data_stream_codes" => ["CERTDC"])
    end

    # Un formulaire HTML envoie « » pour un champ laissé vide : sans fonction à effacer, rien ne change.
    it "writes nothing for a blank job title on a membership without one" do
      expect { change_memberships({id: membership.id, job_title: ""}) }.not_to change { written }

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("job_title" => nil)
    end

    [{}, {first_name: "Alice"}].each do |element|
      it "answers the current state without writing for an element holding nothing to modify (#{element})" do
        expect { change_memberships({id: membership.id, **element}) }.not_to change { written }

        expect(response).to have_http_status(:ok)
        expect(json["memberships"].sole).to include("id" => membership.id, "siret" => "21750056000016", "role" => "member")
      end
    end

    it "leaves untouched a membership the list does not cite" do
      other = attach(agent, siret: "13002526500013", insee_code: "75101", codes: ["DECES"])

      change_memberships({id: membership.id, job_title: "Officier"})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].map { it["id"] }).to eq([membership.id, other.id])
      expect(other.reload.data_stream_codes).to eq(["DECES"])
      expect(Event.sole.eventable).to eq(membership)
    end

    it "creates a membership in an organization the referential knows, with verified codes" do
      client = use_hub_api_fake_client
      expect(HubApiV1::Organization).to receive(:find).with(siret: "13002526500013", type: "SI", branch_code: "75101", client:)
        .and_return(organization_record("13002526500013", "75101"))
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "DECES", client:)
        .and_return(build_v2_data_stream(code: "DECES"))

      change_memberships(
        {siret: "13002526500013", insee_code: "75101", role: "member", job_title: "Officier", data_stream_codes: ["DECES"]}
      )

      expect(response).to have_http_status(:ok)
      created = agent.memberships.where.not(id: membership.id).sole
      expect(json["memberships"].last).to eq(
        "id" => created.id,
        "siret" => "13002526500013",
        "insee_code" => "75101",
        "role" => "member",
        "job_title" => "Officier",
        "phone_number" => nil,
        "mobile_phone_number" => nil,
        "data_stream_codes" => ["DECES"],
        "last_signed_in_at" => nil
      )
      expect(Event.sole).to have_attributes(
        event_type: "membership.created",
        eventable: created,
        metadata: {
          "api_client" => "admin-portal",
          "api_client_uid" => admin_portal.uid,
          "request_id" => response.headers["X-Request-Id"],
          "declared_actor" => "admin-national-42",
          "email" => "alice.martin@ville.fr",
          "siret" => "13002526500013",
          "insee_code" => "75101",
          "role" => "member",
          "data_stream_codes" => ["DECES"]
        }
      )
    end

    it "creates a local administrator with access to every data stream once confirmed" do
      stub_hub_api_organization_found(siret: "13002526500013", type: "SI", branch_code: "75101")
      expect(HubApiV1::V2::DataStream).not_to receive(:find)

      change_memberships(
        {siret: "13002526500013", insee_code: "75101", role: "local_administrator", data_stream_codes: [], all_data_streams: true}
      )

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].last).to include("siret" => "13002526500013", "role" => "local_administrator", "data_stream_codes" => [])
    end

    it "refuses to create a local administrator with an empty list without the flag" do
      stub_hub_api_organization_found(siret: "13002526500013", type: "SI", branch_code: "75101")

      expect {
        change_memberships({siret: "13002526500013", insee_code: "75101", role: "local_administrator", data_stream_codes: []})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => [grants_all_message]}})
    end

    it "refuses a creation missing its organization, its role and its codes" do
      expect { change_memberships({job_title: "Officier"}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {
        "siret" => ["doit être rempli(e)"],
        "insee_code" => ["doit être rempli(e)"],
        "role" => ["doit être rempli(e)"],
        "data_stream_codes" => ["doit être fournie : une liste de codes, vide pour un administrateur local qui a accès à tous les flux"]
      }})
    end

    it "refuses a creation in an organization the referential does not know" do
      stub_hub_api_organization_not_found(siret: "13002526500013")
      stub_hub_api_v2_data_stream(code: "DECES")

      expect {
        change_memberships({siret: "13002526500013", insee_code: "75101", role: "member", data_stream_codes: ["DECES"]})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"siret" => ["ne désigne, avec ce code INSEE, aucune organisation du référentiel"]}})
    end

    # Un motif établi l'emporte sur l'indisponibilité, même rangé sur un élément seulement.
    it "answers the unknown organization of an element rather than 503 when the data stream referential fails" do
      stub_hub_api_organization_not_found(siret: "13002526500013")
      stub_hub_api_v2_data_stream_error(code: "DECES")

      expect {
        change_memberships({siret: "13002526500013", insee_code: "75101", role: "member", data_stream_codes: ["DECES"]})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"siret" => ["ne désigne, avec ce code INSEE, aucune organisation du référentiel"]}})
    end

    it "refuses more than 50 elements, writing nothing and asking no referential" do
      expect(HubApiV1::Organization).not_to receive(:find)
      expect(HubApiV1::V2::DataStream).not_to receive(:find)
      elements = Array.new(51) { |n| {siret: format("217500%08d", n), insee_code: "75056", role: "member", data_stream_codes: ["CERTDC"]} }

      expect { change_memberships(*elements) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"base" => ["ne peut pas compter plus de 50 rattachements"]})
    end

    it "refuses more than 100 distinct data stream codes over the list, writing nothing and asking hub-api nothing" do
      expect(HubApiV1::V2::DataStream).not_to receive(:find)
      other = attach(agent, siret: "21690123400019", insee_code: "69123")
      first, second = [1..60, 61..120].map { |range| range.map { format("CODE%03d", it) } }

      expect {
        change_memberships({id: membership.id, data_stream_codes: first}, {id: other.id, data_stream_codes: second})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"base" => ["ne peut pas demander la vérification de plus de 100 codes de flux distincts"]})
    end

    # Une étape qui vise un élément sans form a un défaut : le refus ne se rabat pas sur un motif vague.
    it "raises on a refusal aimed at a position that has no element form" do
      failure = double("result", success?: false, refusals: [[:unknown_organization, {membership: 7}]])
      expect(API::Internal::V1::Agents::Update).to receive(:call).and_return(failure)

      expect { change_memberships({id: membership.id, job_title: "Archiviste"}) }
        .to raise_error(ArgumentError, "aucun élément de rattachement à la position 7")
    end

    it "answers 503 when the organization referential does not answer" do
      stub_hub_api_organization_error(siret: "13002526500013")
      stub_hub_api_v2_data_stream(code: "DECES")

      expect {
        change_memberships({siret: "13002526500013", insee_code: "75101", role: "member", data_stream_codes: ["DECES"]})
      }.not_to change { written }

      expect(response).to have_http_status(:service_unavailable)
      expect(json).to eq("error" => "service_unavailable", "message" => "Le référentiel V1 ne répond pas. Réessayez dans quelques instants.")
    end

    it "answers 503 when the data stream referential does not answer" do
      stub_hub_api_v2_data_stream_error(code: "DECES")

      expect { change_memberships({id: membership.id, data_stream_codes: ["DECES"]}) }.not_to change { written }

      expect(response).to have_http_status(:service_unavailable)
      expect(json).to eq("error" => "service_unavailable", "message" => "Le référentiel V1 ne répond pas. Réessayez dans quelques instants.")
    end

    it "refuses an unknown added code on its element" do
      stub_hub_api_v2_data_stream_not_found(code: "INCONNU")

      expect { change_memberships({id: membership.id, role: "local_administrator", data_stream_codes: ["INCONNU"]}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => ["contient un code de flux inconnu du référentiel : « INCONNU »"]}})
    end

    it "removes a membership on _destroy, with its habilitations and its sessions, and keeps the others" do
      other = attach(agent, siret: "13002526500013", insee_code: "75101", codes: ["DECES"])
      kept_session = create(:provider_session, membership: other)
      removed_session = create(:provider_session, membership:)

      change_memberships({id: membership.id, _destroy: true})

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].map { it["id"] }).to eq([other.id])
      expect(Membership.exists?(membership.id)).to be(false)
      expect(DataStreamAccess.where(membership_id: membership.id)).to be_empty
      expect(ProviderSession.exists?(removed_session.id)).to be(false)
      expect(other.reload.data_stream_codes).to eq(["DECES"])
      expect(ProviderSession.exists?(kept_session.id)).to be(true)
      expect(Event.sole).to have_attributes(
        event_type: "membership.deleted",
        eventable_id: membership.id,
        metadata: {
          "api_client" => "admin-portal",
          "api_client_uid" => admin_portal.uid,
          "request_id" => response.headers["X-Request-Id"],
          "declared_actor" => "admin-national-42",
          "email" => "alice.martin@ville.fr",
          "siret" => "21750056000016",
          "insee_code" => "75056",
          "role" => "member",
          "data_stream_codes" => ["CERTDC"]
        }
      )
    end

    # Le retrait libère l'organisation : la nouvelle est créée dans le même appel, en une transaction.
    it "changes the SIRET of a membership in one call, by removing it and creating another" do
      stub_hub_api_organization_found(siret: "13002526500013", type: "SI", branch_code: "75101")
      stub_hub_api_v2_data_stream(code: "CERTDC")

      change_memberships(
        {id: membership.id, _destroy: true},
        {siret: "13002526500013", insee_code: "75101", role: "member", data_stream_codes: ["CERTDC"]}
      )

      expect(response).to have_http_status(:ok)
      expect(json["memberships"].sole).to include("siret" => "13002526500013", "insee_code" => "75101", "data_stream_codes" => ["CERTDC"])
      expect(Membership.exists?(membership.id)).to be(false)
      expect(Event.order(:created_at).pluck(:event_type)).to contain_exactly("membership.deleted", "membership.created")
    end

    it "traces every change of one call under the same request id and declared actor" do
      other = attach(agent, siret: "13002526500013", insee_code: "75101", codes: ["DECES"])
      stub_hub_api_organization_found(siret: "21690123400019", type: "SI", branch_code: "69123")
      stub_hub_api_v2_data_stream(code: "AEC")

      correct(agent.id, {agent: {email: "alice.dupont@ville.fr", memberships: [
        {id: membership.id, job_title: "Officier"},
        {id: other.id, _destroy: true},
        {siret: "21690123400019", insee_code: "69123", role: "member", data_stream_codes: ["AEC"]}
      ]}})

      expect(response).to have_http_status(:ok)
      expect(Event.pluck(:event_type)).to contain_exactly("agent.updated", "membership.updated", "membership.deleted", "membership.created")
      expect(Event.pluck(Arel.sql("metadata->>'request_id'"), Arel.sql("metadata->>'declared_actor'")).uniq)
        .to eq([[response.headers["X-Request-Id"], "admin-national-42"]])
      expect(Event.where.not(event_type: "agent.updated").pluck(Arel.sql("metadata->>'email'")).uniq).to eq(["alice.dupont@ville.fr"])
    end

    # Ni [null] ni null ne doivent devenir une liste vide : elle donnerait tous les flux à un administrateur local.
    [[nil], nil, "CERTDC", [{"code" => "CERTDC"}]].each do |codes|
      it "refuses data_stream_codes that are not a list of strings (#{codes.inspect})" do
        expect { change_memberships({id: membership.id, role: "local_administrator", data_stream_codes: codes}) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => ["doit être une liste de codes"]}})
      end
    end

    # Décocher le dernier flux d'un administrateur local lui ouvrirait tous les flux, sans que rien ne le confirme.
    it "refuses to empty the list of a local administrator without the flag" do
      membership.update!(role: "local_administrator")

      expect { change_memberships({id: membership.id, data_stream_codes: []}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => [grants_all_message]}})
    end

    it "refuses to promote a member to local administrator with an empty list without the flag" do
      expect {
        change_memberships({id: membership.id, role: "local_administrator", data_stream_codes: [], all_data_streams: false})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => [grants_all_message]}})
    end

    ["true", 1, nil, [true]].each do |flag|
      it "refuses a flag that is not a JSON boolean (#{flag.inspect})" do
        membership.update!(role: "local_administrator")

        expect { change_memberships({id: membership.id, data_stream_codes: [], all_data_streams: flag}) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"all_data_streams" => ["doit être le booléen JSON true ou false"]}})
      end
    end

    it "refuses the flag on a member" do
      expect { change_memberships({id: membership.id, job_title: "Officier", all_data_streams: true}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"all_data_streams" => ["ne s'emploie qu'avec une liste vide pour un administrateur local"]}})
    end

    it "refuses the flag with a list that is not empty" do
      membership.update!(role: "local_administrator")

      expect { change_memberships({id: membership.id, data_stream_codes: ["CERTDC"], all_data_streams: true}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"all_data_streams" => ["ne s'emploie qu'avec une liste vide pour un administrateur local"]}})
    end

    it "refuses to empty the habilitations of a member" do
      expect { change_memberships({id: membership.id, data_stream_codes: []}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => ["doit compter au moins un code pour un membre"]}})
    end

    it "refuses to turn a local administrator with access to every data stream into a member without code" do
      administrator = attach(create(:agent), siret: "13002526500013", codes: [])
      administrator.update!(role: "local_administrator")

      expect { change_memberships({id: administrator.id, role: "member"}, agent_id: administrator.agent_id) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => ["doit compter au moins un code pour un membre"]}})
    end

    it "refuses every invalid field of an element together" do
      expect {
        change_memberships({id: membership.id, role: "", job_title: "a" * 256, phone_number: "123", data_stream_codes: ["CERT DC"]})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {
        "role" => ["doit être rempli(e)"],
        "job_title" => ["est trop long (pas plus de 255 caractères)"],
        "phone_number" => ["n'est pas valide"],
        "data_stream_codes" => ["contient un code invalide : « CERT DC »"]
      }})
    end

    [["role", ["local_administrator"]], ["job_title", ["Officier"]], ["phone_number", {"number" => "+33123456789"}], ["mobile_phone_number", true]].each do |field, value|
      it "refuses a non-scalar #{field} instead of dropping it (#{value.inspect})" do
        expect { change_memberships({:id => membership.id, field => value}) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json["memberships"]["0"].keys).to eq([field])
      end
    end

    # Ignorée, la demande de changer d'organisation passerait pour faite.
    it "refuses a different siret and insee code on an existing membership instead of ignoring them" do
      expect {
        change_memberships({id: membership.id, role: "local_administrator", siret: "13002526500013", insee_code: "75101"})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      immutable = "ne se modifie pas : retirez le rattachement par _destroy et ajoutez-en un nouveau dans la même liste"
      expect(json).to eq("memberships" => {"0" => {"siret" => [immutable], "insee_code" => [immutable]}})
    end

    # Point d'attention : une entrée mal formée est un motif, jamais une 500.
    ["pas une liste", {"id" => "x"}, nil, 5].each do |memberships|
      it "refuses memberships that is not a list (#{memberships.inspect})" do
        expect { correct(agent.id, {agent: {memberships:}}) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"base" => ["doit être une liste de rattachements"]})
      end
    end

    ["rattachement", 5, nil, [], true].each do |element|
      it "refuses an element that is not an object (#{element.inspect})" do
        expect { change_memberships(element) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"base" => ["doit être un objet"]}})
      end
    end

    ["true", 1, nil, [true]].each do |destroy|
      it "refuses a _destroy that is not a JSON boolean (#{destroy.inspect})" do
        expect { change_memberships({id: membership.id, _destroy: destroy}) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"_destroy" => ["doit être le booléen JSON true ou false"]}})
      end
    end

    [5, nil, ["x"], {"id" => "x"}].each do |id|
      it "refuses an id that is not a string (#{id.inspect})" do
        expect { change_memberships({id:, job_title: "Officier"}) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"id" => ["doit être l'identifiant d'un rattachement, en chaîne de caractères"]}})
      end
    end

    it "refuses an id cited twice, on the second element" do
      expect { change_memberships({id: membership.id, job_title: "Officier"}, {id: membership.id, job_title: "Agent"}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"1" => {"id" => ["désigne un rattachement déjà cité plus haut dans la liste"]}})
    end

    # Point d'attention : le message est celui d'un id inconnu, il ne dit pas que le rattachement existe ailleurs.
    [{job_title: "Officier"}, {_destroy: true}].each do |change|
      it "refuses the membership of another agent as unknown, revealing nothing of it (#{change})" do
        other = attach(create(:agent), siret: "13002526500013")

        expect { change_memberships({id: other.id, **change}) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"id" => [unknown_id_message]}})
      end
    end

    it "refuses an unknown membership id" do
      expect { change_memberships({id: SecureRandom.uuid, _destroy: true}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"id" => [unknown_id_message]}})
    end

    # Point d'attention : pour retirer tout accès à un agent, on le supprime.
    it "refuses to remove every membership" do
      other = attach(agent, siret: "13002526500013", insee_code: "75101")

      expect { change_memberships({id: membership.id, _destroy: true}, {id: other.id, _destroy: true}) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"base" => ["doit contenir au moins un rattachement"]})
    end

    # Point d'attention : la base refuserait le second rattachement par son index unique.
    it "refuses to create a membership in an organization the agent already has" do
      expect(HubApiV1::Organization).not_to receive(:find)
      stub_hub_api_v2_data_stream(code: "CERTDC")

      expect {
        change_memberships({siret: "21750056000016", insee_code: "75056", role: "member", data_stream_codes: ["CERTDC"]})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"siret" => ["déjà présent dans la liste"]}})
    end

    it "refuses to create a membership under a SIRET the agent already has, with another insee code" do
      expect(HubApiV1::Organization).not_to receive(:find)
      stub_hub_api_v2_data_stream(code: "CERTDC")

      expect {
        change_memberships({siret: "21750056000016", insee_code: "75101", role: "member", data_stream_codes: ["CERTDC"]})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq("memberships" => {"0" => {"insee_code" => ["diffère de celui d'un autre rattachement de la liste au même SIRET"]}})
    end

    # La forme de la spécification : la liste sous `base`, chaque élément sous sa position, en chaîne.
    it "answers the reasons of the identity, of the list and of its elements together" do
      other = attach(create(:agent), siret: "13002526500013")

      expect {
        correct(agent.id, {agent: {email: "pas-une-adresse", memberships: [{id: membership.id, _destroy: true}, "rattachement", {id: other.id}]}})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq(
        "email" => ["n'est pas valide"],
        "memberships" => {
          "base" => ["doit contenir au moins un rattachement"],
          "1" => {"base" => ["doit être un objet"]},
          "2" => {"id" => [unknown_id_message]}
        }
      )
    end

    it "answers the reasons of the referential and of the list on their elements, after the identity" do
      stub_hub_api_organization_found(siret: "13002526500013", type: "SI", branch_code: "75101")
      stub_hub_api_organization_not_found(siret: "21690123400019")
      stub_hub_api_v2_data_stream(code: "DECES")

      expect {
        correct(agent.id, {agent: {email: "pas-une-adresse", memberships: [
          {id: membership.id, job_title: "Officier"},
          {siret: "13002526500013", insee_code: "75101", role: "member", data_stream_codes: ["DECES"]},
          {siret: "21690123400019", insee_code: "69123", role: "member", data_stream_codes: ["DECES"]},
          {siret: "13002526500013", insee_code: "75101", role: "member", data_stream_codes: ["DECES"]}
        ]}})
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json).to eq(
        "email" => ["n'est pas valide"],
        "memberships" => {
          "2" => {"siret" => ["ne désigne, avec ce code INSEE, aucune organisation du référentiel"]},
          "3" => {"siret" => ["déjà présent dans la liste"]}
        }
      )
    end

    context "with a concurrent call between the checks and the write" do
      # L'appel concurrent passe après les vérifications, avant le verrou de Save.
      def concurrently(&change)
        expect(API::Internal::V1::Agents::Shared::EnsureNoRefusal).to receive(:call!).and_wrap_original do |original, context|
          original.call(context)
          change.call
        end
      end

      # La liste vide, valide contre l'état lu au début, ferait d'un administrateur local rétrogradé un
      # membre sans habilitation.
      it "refuses with its reasons a request that a concurrent change makes invalid" do
        membership.update!(role: "local_administrator")
        concurrently { Membership.find(membership.id).update!(role: "member") }

        change_memberships({id: membership.id, data_stream_codes: [], all_data_streams: true})

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {
          "all_data_streams" => ["ne s'emploie qu'avec une liste vide pour un administrateur local"],
          "data_stream_codes" => ["doit compter au moins un code pour un membre"]
        }})
        expect(membership.data_stream_accesses.pluck(:data_stream_code)).to eq(["CERTDC"])
        expect(Event.count).to eq(0)
      end

      # Sans code au début, l'administrateur local n'avait rien à confirmer ; la liste vide lui ouvrirait
      # tous les flux sans confirmation une fois un code accordé.
      it "refuses an unconfirmed empty list once a concurrent call has granted a code" do
        membership.update!(role: "local_administrator")
        DataStreamAccess.where(membership:).delete_all
        concurrently { create(:data_stream_access, membership: Membership.find(membership.id), data_stream_code: "CERTDC") }

        change_memberships({id: membership.id, data_stream_codes: []})

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"data_stream_codes" => [grants_all_message]}})
        expect(membership.data_stream_accesses.pluck(:data_stream_code)).to eq(["CERTDC"])
        expect(Event.count).to eq(0)
      end

      # Point d'attention : la demande est rejugée sous le verrou, et l'adresse n'est pas écrite seule.
      it "refuses the modification of a membership a concurrent call has removed, writing nothing" do
        other = attach(agent, siret: "13002526500013", insee_code: "75101")
        concurrently { Membership.find(membership.id).destroy! }

        correct(agent.id, {agent: {email: "alice.dupont@ville.fr", memberships: [{id: membership.id, job_title: "Officier"}]}})

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"id" => [unknown_id_message]}})
        expect(agent.reload.email).to eq("alice.martin@ville.fr")
        expect(agent.memberships).to eq([other])
        expect(Event.count).to eq(0)
      end

      # Point d'attention : pas de 500 sur l'index unique, la course est rejugée sous le verrou.
      it "refuses a creation in an organization a concurrent call has just attached the agent to" do
        stub_hub_api_organization_found(siret: "13002526500013", type: "SI", branch_code: "75101")
        stub_hub_api_v2_data_stream(code: "DECES")
        concurrently { attach(Agent.find(agent.id), siret: "13002526500013", insee_code: "75101") }

        change_memberships({siret: "13002526500013", insee_code: "75101", role: "member", data_stream_codes: ["DECES"]})

        expect(response).to have_http_status(:unprocessable_content)
        expect(json).to eq("memberships" => {"0" => {"siret" => ["déjà présent dans la liste"]}})
        expect(agent.memberships.count).to eq(2)
        expect(Event.count).to eq(0)
      end
    end

    # hub-api n'a que le droit d'enregistrer : il ne modifie pas un rattachement.
    it "refuses a client holding only internal:agents:create without writing the memberships" do
      registrar = create(:oauth_application, :with_agent_registration_right)

      expect {
        change_memberships({id: membership.id, role: "local_administrator", data_stream_codes: [], all_data_streams: true}, application: registrar)
      }.not_to change { written }

      expect(response).to have_http_status(:forbidden)
      expect(json).to eq("error" => "forbidden", "message" => "Ce client n'a pas le droit d'effectuer cette opération.")
    end

    it "refuses a client holding only internal:agents:read without writing the memberships" do
      reader = create(:oauth_application, :with_agent_read_right)

      expect { change_memberships({id: membership.id, _destroy: true}, application: reader) }.not_to change { written }

      expect(response).to have_http_status(:forbidden)
      expect(json).to include("error" => "forbidden")
    end

    it_behaves_like "a write requiring the declared actor" do
      def write_as(actor) = change_memberships({id: membership.id, job_title: "Officier d'état civil"}, actor:)
    end
  end
end
