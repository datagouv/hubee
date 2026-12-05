# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Reauthentications::Complete do
  subject(:result) do
    described_class.call(code: "the-code", nonce: "nonce-1", provider_session:, purpose: "credentials:42",
      level: :very_sensitive, kind: :reauthentication)
  end

  # Les cas d'échec des étapes partagées (agent inconnu, autre organisation, autre `sub`) sont éprouvés
  # dans leurs propres specs : ne restent ici que ceux qui disent l'ordre de la chaîne.
  let(:membership) do
    create(:membership, agent: create(:agent, provider_sub: "sub-agent", email: "agent@example.gouv.fr"),
      organization_link: create(:organization_link, siret: "99999999911111"), role: "local_administrator")
  end
  let(:provider_session) do
    create(:provider_session, membership:, provider_id_token: "old-token", provider_sid: "sid-sign-in", acr: "eidas1-mfa")
  end

  around do |example|
    original_client_id = ENV["PROCONNECT_CLIENT_ID"]
    ENV["PROCONNECT_CLIENT_ID"] = "client-abc"
    example.run
  ensure
    ENV["PROCONNECT_CLIENT_ID"] = original_client_id
  end

  def proconnect_returns(sub: "sub-agent", email: "agent@example.gouv.fr", siret: "99999999911111",
    acr: "eidas1-mfa", amr: ["mfa"], sid: "sid-reauthentication")
    expect(Portail::ProConnect::Client).to receive(:exchange).with(code: "the-code").and_return(
      Portail::ProConnect::Client::Tokens.new(id_token: "new-token",
        info: Portail::ProConnect::Client::Info.new(email:, first_name: "Alex", last_name: "Martin"),
        siret:, idp_id: "idp-1", organization_label: "Mairie de Test")
    )
    expect(Portail::ProConnect::TokenVerifier).to receive(:call).and_return(sub:, amr:, acr:, sid:)
  end

  before { freeze_time }

  it "records a proof for the purpose and adopts the new id_token" do
    proconnect_returns

    expect(result).to be_success
    expect(provider_session.reload).to have_attributes(reauthenticated_at: Time.current,
      reauthenticated_for: "credentials:42", provider_id_token: "new-token", acr: "eidas1-mfa", amr: ["mfa"])
  end

  # Le collègue qui empêche la déconnexion revient par la session ProConnect de l'agent, encore ouverte.
  it "fails without adopting anything when ProConnect reused the session of the sign-in" do
    proconnect_returns(sid: "sid-sign-in")

    expect(result.error).to eq(:reauthentication_without_logout)
    expect(provider_session.reload).to have_attributes(provider_id_token: "old-token", reauthenticated_at: nil)
  end

  it "fails as a mismatch for another agent of the same organisation" do
    create(:membership, agent: create(:agent, provider_sub: "sub-colleague", email: "collegue@example.gouv.fr"),
      organization_link: membership.organization_link)
    proconnect_returns(sub: "sub-colleague", email: "collegue@example.gouv.fr")

    expect(result).to be_failure
    expect(result.error).to eq(:reauthentication_mismatch)
    expect(provider_session.reload).to have_attributes(provider_id_token: "old-token", reauthenticated_at: nil)
  end

  # La session ProConnect désormais ouverte est celle de l'agent : « Se déconnecter » doit la fermer.
  it "adopts the new id_token even when the identity is not verified" do
    proconnect_returns(acr: "eidas0-mfa", amr: ["mfa"])

    expect(result.error).to eq(:identity_not_verified)
    expect(provider_session.reload).to have_attributes(provider_id_token: "new-token", acr: "eidas1-mfa",
      reauthenticated_at: nil)
  end

  it "emits a granted reauthentication decision" do
    proconnect_returns

    expect { result }.to change(AccessDecision, :count).by(1)
    expect(AccessDecision.last).to have_attributes(outcome: "granted", kind: "reauthentication",
      email: "agent@example.gouv.fr", provider_sub: "sub-agent", siret: "99999999911111", idp_id: "idp-1",
      acr: "eidas1-mfa", agent_id: membership.agent_id, membership_id: membership.id)
  end

  # Le niveau sensible : le second facteur de la connexion, sans identité vérifiée.
  describe "at the sensitive level" do
    subject(:sensitive_result) do
      described_class.call(code: "the-code", nonce: "nonce-1", provider_session:, purpose: "agent_addition:7",
        level: :sensitive, kind: :reauthentication)
    end

    it "records a proof at eidas0-mfa" do
      proconnect_returns(acr: "eidas0-mfa", amr: ["mfa"])

      expect(sensitive_result).to be_success
      expect(provider_session.reload).to have_attributes(reauthenticated_at: Time.current,
        reauthenticated_for: "agent_addition:7", acr: "eidas0-mfa", amr: ["mfa"])
    end

    # eidas1 passe le niveau accepté : sans le second facteur jugé ici, il deviendrait une preuve.
    it "fails without a proof at eidas1 without mfa" do
      proconnect_returns(acr: "eidas1", amr: ["pwd"])

      expect(sensitive_result.error).to eq(:second_factor_required)
      expect(provider_session.reload).to have_attributes(reauthenticated_at: nil, acr: "eidas1-mfa")
    end
  end
end
