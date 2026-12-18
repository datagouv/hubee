# frozen_string_literal: true

require "rails_helper"

# Le bandeau qui invite l'administrateur local à activer un abonnement CERTDC jamais activé. Le décor : un
# administrateur local habilité sur CERTDC, et la liste des agents, une page hors abonnements.
RSpec.describe "Portail activation notice", type: :request do
  let(:awaiting_id) { "0f8fad5b-d9cb-469f-a165-70867728950e" }

  around do |example|
    originals = ENV.to_h.slice("NOTICE_TITLE", "NOTICE_DESCRIPTION", "NOTICE_TYPE")
    travel_to(Time.zone.local(2026, 12, 5, 10)) { example.run }
  ensure
    %w[NOTICE_TITLE NOTICE_DESCRIPTION NOTICE_TYPE].each { ENV[it] = originals[it] }
  end

  def page = Capybara.string(response.body)

  def awaiting_certdc(id: awaiting_id, **attributes)
    build(:portail_subscription, id:, data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique",
      read_package: false, read_package_from: nil, access_mode: nil, **attributes)
  end

  def serve_subscriptions(*subscriptions)
    allow(Portail::HubAPI::Subscriptions).to receive(:list)
      .and_return(build(:portail_subscription_list, subscriptions:))
  end

  def expect_activation_notice(title: "Votre abonnement aux certificats de décès (CertDC) n'est pas activé.")
    notice = page.find("main#content > .fr-notice.fr-notice--warning")
    expect(notice).to have_css(".fr-notice__title", exact_text: title)
    expect(notice).to have_css(".fr-notice__title + br.fr-hidden.fr-unhidden-sm + .fr-notice__desc",
      exact_text: "Tant qu'il ne l'est pas, votre structure ne reçoit pas ces télédossiers par HubEE.")
    expect(notice).to have_css(".fr-notice__desc + a.fr-notice__link[href='/abonnements/#{awaiting_id}/modifier'][data-turbo='false']",
      exact_text: "Activer l'abonnement")
    expect(notice).to have_no_css("button")
  end

  describe "pages outside the subscriptions" do
    before { sign_in_local_administrator(data_stream_codes: ["CERTDC"]) }

    it "invites to activate a CERTDC subscription on the list of agents" do
      serve_subscriptions(awaiting_certdc)

      get "/agents"

      expect(response).to have_http_status(:success)
      expect_activation_notice
    end

    it "invites to activate a CERTDC subscription on the list of deliveries" do
      serve_subscriptions(awaiting_certdc)

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect_activation_notice
    end

    it "invites to activate a CERTDC subscription on the locked form to add an agent" do
      serve_subscriptions(awaiting_certdc)

      get "/agents/nouveau"

      expect(response).to have_http_status(:success)
      expect_activation_notice
    end

    it "names another data stream of the list by its name, without a title of its own" do
      stub_const("Portail::SECOND_FACTOR_ACTIVATION_DATA_STREAMS", %w[CERTDC SNATED])
      serve_subscriptions(awaiting_certdc(data_stream_code: "SNATED", data_stream_name: "Service national d'accueil téléphonique"))

      get "/agents"

      expect(response).to have_http_status(:success)
      expect_activation_notice(title: "Votre abonnement Service national d'accueil téléphonique n'est pas activé.")
    end

    it "invites to activate the CERTDC subscription awaiting its activation, past an active one" do
      serve_subscriptions(build(:portail_subscription, id: "sub-active", data_stream_code: "CERTDC",
        data_stream_name: "Certificat de décès électronique"), awaiting_certdc)

      get "/agents"

      expect(response).to have_http_status(:success)
      expect_activation_notice
    end

    {
      "an active CERTDC subscription" => -> { awaiting_certdc(read_package: true, access_mode: "portal") },
      "a CERTDC subscription with a scheduled activation" => lambda {
        awaiting_certdc(read_package_from: Time.zone.local(2026, 12, 24), access_mode: "portal")
      },
      "an inactive CERTDC subscription with a channel" => -> { awaiting_certdc(access_mode: "portal") },
      "a subscription to another data stream awaiting its activation" => lambda {
        awaiting_certdc(data_stream_code: "SNATED", data_stream_name: "Service national d'accueil téléphonique")
      },
      "a CERTDC subscription of another organisation" => -> { awaiting_certdc(subscriber: build(:portail_organization, :of_another_organisation)) }
    }.each do |label, subscription|
      it "shows no notice with #{label}" do
        serve_subscriptions(instance_exec(&subscription))

        get "/agents"

        expect(response).to have_http_status(:success)
        expect(page).to have_no_css(".fr-notice")
      end
    end
  end

  describe "subscriptions pages" do
    let(:subscription_id) { "550e8400-e29b-41d4-a716-446655440000" }

    before do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      stub_referential_editors
      serve_subscriptions(awaiting_certdc)
      allow(Portail::HubAPI::Subscriptions).to receive(:find)
        .and_return(build(:portail_subscription_detail, subscription: awaiting_certdc(id: subscription_id)))
    end

    {
      "the list" => "/abonnements",
      "a subscription" => "/abonnements/550e8400-e29b-41d4-a716-446655440000"
    }.each do |label, path|
      it "shows no notice on #{label}" do
        get path

        expect(response).to have_http_status(:success)
        expect(page).to have_no_css(".fr-notice")
      end
    end

    it "shows no notice on the form of the subscription to activate, opened by its proof" do
      grant_reauthentication(purpose: Portail::Access::Reauthentication.purpose(:subscription_activation, subscription_id))
      stub_referential_editors

      get "/abonnements/#{subscription_id}/modifier"

      expect(response).to have_http_status(:success)
      expect(page).to have_button("Enregistrer")
      expect(page).to have_no_css(".fr-notice")
    end

    it "shows no notice with the credentials of a subscription" do
      grant_reauthentication(purpose: "credentials:#{subscription_id}")
      allow(Portail::HubAPI::Subscriptions).to receive(:find).and_return(build(:portail_subscription_detail,
        subscription: build(:portail_subscription, id: subscription_id, access_mode: "api")))
      allow(Portail::HubAPI::Subscriptions).to receive(:credentials).and_return(Portail::Subscription::Credentials.new(
        client_id: "SI-99999999911111-00001-CERTDC", client_secret: HubApiV1::Secret.new(SecureRandom.hex(16))
      ))

      post "/abonnements/#{subscription_id}/identifiants/consultations"

      expect(response).to have_http_status(:success)
      expect(page).to have_no_css(".fr-notice")
    end
  end

  describe "a member" do
    it "shows no notice to a member habilitated on CERTDC, the page alone reading the subscriptions" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      # Le filtre de la liste : le bandeau, lui, ne lit rien pour un membre.
      expect(Portail::HubAPI::Subscriptions).to receive(:list).once
        .and_return(build(:portail_subscription_list, subscriptions: [awaiting_certdc]))

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect(page).to have_no_css(".fr-notice")
    end
  end

  # La page d'ajout verrouillée ne lit pas les abonnements : chaque appel est celui du bandeau.
  describe "hub-api unavailable" do
    before { sign_in_local_administrator(data_stream_codes: ["CERTDC"]) }

    it "shows no notice" do
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

      get "/agents/nouveau"

      expect(response).to have_http_status(:success)
      expect(page).to have_no_css(".fr-notice")
    end

    # Un vrai magasin, le cache de test étant un `null_store`.
    it "asks hub-api again a minute later, not before" do
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::MemoryStore.new)
      expect(Portail::HubAPI::Subscriptions).to receive(:list).once.and_raise(Portail::HubAPI::Unavailable)

      get "/agents/nouveau"
      travel 59.seconds
      get "/agents/nouveau"

      expect(response).to have_http_status(:success)
      expect(page).to have_no_css(".fr-notice")

      expect(Portail::HubAPI::Subscriptions).to receive(:list).once.and_return(build(:portail_subscription_list,
        subscriptions: [awaiting_certdc]))
      travel 2.seconds
      get "/agents/nouveau"

      expect_activation_notice
    end

    it "leaves the other readings of the subscriptions to hub-api" do
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::MemoryStore.new)
      # La page, puis le bandeau ; à la page suivante, la page seule.
      expect(Portail::HubAPI::Subscriptions).to receive(:list).exactly(3).times.and_raise(Portail::HubAPI::Unavailable)

      get "/agents"
      get "/agents"

      expect(response).to have_http_status(:success)
    end
  end

  describe "the notice of the operations team" do
    before do
      ENV["NOTICE_TITLE"] = "Incident en cours"
      ENV["NOTICE_DESCRIPTION"] = "La réception des télédossiers est ralentie."
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
    end

    it "gives way to the activation notice" do
      serve_subscriptions(awaiting_certdc)

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(page).to have_css(".fr-notice", count: 1)
      expect_activation_notice
      expect(page).not_to have_text("Incident en cours")
    end

    it "stays without a subscription to activate" do
      serve_subscriptions(awaiting_certdc(access_mode: "portal"))

      get "/agents"

      expect(response).to have_http_status(:success)
      notice = page.find("main#content > .fr-notice.fr-notice--info")
      expect(notice).to have_css(".fr-notice__title", exact_text: "Incident en cours")
      expect(notice).to have_css(".fr-notice__desc", exact_text: "La réception des télédossiers est ralentie.")
      expect(notice).to have_no_css(".fr-notice__link")
    end
  end
end
