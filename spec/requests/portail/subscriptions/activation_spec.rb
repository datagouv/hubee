# frozen_string_literal: true

require "rails_helper"

# L'activation initiale d'un abonnement CERTDC ne demande que le second facteur : la fiche, le formulaire,
# le départ vers ProConnect et l'envoi suivent la même action. Tout autre réglage reste à l'identité
# vérifiée, consommée à l'envoi. Les cas communs aux réglages sont éprouvés dans settings_spec.
RSpec.describe "Portail::Subscriptions activation", type: :request do
  let(:id) { "550e8400-e29b-41d4-a716-446655440000" }
  let(:edit_path) { "/abonnements/#{id}/modifier" }
  let(:subscription_path) { "/abonnements/#{id}" }
  let(:logout_url) { "https://proconnect.test/api/v2/session/end" }

  around { |example| travel_to(Time.zone.local(2026, 12, 5, 10)) { example.run } }

  before { stub_referential_editors }

  def page = Capybara.string(response.body)

  def settings_block = page.find(:xpath, %(//section[h2[normalize-space(.)="Réglages de l'abonnement"]]))

  def unlocked? = page.has_button?("Enregistrer")

  def serve(subscription)
    expect(Portail::HubAPI::Subscriptions).to receive(:find)
      .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE)
      .and_return(build(:portail_subscription_detail, subscription:))
  end

  def expect_reauthentication_logout
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url).and_return(logout_url)
  end

  def expect_activation_write
    expect(Portail::HubAPI::Subscriptions).to receive(:update)
      .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
        read_package: true, read_package_from: nil, access_mode: "portal")
      .and_return(build(:portail_subscription_detail))
  end

  def activate = patch(subscription_path, params: {subscription: {activation: "reading", access_mode: "portal"}})

  def proof_consumed? = ProviderSession.granted.sole.reauthentication_consumed_at.present?

  # Ce que dit la reconnexion au second facteur : l'acr et l'amr de ProConnect, sans identité vérifiée.
  def grant_second_factor_proof(purpose = Portail::Access::Reauthentication.purpose(:subscription_activation, id))
    Portail::Access::Reauthentication.record!(ProviderSession.granted.sole, purpose:,
      id_token: "reauthenticated-id-token", acr: "eidas0-mfa", amr: ["mfa"])
  end

  def grant_settings_proof
    grant_reauthentication(purpose: Portail::Access::Reauthentication.purpose(:subscription_settings, id))
  end

  def expect_proconnect_authorization(essential_acr)
    expect(Portail::ProConnect::Client).to receive(:authorization)
      .with(essential_acr:, login_hint: Agent.sole.email, siret_hint: ProConnectTestHelper::TEST_SIRET)
      .and_return(Portail::ProConnect::Client::Authorization.new(url: "https://proconnect.test/api/v2/authorize",
        state: ProConnectTestHelper::STATE, nonce: ProConnectTestHelper::NONCE))
  end

  def awaiting_certdc = build(:portail_subscription, read_package: false, read_package_from: nil, access_mode: nil)

  describe "a CERTDC subscription awaiting its activation" do
    {
      "a second factor proof for this subscription" => -> { grant_second_factor_proof },
      # Partagée : le second facteur prouvé pour un agent vaut pour l'activation, dans sa durée.
      "a second factor proof for the addition of an agent" => lambda {
        grant_second_factor_proof(Portail::Access::Reauthentication.purpose(:agent_addition, Agent.sole.memberships.sole.organization_link_id))
      },
      "a verified identity proof for this subscription" => -> { grant_settings_proof }
    }.each do |proof, grant|
      context "with #{proof}" do
        before do
          sign_in_local_administrator(data_stream_codes: ["CERTDC"])
          instance_exec(&grant)
        end

        it "links the subscription page to the settings" do
          serve(awaiting_certdc)

          get subscription_path

          expect(response).to have_http_status(:success)
          expect(settings_block).to have_link("Modifier l'abonnement", href: edit_path)
          expect(settings_block).not_to have_css(".proconnect-button")
        end

        it "opens the form until the end of the proof" do
          serve(awaiting_certdc)

          get edit_path

          expect(response).to have_http_status(:success)
          expect(unlocked?).to be(true)
          expect(page).to have_css(".fr-alert--info",
            text: "Vous pouvez activer cet abonnement jusqu'à 10 h 15.")
          expect(page).not_to have_text("Ensuite")
          expect(page).not_to have_text("Identité vérifiée")
        end

        it "goes back to the form from the departure, without leaving for ProConnect" do
          serve(awaiting_certdc)
          expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

          post "#{edit_path}/reauthentification"

          expect(response).to redirect_to(edit_path)
          expect(proof_consumed?).to be(false)
        end

        it "activates the subscription without consuming the proof" do
          serve(awaiting_certdc)
          expect_activation_write

          activate

          expect(response).to redirect_to(subscription_path)
          expect(flash[:notice]).to eq("La réception est activée. Le mode d'accès est maintenant Portail.")
          expect(proof_consumed?).to be(false)
        end
      end
    end

    context "without a proof" do
      before { sign_in_local_administrator(data_stream_codes: ["CERTDC"]) }

      it "offers to confirm the identity with ProConnect on the subscription page and on the form" do
        serve(awaiting_certdc)
        get subscription_path

        expect(response).to have_http_status(:success)
        expect(settings_block).to have_css("button.proconnect-button")
        expect(settings_block).not_to have_link("Modifier l'abonnement")

        serve(awaiting_certdc)
        get edit_path

        expect(response).to have_http_status(:success)
        expect(page).to have_css("button.proconnect-button")
        expect(unlocked?).to be(false)
      end

      it "departs for a second factor reauthentication for the activation, back to the form" do
        serve(awaiting_certdc)
        expect_reauthentication_logout

        post "#{edit_path}/reauthentification"

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "subscription_activation",
          "purpose" => "subscription_activation:#{id}", "return_to" => edit_path)

        expect_proconnect_authorization(Portail::Access::Reauthentication::ESSENTIAL_ACR[:sensitive])
        get reauthentication_start_path

        expect(response).to relay_to_proconnect("https://proconnect.test/api/v2/authorize", heading: "Vérification de votre identité")
      end

      it "departs for a second factor reauthentication on sending, without writing" do
        serve(awaiting_certdc)
        expect(Portail::HubAPI::Subscriptions).not_to receive(:update)
        expect_reauthentication_logout

        activate

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "subscription_activation",
          "purpose" => "subscription_activation:#{id}", "return_to" => edit_path)
      end
    end

    it "refuses a member habilitated on the data stream, even with a second factor proof, before reading anything" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      grant_second_factor_proof
      expect(Portail::HubAPI::Subscriptions).not_to receive(:find)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      activate

      expect(response).to have_http_status(:not_found)
    end
  end

  # Rien ne change : l'identité vérifiée, consommée à l'envoi.
  # `change` : une saisie qui change un réglage, que l'envoi écrit.
  {
    "a CERTDC subscription with a channel, not reading" =>
      {attributes: {read_package: false, access_mode: "portal"}, change: {activation: "reading"}},
    "a CERTDC subscription that reads" =>
      {attributes: {read_package: true, access_mode: "portal"}, change: {activation: "off"}},
    "a CERTDC subscription with a scheduled activation" =>
      {attributes: {read_package: false, read_package_from: 3.days.from_now, access_mode: nil},
       change: {activation: "reading", access_mode: "portal"}},
    "a subscription to another data stream awaiting its activation" =>
      {attributes: {data_stream_code: "SNATED", read_package: false, read_package_from: nil, access_mode: nil},
       change: {activation: "reading", access_mode: "portal"}}
  }.each do |subscription, scenario|
    describe subscription do
      let(:served) { build(:portail_subscription, **scenario[:attributes]) }

      before { sign_in_local_administrator(data_stream_codes: [scenario[:attributes].fetch(:data_stream_code, "CERTDC")]) }

      it "keeps the subscription page and the form locked with a second factor proof" do
        grant_second_factor_proof
        serve(served)
        get subscription_path

        expect(response).to have_http_status(:success)
        expect(settings_block).to have_css("button.proconnect-button")
        expect(settings_block).not_to have_link("Modifier l'abonnement")

        serve(served)
        get edit_path

        expect(response).to have_http_status(:success)
        expect(page).to have_css("button.proconnect-button")
        expect(unlocked?).to be(false)
      end

      it "departs for a verified identity reauthentication with a second factor proof" do
        grant_second_factor_proof
        serve(served)
        expect_reauthentication_logout

        post "#{edit_path}/reauthentification"

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "subscription_settings",
          "purpose" => "subscription_settings:#{id}", "return_to" => edit_path)

        expect_proconnect_authorization(Portail::Access::Reauthentication::ESSENTIAL_ACR[:very_sensitive])
        get reauthentication_start_path

        expect(response).to relay_to_proconnect("https://proconnect.test/api/v2/authorize", heading: "Vérification de votre identité")
      end

      it "departs for a verified identity reauthentication on sending with a second factor proof, without writing" do
        grant_second_factor_proof
        serve(served)
        expect(Portail::HubAPI::Subscriptions).not_to receive(:update)
        expect_reauthentication_logout

        patch(subscription_path, params: {subscription: scenario[:change]})

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "subscription_settings",
          "purpose" => "subscription_settings:#{id}")
      end

      it "departs for a verified identity reauthentication without a proof" do
        serve(served)
        expect_reauthentication_logout

        post "#{edit_path}/reauthentification"

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "subscription_settings")
      end

      it "opens the form with a verified identity proof for this subscription, and consumes it on writing" do
        grant_settings_proof
        serve(served)
        get edit_path

        expect(response).to have_http_status(:success)
        expect(unlocked?).to be(true)
        expect(page).to have_css(".fr-alert--info", text: "Identité vérifiée jusqu'à 10 h 15")

        serve(served)
        expect(Portail::HubAPI::Subscriptions).to receive(:update).and_return(build(:portail_subscription_detail))

        patch(subscription_path, params: {subscription: scenario[:change]})

        expect(response).to redirect_to(subscription_path)
        expect(proof_consumed?).to be(true)
      end
    end
  end
end
