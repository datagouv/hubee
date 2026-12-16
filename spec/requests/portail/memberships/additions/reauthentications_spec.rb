# frozen_string_literal: true

require "rails_helper"

# Le départ vers ProConnect de l'ajout d'un agent : le garde de l'action sensible, sans autre effet. La
# marge de 5 minutes laisse à l'administrateur le temps de remplir le formulaire que la preuve ouvre.
RSpec.describe "Portail::Memberships::Additions::Reauthentications", type: :request do
  let(:logout_url) { "https://proconnect.test/api/v2/session/end" }

  def local_link
    OrganizationLink.find_by!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE)
  end

  def proof_purpose = "agent_addition:#{local_link.id}"

  def expect_reauthentication_logout
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url).and_return(logout_url)
  end

  def grant_proof(age:)
    grant_reauthentication(purpose: proof_purpose)
    ProviderSession.granted.sole.update!(reauthenticated_at: age.ago)
  end

  it "redirects a signed-out visitor to the home page" do
    post "/agents/nouveau/reauthentification"

    expect(response).to redirect_to(root_path)
  end

  # Le rôle × habilitation entier : seul le rôle ouvre l'ajout.
  it "refuses a member habilitated on a data stream, without departing for ProConnect" do
    sign_in_member(data_stream_codes: ["CERTDC"])
    expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

    post "/agents/nouveau/reauthentification"

    expect(response).to have_http_status(:not_found)
    expect(session[:reauthentication]).to be_nil
  end

  {
    "a local administrator habilitated on a data stream" => ["CERTDC"],
    "a local administrator without habilitation" => []
  }.each do |agent, codes|
    it "departs for a reauthentication for #{agent}" do
      sign_in_local_administrator(data_stream_codes: codes)
      expect_reauthentication_logout

      post "/agents/nouveau/reauthentification"

      expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
    end
  end

  it "departs for a reauthentication when the proof expires within 5 minutes" do
    sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    grant_proof(age: 11.minutes)
    expect_reauthentication_logout

    post "/agents/nouveau/reauthentification"

    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
    expect(session[:reauthentication]).to include("action" => "agent_addition", "purpose" => proof_purpose,
      "return_to" => "/agents/nouveau")
  end

  it "goes back to the form with a proof outside the margin" do
    sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    grant_proof(age: 5.minutes)
    expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

    post "/agents/nouveau/reauthentification"

    expect(response).to redirect_to("/agents/nouveau")
  end
end
