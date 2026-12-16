# frozen_string_literal: true

require "rails_helper"

# Le départ vers ProConnect de la modification d'un agent, depuis sa fiche : le garde de l'action sensible, sans
# autre effet, après la lecture du rattachement visé. La marge de 5 minutes laisse le temps de remplir le formulaire.
RSpec.describe "Portail::Memberships::Modifications::Reauthentications", type: :request do
  let(:logout_url) { "https://proconnect.test/api/v2/session/end" }

  def local_link
    OrganizationLink.find_by!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE)
  end

  def proof_purpose = "agent_update:#{local_link.id}"

  def colleague = create(:membership, organization_link: local_link, data_stream_codes: ["CERTDC"])

  def expect_reauthentication_logout
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url).and_return(logout_url)
  end

  def grant_proof(age:, purpose: proof_purpose)
    grant_reauthentication(purpose:)
    ProviderSession.granted.sole.update!(reauthenticated_at: age.ago)
  end

  it "redirects a signed-out visitor to the home page" do
    post "/agents/#{create(:membership).id}/modifier/reauthentification"

    expect(response).to redirect_to(root_path)
  end

  it "refuses a member habilitated on a data stream, without departing for ProConnect" do
    sign_in_member(data_stream_codes: ["CERTDC"])
    target = colleague
    expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

    post "/agents/#{target.id}/modifier/reauthentification"

    expect(response).to have_http_status(:not_found)
    expect(session[:reauthentication]).to be_nil
  end

  # La 404 d'une page inexistante : seul le journal dit le refus.
  it "refuses the agent of another organisation, without departing for ProConnect, the refusal logged" do
    agent = sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    path = "/agents/#{create(:membership).id}/modifier/reauthentification"
    expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

    events = capture_semantic_logger_events { post path }

    expect(response).to have_http_status(:not_found)
    expect(session[:reauthentication]).to be_nil
    expect(events).to include(be_a_semantic_logger_event(level: :info, message: "Décision d'accès", payload_includes: {
      event: "Portail::Access::Refusal", reason: :out_of_perimeter, path:, agent_id: agent.id
    }))
  end

  {
    "a local administrator habilitated on a data stream" => ["CERTDC"],
    "a local administrator without habilitation" => []
  }.each do |agent, codes|
    it "departs for a reauthentication for #{agent}, back to the page of the agent" do
      sign_in_local_administrator(data_stream_codes: codes)
      target = colleague
      expect_reauthentication_logout

      post "/agents/#{target.id}/modifier/reauthentification"

      expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
      expect(session[:reauthentication]).to include("action" => "agent_update", "purpose" => proof_purpose,
        "return_to" => "/agents/#{target.id}")
    end
  end

  it "goes back to the page of the agent with a proof made for the addition of an agent" do
    sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    grant_proof(age: 0.minutes, purpose: "agent_addition:#{local_link.id}")
    target = colleague
    expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

    post "/agents/#{target.id}/modifier/reauthentification"

    expect(response).to redirect_to("/agents/#{target.id}")
  end

  it "departs for a reauthentication when the proof expires within 5 minutes" do
    sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    grant_proof(age: 11.minutes)
    target = colleague
    expect_reauthentication_logout

    post "/agents/#{target.id}/modifier/reauthentification"

    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
  end

  it "goes back to the page of the agent with a proof outside the margin" do
    sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    grant_proof(age: 5.minutes)
    target = colleague
    expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

    post "/agents/#{target.id}/modifier/reauthentification"

    expect(response).to redirect_to("/agents/#{target.id}")
  end

  # Le parcours entier : la réauthentification revient sur la fiche de l'agent.
  it "comes back to the page of the agent with a proof of the update of an agent" do
    agent = sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    target = colleague
    mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa", amr: ["mfa"])

    reauthenticate(from: "/agents/#{target.id}/modifier/reauthentification")

    expect(response).to redirect_to("/agents/#{target.id}")
    expect(ProviderSession.granted.sole.reauthenticated_for).to eq(proof_purpose)
  end

  it "asks for a second factor when the reauthentication comes back without one" do
    agent = sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    target = colleague
    mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd"])

    reauthenticate(from: "/agents/#{target.id}/modifier/reauthentification")

    expect(response).to redirect_to("/agents/#{target.id}")
    expect(flash[:alert]).to eq("Modifier un agent exige une connexion avec un second facteur. Recommencez en le " \
      "validant dans ProConnect.")
    expect(ProviderSession.granted.sole.reauthenticated_at).to be_nil
  end
end
