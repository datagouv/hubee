# frozen_string_literal: true

require "rails_helper"

# La fiche d'un agent et sa modification par l'administrateur local : sensible, ouverte 15 minutes par une
# réauthentification faite sur la fiche, ou par celle de l'ajout. Les rattachements sont en base ; les flux proposés
# viennent des abonnements de l'organisation, bouchonnés à Portail::HubAPI (CERTDC et AEC, reçus par le portail).
RSpec.describe "Portail::Memberships modification", type: :request do
  let(:logout_url) { "https://proconnect.test/api/v2/session/end" }

  def page = Capybara.string(response.body)

  def local_link
    OrganizationLink.find_by!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE)
  end

  def own_membership = Membership.find_by!(agent: Agent.find_by!(provider_sub: "sub-membre"))

  def proof_purpose = "agent_update:#{local_link.id}"

  # La preuve posée par une réauthentification faite il y a `age` : l'horloge ne bouge pas, la session
  # ouverte reste neuve.
  def grant_proof(purpose: proof_purpose, age: 0.minutes)
    grant_reauthentication(purpose:)
    ProviderSession.granted.sole.update!(reauthenticated_at: age.ago)
  end

  def sign_in_with_proof(**)
    sign_in_local_administrator(**).tap { grant_proof }
  end

  def colleague(first_name: "Alice", last_name: "Bernard", email: "alice.bernard@ville.fr", **attributes)
    agent = create(:agent, first_name:, last_name:, email:)
    create(:membership, agent:, organization_link: local_link, data_stream_codes: ["CERTDC"], **attributes)
  end

  def expect_reauthentication_logout
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url).and_return(logout_url)
  end

  def modify(membership, data_stream_scope: nil, **fields)
    patch "/agents/#{membership.id}", params: {membership: fields, data_stream_scope:}.compact
  end

  def stub_api_only_subscriptions
    allow(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list, subscriptions: [
      build(:portail_subscription, data_stream_code: "DEMO_API", access_mode: "api")
    ]))
  end

  def written = [Membership.count, DataStreamAccess.count, Event.count, Membership.maximum(:updated_at)]

  def section_titles = page.all("form section.fr-border-default--grey > h2").map(&:text)

  # La 404 d'un refus est celle d'une page inexistante : seul le journal les sépare.
  def a_refusal_on(path)
    be_a_semantic_logger_event(level: :info, message: "Décision d'accès", payload_includes: {
      event: "Portail::Access::Refusal", reason: :out_of_perimeter, path:, membership_id: own_membership.id
    })
  end

  describe "GET /agents/:id" do
    def summary(heading) = page.find(:xpath, "//section[h2[normalize-space()='#{heading}']]")

    def banner = page.find("#membership-summary")

    def proconnect_departure(target) = "form[action='/agents/#{target.id}/modifier/reauthentification'][data-turbo='false']"

    it "redirects a signed-out visitor to the home page" do
      get "/agents/#{create(:membership).id}"

      expect(response).to redirect_to(root_path)
    end

    # Une 404 comme sur la liste, avant toute lecture de l'amont.
    it "refuses the page to a member habilitated on a data stream, the refusal logged" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      target = colleague
      expect(Portail::HubAPI::Subscriptions).not_to receive(:list)

      events = capture_semantic_logger_events { get "/agents/#{target.id}" }

      expect(response).to have_http_status(:not_found)
      expect(page).to have_css("h1", text: "Page introuvable")
      expect(events).to include(a_refusal_on("/agents/#{target.id}"))
    end

    {
      "another organisation" => -> { create(:membership).id },
      "an organisation sharing the SIRET" => -> {
        create(:membership, organization_link: OrganizationLink.create!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: "00002")).id
      },
      "an unknown identifier" => -> { "not-an-id" }
    }.each do |case_name, target_id|
      it "refuses the agent of #{case_name}, the refusal logged" do
        sign_in_with_proof
        id = instance_exec(&target_id)
        expect(Portail::HubAPI::Subscriptions).not_to receive(:list)

        events = capture_semantic_logger_events { get "/agents/#{id}" }

        expect(response).to have_http_status(:not_found)
        expect(page).to have_css("h1", text: "Page introuvable")
        expect(events).to include(a_refusal_on("/agents/#{id}"))
      end
    end

    {
      "a local administrator habilitated on a data stream" => ["CERTDC"],
      "a local administrator without habilitation" => []
    }.each do |agent, codes|
      it "shows a colleague read-only, locked behind the ProConnect button, to #{agent}" do
        sign_in_local_administrator(data_stream_codes: codes)
        target = colleague(job_title: "Juriste", phone_number: "+33142762000", data_stream_codes: ["CERTDC", "HORS"])
        stub_organisation_subscriptions

        get "/agents/#{target.id}"

        expect(response).to have_http_status(:success)
        expect(page).to have_title("Agent Alice Bernard - HubEE", exact: true)
        expect(page).to have_css("h1", exact_text: "Alice Bernard")
        expect(page.all(".fr-breadcrumb__list li").map(&:text)).to eq(["Accueil", "Les agents de ma structure", "Alice Bernard"])
        expect(page).to have_css(".fr-breadcrumb__link[href='/agents']")
        expect(page).to have_css("h1 + p", exact_text: "Aucune connexion au portail")
        expect(banner).to have_text(/Adresse électronique\s+alice\.bernard@ville\.fr\s+Rôle\s+Membre\s+Accès au portail\s+Actif/)
        expect(banner).to have_css(".fr-badge", exact_text: "Membre")
        expect(banner).to have_css(".fr-badge--success", exact_text: "Actif")
        expect(page.all("section > h2").map { it.text.strip }).to eq(["Modifier cet agent", "Habilitations", "Coordonnées"])
        expect(summary("Habilitations").all(".fr-tag").map(&:text))
          .to eq(["Certificat de décès électronique", "HORS · non abonné"])
        expect(summary("Habilitations")).not_to have_text("Membre")
        expect(summary("Habilitations")).not_to have_text("Tous les flux de la structure")
        expect(summary("Coordonnées")).to have_text(/Fonction\s+Juriste\s+Téléphone\s+01 42 76 20 00\s+Téléphone mobile\s+—/)
        expect(summary("Coordonnées").all("dd.fr-text--bold").map(&:text)).to eq(["Juriste", "01 42 76 20 00", "—"])
        expect(page).to have_text("Sa fonction, ses téléphones, son rôle, ses habilitations et son accès au portail.")
        expect(page).to have_css("#agent-modification-reauthentication",
          text: "Modifier un agent demande de confirmer votre identité avec ProConnect : vous serez déconnecté de " \
            "ProConnect, y compris de vos autres services, puis invité à vous reconnecter.")
        expect(page).to have_css("#{proconnect_departure(target)} button.proconnect-button" \
          "[aria-describedby='agent-modification-reauthentication']")
        expect(page).not_to have_link("Modifier")
        expect(page).not_to have_css("a[href='/agents/#{target.id}/modifier']")
      end
    end

    {
      "habilitated on a data stream" => [["CERTDC"], ["Certificat de décès électronique"], false],
      "without habilitation, on every data stream received by the portal" => [[], ["AEC", "Certificat de décès électronique"], true]
    }.each do |case_name, (codes, tags, every)|
      it "shows a local administrator #{case_name}, his role in the banner, his habilitations apart" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        target = colleague(role: "local_administrator", data_stream_codes: codes)
        stub_organisation_subscriptions

        get "/agents/#{target.id}"

        expect(response).to have_http_status(:success)
        expect(banner).to have_css(".fr-badge", exact_text: "Administrateur local")
        expect(summary("Habilitations").all(".fr-tag").map(&:text)).to eq(tags)
        expect(summary("Habilitations").has_css?("p.fr-text--bold", exact_text: "Tous les flux de la structure")).to be(every)
      end
    end

    it "tells the day and the hour of the last connection under the name" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      target = colleague(last_signed_in_at: Time.zone.local(2026, 12, 15, 14, 30))
      stub_organisation_subscriptions

      get "/agents/#{target.id}"

      expect(page).to have_css("h1 + p", exact_text: "Dernière connexion le 15/12/2026 à 14 h 30")
    end

    # La forme du formulaire : un numéro étranger n'a pas de forme nationale.
    it "shows the phones as the form does, a foreign one international" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      target = colleague(phone_number: "+33142762000", mobile_phone_number: "+32470123456")
      stub_organisation_subscriptions

      get "/agents/#{target.id}"

      expect(summary("Coordonnées")).to have_text(/Téléphone\s+01 42 76 20 00\s+Téléphone mobile\s+\+32470123456/)
    end

    it "stays locked with a proof that expires within 5 minutes" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      grant_proof(age: 11.minutes)
      target = colleague
      stub_organisation_subscriptions

      get "/agents/#{target.id}"

      expect(response).to have_http_status(:success)
      expect(page).to have_css("#{proconnect_departure(target)} button.proconnect-button")
      expect(page).not_to have_link("Modifier")
    end

    {
      "a proof of the update of an agent" => "agent_update",
      "a proof made for the addition of an agent" => "agent_addition"
    }.each do |case_name, action|
      it "offers the form of a colleague, unlocked by #{case_name}" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        grant_proof(purpose: "#{action}:#{local_link.id}")
        target = colleague
        stub_organisation_subscriptions
        deadline = I18n.l(ProviderSession.granted.sole.reauthenticated_at + 15.minutes, format: :hour)

        get "/agents/#{target.id}"

        expect(response).to have_http_status(:success)
        expect(page).to have_css("#membership-modification .fr-alert--info",
          text: "Vous pouvez modifier des agents jusqu'à #{deadline}.")
        expect(page).to have_css("a[href='/agents/#{target.id}/modifier'][data-turbo-prefetch='false']", exact_text: "Modifier")
        expect(page).not_to have_css("button.proconnect-button")
      end
    end

    it "shows his own page locked, then unlocked, his contact details and habilitations to modify" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      stub_organisation_subscriptions
      own_lead = "Votre fonction, vos téléphones et vos habilitations. Votre rôle et votre accès au portail se " \
        "modifient par un autre administrateur local de la structure."

      get "/agents/#{own_membership.id}"

      expect(response).to have_http_status(:success)
      expect(page).to have_css("h1", exact_text: "Alex Martin")
      expect(banner).to have_css(".fr-badge", exact_text: "Administrateur local")
      expect(page).to have_text(own_lead)
      expect(page).to have_css("#{proconnect_departure(own_membership)} button.proconnect-button")
      expect(page).not_to have_link("Modifier")

      grant_proof
      get "/agents/#{own_membership.id}"

      expect(response).to have_http_status(:success)
      expect(page).to have_text(own_lead)
      expect(page).to have_link("Modifier", href: "/agents/#{own_membership.id}/modifier", exact: true)
      expect(page).not_to have_css("button.proconnect-button")
    end

    it "shows a deactivated agent without a name by his address" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      target = colleague(first_name: nil, last_name: nil, email: "sans.nom@ville.fr", active: false)
      stub_organisation_subscriptions

      get "/agents/#{target.id}"

      expect(response).to have_http_status(:success)
      expect(page).to have_css("h1", exact_text: "sans.nom@ville.fr")
      expect(banner).to have_css(".fr-badge--error", exact_text: "Désactivé")
    end

    # Comme la liste : sans les abonnements, les codes seuls, la page est servie.
    it "shows the codes of the habilitations when the subscriptions cannot be read" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      target = colleague
      # La page, puis le bandeau d'activation.
      expect(Portail::HubAPI::Subscriptions).to receive(:list).twice.and_raise(Portail::HubAPI::Unavailable)

      get "/agents/#{target.id}"

      expect(response).to have_http_status(:success)
      expect(summary("Habilitations").all(".fr-tag").map(&:text)).to eq(["CERTDC"])
    end
  end

  describe "GET /agents/:id/modifier" do
    it "redirects a signed-out visitor to the home page" do
      get "/agents/#{create(:membership).id}/modifier"

      expect(response).to redirect_to(root_path)
    end

    # Une 404 comme sur la liste, avant toute lecture de l'amont, et sans départ vers ProConnect.
    it "refuses the page to a member habilitated on a data stream" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      grant_proof
      target = colleague
      expect(Portail::HubAPI::Subscriptions).not_to receive(:list)

      get "/agents/#{target.id}/modifier"

      expect(response).to have_http_status(:not_found)
    end

    {
      "a local administrator habilitated on a data stream" => ["CERTDC"],
      "a local administrator without habilitation" => []
    }.each do |agent, codes|
      it "shows the form of a colleague, prefilled, to #{agent}" do
        sign_in_with_proof(data_stream_codes: codes)
        target = colleague(job_title: "Juriste", phone_number: "+33142762000", mobile_phone_number: "+262692123456")
        stub_organisation_subscriptions
        deadline = I18n.l(ProviderSession.granted.sole.reauthenticated_at + 15.minutes, format: :hour)

        get "/agents/#{target.id}/modifier"

        expect(response).to have_http_status(:success)
        expect(page).to have_title("Modifier l'agent Alice Bernard - HubEE", exact: true)
        expect(page).to have_css("h1", exact_text: "Modifier l'agent Alice Bernard")
        expect(page).to have_css(".fr-alert--info", text: "Vous pouvez modifier des agents jusqu'à #{deadline}")
        expect(page).to have_css("form[action='/agents/#{target.id}'][method='post'][data-turbo='false']")
        expect(page).to have_css("form input[name='_method'][value='patch']", visible: :hidden)
        expect(section_titles).to eq(["Agent", "Coordonnées", "Rôle et habilitations", "Accès au portail"])
        # L'identité vient de ProConnect : lue, pas saisie.
        expect(page).to have_css("section", text: /Prénom et nom\s+Alice Bernard/)
        expect(page).to have_css("section", text: /Adresse électronique\s+alice\.bernard@ville\.fr/)
        expect(page).to have_text("Le prénom, le nom et l'adresse électronique viennent de ProConnect : ils ne se modifient pas ici.")
        expect(page).not_to have_field("Adresse électronique")
        expect(page).to have_field("Fonction", with: "Juriste")
        # La forme qu'on saisit à l'ajout, ultramarin compris.
        expect(page).to have_field("membership_phone_number", type: "tel", with: "01 42 76 20 00")
        expect(page).to have_field("membership_mobile_phone_number", type: "tel", with: "06 92 12 34 56")
        expect(page).to have_checked_field("Membre")
        expect(page).to have_unchecked_field("Administrateur local")
        expect(page).to have_checked_field("Certificat de décès électronique")
        expect(page).to have_unchecked_field("AEC")
        expect(page).to have_checked_field("Actif")
        expect(page).to have_unchecked_field("Désactivé")
        expect(page).to have_css("#membership-active-hint", text: "Un agent désactivé ne peut plus se connecter au titre " \
          "de la structure, et ses sessions ouvertes sont fermées.")
        expect(page).to have_button("Enregistrer les modifications")
        expect(page).to have_link("Annuler", href: "/agents/#{target.id}", class: "fr-btn--secondary")
      end
    end

    it "shows a local administrator on every data stream, and one restricted to some" do
      sign_in_with_proof
      every = colleague(role: "local_administrator", data_stream_codes: [])
      some = colleague(email: "zoe@ville.fr", role: "local_administrator", data_stream_codes: ["AEC"])
      stub_organisation_subscriptions

      get "/agents/#{every.id}/modifier"

      expect(page).to have_checked_field("Administrateur local")
      expect(page).to have_field("Tous les flux de la structure", type: "radio", checked: true)
      expect(page).to have_field("AEC", visible: :hidden, disabled: true)

      get "/agents/#{some.id}/modifier"

      expect(page).to have_field("Seulement certains flux", type: "radio", checked: true)
      expect(page).to have_checked_field("AEC")
      expect(page).to have_unchecked_field("Certificat de décès électronique")
    end

    # Ce que l'ajout ne proposerait pas ne s'affiche pas : la case ne peut pas le retirer.
    it "does not show the habilitations the addition would not propose" do
      sign_in_with_proof
      target = colleague(data_stream_codes: ["CERTDC", "OUBLIE"])
      stub_organisation_subscriptions

      get "/agents/#{target.id}/modifier"

      expect(page.all("input[name='membership[data_stream_codes][]']").map { it[:value] }).to eq(["AEC", "CERTDC"])
    end

    # L'organisation ne reçoit ses flux que par l'API : un membre garde son rôle choisi, la note dit quoi faire.
    it "tells there is no data stream to propose in an organisation without any, the current role chosen" do
      sign_in_with_proof
      member = colleague(data_stream_codes: ["DEMO_API"])
      administrator = colleague(email: "zoe@ville.fr", role: "local_administrator", data_stream_codes: [])
      stub_api_only_subscriptions

      get "/agents/#{member.id}/modifier"

      expect(page).to have_field("Membre", type: "radio", disabled: false, checked: true)
      expect(page).to have_css("#membership-data-stream-codes .fr-message--info",
        text: "Aucun flux à proposer : un membre doit être habilité sur au moins un flux. Pour enregistrer, " \
          "choisissez le rôle d'administrateur local.")

      get "/agents/#{administrator.id}/modifier"

      expect(page).to have_field("Membre", type: "radio", disabled: true, checked: false)
      expect(page).to have_checked_field("Administrateur local")
      expect(page).to have_css("#membership-data-stream-codes .fr-message--info",
        text: "Aucun flux à proposer : l'agent ne peut être qu'administrateur local.")
    end

    # Désactivé, il se modifie comme les autres et se réactive depuis la même page.
    it "shows a deactivated agent as such" do
      sign_in_with_proof
      target = colleague(active: false)
      stub_organisation_subscriptions

      get "/agents/#{target.id}/modifier"

      expect(page).to have_checked_field("Désactivé")
      expect(page).to have_unchecked_field("Actif")
    end

    it "names the agent by his address when he has no name yet" do
      sign_in_with_proof
      target = colleague(first_name: nil, last_name: nil)
      stub_organisation_subscriptions

      get "/agents/#{target.id}/modifier"

      expect(page).to have_css("h1", exact_text: "Modifier l'agent alice.bernard@ville.fr")
      expect(page).to have_css("section", text: /Prénom et nom\s+—\s+Adresse électronique\s+alice\.bernard@ville\.fr/)
    end

    # Son rôle et son accès au portail se lisent : un autre administrateur local les modifie.
    it "shows his own habilitations editable to a local administrator, his role read-only, his access absent" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      stub_organisation_subscriptions

      get "/agents/#{own_membership.id}/modifier"

      expect(response).to have_http_status(:success)
      expect(page).to have_css("h1", exact_text: "Modifier l'agent Alex Martin")
      expect(section_titles).to eq(["Agent", "Coordonnées", "Rôle et habilitations"])
      expect(page).to have_field("Fonction")
      expect(page).to have_field("membership_phone_number")
      expect(page).not_to have_css("input[name='membership[role]']", visible: :all)
      expect(page).not_to have_css("input[name='membership[active]']", visible: :all)
      expect(page).to have_checked_field("Seulement certains flux")
      expect(page).to have_checked_field("Certificat de décès électronique")
      expect(page).to have_unchecked_field("AEC")
      role = page.find("#membership-own-role")
      expect(role).to have_css(".fr-badge", exact_text: "Administrateur local")
      expect(role).to have_text("Vous ne pouvez pas modifier votre propre rôle ni votre accès au portail : un autre " \
        "administrateur local de la structure peut le faire.")
    end

    it "shows his own scope to a local administrator on every data stream" do
      sign_in_with_proof
      stub_organisation_subscriptions

      get "/agents/#{own_membership.id}/modifier"

      expect(response).to have_http_status(:success)
      expect(page).not_to have_css("input[name='membership[role]']", visible: :all)
      expect(page).to have_checked_field("Tous les flux de la structure")
      expect(page).to have_css("#membership-own-role .fr-badge", exact_text: "Administrateur local")
    end

    {
      "another organisation" => -> { create(:membership) },
      "an organisation sharing the SIRET" => -> {
        create(:membership, organization_link: OrganizationLink.create!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: "00002"))
      }
    }.each do |case_name, outsider|
      it "refuses the agent of #{case_name}, the refusal logged" do
        sign_in_with_proof
        target = instance_exec(&outsider)
        expect(Portail::HubAPI::Subscriptions).not_to receive(:list)

        events = capture_semantic_logger_events { get "/agents/#{target.id}/modifier" }

        expect(response).to have_http_status(:not_found)
        expect(page).to have_css("h1", text: "Page introuvable")
        expect(events).to include(a_refusal_on("/agents/#{target.id}/modifier"))
      end
    end

    it "refuses an unknown agent, the refusal logged" do
      sign_in_with_proof

      events = capture_semantic_logger_events { get "/agents/not-an-id/modifier" }

      expect(response).to have_http_status(:not_found)
      expect(page).to have_css("h1", text: "Page introuvable")
      expect(events).to include(a_refusal_on("/agents/not-an-id/modifier"))
    end

    {
      "without a proof" => nil,
      "with a proof that expires within 5 minutes" => -> { grant_proof(age: 11.minutes) }
    }.each do |case_name, proof|
      it "sends back to the page of the agent to confirm the connection #{case_name}, reading nothing upstream" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        instance_exec(&proof) if proof
        target = colleague
        expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
        expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

        get "/agents/#{target.id}/modifier"

        expect(response).to redirect_to("/agents/#{target.id}")
        expect(flash[:alert]).to eq("Pour modifier un agent, confirmez d'abord votre connexion avec ProConnect.")
        expect(session[:reauthentication]).to be_nil
      end
    end

    # Le rattachement est jugé d'abord : hors périmètre, la 404, pas le retour à la fiche.
    it "refuses the agent of another organisation without a proof, the refusal logged" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      target = create(:membership)

      events = capture_semantic_logger_events { get "/agents/#{target.id}/modifier" }

      expect(response).to have_http_status(:not_found)
      expect(page).to have_css("h1", text: "Page introuvable")
      expect(events).to include(a_refusal_on("/agents/#{target.id}/modifier"))
    end

    # Le garde de l'envoi revient sur le formulaire : son refus se lit sur la fiche où celui-ci renvoie.
    it "keeps the refusal of a reauthentication made on submit when sending back to the page of the agent" do
      agent = sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      target = colleague
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd"])

      reauthenticate(from: "/agents/#{target.id}", method: :patch)
      follow_redirect!

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(flash[:alert]).to eq("Modifier un agent exige une connexion avec un second facteur. " \
        "Recommencez en le validant dans ProConnect.")
    end

    it "shows the form with a proof made for the addition of an agent" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      grant_proof(purpose: "agent_addition:#{local_link.id}")
      target = colleague
      stub_organisation_subscriptions

      get "/agents/#{target.id}/modifier"

      expect(response).to have_http_status(:success)
      expect(page).to have_css(".fr-alert--info", text: "Vous pouvez modifier des agents jusqu'à")
      expect(page).to have_button("Enregistrer les modifications")
    end

    it "renders the unavailability page when the subscriptions cannot be read" do
      sign_in_with_proof
      target = colleague
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

      get "/agents/#{target.id}/modifier"

      expect(response).to have_http_status(:service_unavailable)
    end
  end

  describe "PATCH /agents/:id" do
    it "redirects a signed-out visitor to the home page" do
      modify(create(:membership), job_title: "Juriste")

      expect(response).to redirect_to(root_path)
    end

    it "refuses a member habilitated on a data stream, writing nothing and reading nothing upstream" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      grant_proof
      target = colleague
      expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      expect { modify(target, job_title: "Juriste") }.not_to change { written }

      expect(response).to have_http_status(:not_found)
    end

    {
      "a local administrator habilitated on a data stream" => ["CERTDC"],
      "a local administrator without habilitation" => []
    }.each do |agent, codes|
      it "updates a colleague and traces it, as #{agent}" do
        administrator = sign_in_with_proof(data_stream_codes: codes)
        target = colleague(job_title: "Juriste", phone_number: "+33142762000")
        stub_organisation_subscriptions

        modify(target, job_title: "Greffière", phone_number: "01 42 76 20 00", mobile_phone_number: "0692 12 34 56",
          role: "member", data_stream_codes: ["AEC"], active: "true")

        expect(response).to redirect_to("/agents/#{target.id}")
        follow_redirect!
        expect(page).to have_css(".fr-alert--success", text: "Modifications enregistrées pour Alice Bernard.")
        expect(target.reload).to have_attributes(job_title: "Greffière", phone_number: "+33142762000",
          mobile_phone_number: "+262692123456", role: "member", data_stream_codes: ["AEC"], active: true)
        expect(Event.sole).to have_attributes(event_type: "membership.updated", eventable: target)
        expect(Event.sole.metadata).to eq(
          "request_id" => Event.sole.metadata["request_id"], "actor_agent_id" => administrator.id,
          "actor_email" => administrator.email, "email" => "alice.bernard@ville.fr",
          "siret" => ProConnectTestHelper::TEST_SIRET, "insee_code" => ProConnectTestHelper::TEST_INSEE_CODE,
          "before" => {"job_title" => "Juriste", "mobile_phone_number" => nil, "data_stream_codes" => ["CERTDC"]},
          "after" => {"job_title" => "Greffière", "mobile_phone_number" => "+262692123456", "data_stream_codes" => ["AEC"]}
        )
        expect(Event.sole.metadata["request_id"]).to be_present
      end
    end

    it "promotes a member to local administrator on every data stream" do
      sign_in_with_proof
      target = colleague
      stub_organisation_subscriptions

      modify(target, role: "local_administrator", data_stream_scope: "all")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload).to have_attributes(role: "local_administrator", data_stream_codes: [])
    end

    it "demotes a local administrator to member" do
      sign_in_with_proof
      target = colleague(role: "local_administrator", data_stream_codes: [])
      stub_organisation_subscriptions

      modify(target, role: "member", data_stream_codes: ["CERTDC"], data_stream_scope: "all")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload).to have_attributes(role: "member", data_stream_codes: ["CERTDC"])
    end

    # Le rôle et les habilitations restent, pour une réactivation à l'identique.
    it "deactivates then reactivates a colleague, his role and habilitations kept" do
      sign_in_with_proof
      target = colleague(data_stream_codes: ["CERTDC", "AEC"])
      stub_organisation_subscriptions

      modify(target, role: "member", data_stream_codes: ["CERTDC", "AEC"], active: "false")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload).to have_attributes(active: false, role: "member", data_stream_codes: contain_exactly("CERTDC", "AEC"))
      expect(Event.sole.metadata).to include("before" => {"active" => true}, "after" => {"active" => false})

      modify(target, role: "member", data_stream_codes: ["CERTDC", "AEC"], active: "true")

      expect(target.reload.active).to be(true)
    end

    # Fermée à la désactivation, pas à sa requête suivante : réactivé entre-temps, il la retrouverait.
    it "closes the sessions of a deactivated colleague, which his reactivation does not reopen" do
      sign_in_with_proof
      target = colleague
      colleague_browser = open_session
      colleague_browser.sign_in_via_proconnect(agent: target.agent)
      stub_organisation_subscriptions
      expect(ProviderSession.granted.map(&:membership)).to contain_exactly(own_membership, target)

      modify(target, role: "member", data_stream_codes: ["CERTDC"], active: "false")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(ProviderSession.granted.sole.membership).to eq(own_membership)

      modify(target, role: "member", data_stream_codes: ["CERTDC"], active: "true")
      colleague_browser.get "/teledossiers"

      # `redirect_to` lirait la réponse de l'administrateur, pas celle de ce navigateur.
      expect(colleague_browser.response).to have_http_status(:found)
      expect(colleague_browser.response.location).to eq(root_url)
      get "/agents"
      expect(response).to have_http_status(:success)
    end

    it "updates an agent on a proof made for the addition of an agent" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      grant_proof(purpose: "agent_addition:#{local_link.id}")
      target = colleague
      stub_organisation_subscriptions
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      modify(target, job_title: "Juriste", role: "member", data_stream_codes: ["CERTDC"])

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload.job_title).to eq("Juriste")
    end

    it "updates an agent on a proof 14 minutes old" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      grant_proof(age: 14.minutes)
      target = colleague
      stub_organisation_subscriptions

      modify(target, job_title: "Juriste", role: "member", data_stream_codes: ["CERTDC"])

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload.job_title).to eq("Juriste")
    end

    # Le dernier envoi l'emporte : une seule réauthentification couvre plusieurs agents d'affilée.
    it "updates several agents in a row on one reauthentication" do
      sign_in_with_proof
      first = colleague
      second = colleague(email: "zoe@ville.fr")
      stub_organisation_subscriptions
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      modify(first, data_stream_codes: ["CERTDC", "AEC"])
      modify(second, data_stream_codes: ["CERTDC", "AEC"])

      expect([first.reload.data_stream_codes, second.reload.data_stream_codes])
        .to all(contain_exactly("CERTDC", "AEC"))
    end

    it "removes the habilitations the form does not propose, traced, even when only a phone changes" do
      sign_in_with_proof
      target = colleague(data_stream_codes: ["CERTDC", "OUBLIE"])
      stub_organisation_subscriptions

      modify(target, phone_number: "01 42 76 20 00", role: "member", data_stream_codes: ["", "CERTDC"])

      expect(response).to redirect_to(agent_path(target))
      expect(target.reload.data_stream_codes).to eq(["CERTDC"])
      expect(Event.sole.metadata).to include("before" => include("data_stream_codes" => ["CERTDC", "OUBLIE"]),
        "after" => include("data_stream_codes" => ["CERTDC"]))
    end

    it "writes no trace when nothing changes" do
      sign_in_with_proof
      target = colleague(job_title: "Juriste")
      stub_organisation_subscriptions

      modify(target, job_title: "Juriste", role: "member", data_stream_codes: ["CERTDC"], active: "true")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(Event.count).to eq(0)
    end

    # Le formulaire envoie vides les champs qu'on n'a pas remplis : vides en base, ils ne changent pas.
    it "writes no trace when the whole form is sent back unchanged, job title and phones empty" do
      sign_in_with_proof
      target = colleague
      stub_organisation_subscriptions

      modify(target, job_title: "", phone_number: "", mobile_phone_number: "", role: "member",
        data_stream_codes: ["CERTDC"], active: "true")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload).to have_attributes(job_title: nil, phone_number: nil, mobile_phone_number: nil)
      expect(Event.count).to eq(0)
    end

    it "leaves the memberships of the agent in other organisations untouched" do
      sign_in_with_proof
      target = colleague
      elsewhere = create(:membership, :local_administrator, agent: target.agent, job_title: "Ailleurs")
      stub_organisation_subscriptions

      modify(target, job_title: "Juriste", data_stream_codes: ["AEC"], active: "false")

      expect(elsewhere.reload).to have_attributes(job_title: "Ailleurs", role: "local_administrator", active: true,
        data_stream_codes: [])
      expect(Event.sole.eventable).to eq(target)
    end

    it "updates his own contact details, traced like any update" do
      administrator = sign_in_with_proof(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).not_to receive(:list)

      modify(own_membership, job_title: "Secrétaire de mairie", phone_number: "05 90 12 34 56")

      expect(response).to redirect_to("/agents/#{own_membership.id}")
      expect(own_membership).to have_attributes(job_title: "Secrétaire de mairie", phone_number: "+590590123456",
        role: "local_administrator", data_stream_codes: ["CERTDC"], active: true)
      expect(Event.sole.metadata).to include("actor_agent_id" => administrator.id, "email" => administrator.email,
        "before" => {"job_title" => nil, "phone_number" => nil},
        "after" => {"job_title" => "Secrétaire de mairie", "phone_number" => "+590590123456"})
    end

    it "writes no trace when his own form is sent back unchanged, job title and phones empty" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])

      modify(own_membership, job_title: "", phone_number: "", mobile_phone_number: "")

      expect(response).to redirect_to("/agents/#{own_membership.id}")
      expect(own_membership).to have_attributes(job_title: nil, phone_number: nil, mobile_phone_number: nil)
      expect(Event.count).to eq(0)
    end

    it "restricts himself to some data streams, then goes back to every data stream, traced" do
      sign_in_with_proof
      own = own_membership
      stub_organisation_subscriptions

      modify(own, job_title: "", data_stream_codes: ["", "AEC"], data_stream_scope: "some")

      expect(response).to redirect_to("/agents/#{own.id}")
      expect(own.reload).to have_attributes(role: "local_administrator", data_stream_codes: ["AEC"])
      expect(Event.sole.metadata).to include("before" => {"data_stream_codes" => []}, "after" => {"data_stream_codes" => ["AEC"]})

      modify(own, job_title: "", data_stream_codes: [""], data_stream_scope: "all")

      expect(response).to redirect_to("/agents/#{own.id}")
      expect(own.reload).to have_attributes(role: "local_administrator", data_stream_codes: [])
    end

    it "changes his own habilitations as a local administrator habilitated on a data stream" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      own = own_membership
      stub_organisation_subscriptions

      modify(own, data_stream_codes: ["", "AEC", "CERTDC"], data_stream_scope: "some")

      expect(response).to redirect_to("/agents/#{own.id}")
      expect(own.reload).to have_attributes(role: "local_administrator", active: true, data_stream_codes: contain_exactly("AEC", "CERTDC"))
    end

    # Absents de son formulaire, et refusés quand même la requête les forge : rien n'est écrit.
    {
      "his role" => {role: "member", data_stream_codes: ["CERTDC"]},
      "his access to the portal" => {active: "false"}
    }.each do |field, forged|
      it "refuses #{field} on his own membership, writing nothing, the refusal logged" do
        sign_in_with_proof(data_stream_codes: ["CERTDC"])
        own = own_membership
        stub_organisation_subscriptions

        events = capture_semantic_logger_events do
          expect { modify(own, job_title: "Juriste", **forged) }.not_to change { written }
        end

        expect(response).to have_http_status(:not_found)
        expect(events).to include(a_refusal_on("/agents/#{own.id}"))
        expect(own.reload).to have_attributes(job_title: nil, role: "local_administrator", data_stream_codes: ["CERTDC"],
          active: true)
      end
    end

    {
      "a colleague" => -> { colleague },
      "himself" => -> { own_membership }
    }.each do |case_name, target|
      it "answers a bad request, writing nothing, when the fields of #{case_name} are not an object" do
        sign_in_with_proof
        membership = instance_exec(&target)
        stub_organisation_subscriptions

        expect { patch "/agents/#{membership.id}", params: {membership: "x"} }.not_to change { written }

        expect(response).to have_http_status(:bad_request)
      end
    end

    # Ni actif ni désactivé : ignorée, la valeur laisserait croire à un enregistrement réussi.
    it "answers a bad request, writing nothing, when the access to the portal is neither true nor false" do
      sign_in_with_proof
      target = colleague
      stub_organisation_subscriptions

      expect { modify(target, job_title: "Juriste", data_stream_codes: ["CERTDC"], active: "0") }.not_to change { written }

      expect(response).to have_http_status(:bad_request)
      expect(target.reload).to have_attributes(job_title: nil, active: true)
    end

    it "sets aside the data streams of a JSON request that are not strings" do
      sign_in_with_proof
      target = colleague
      stub_organisation_subscriptions

      expect {
        patch "/agents/#{target.id}", params: {membership: {role: "member", data_stream_codes: [1]}}.to_json,
          headers: {"CONTENT_TYPE" => "application/json"}
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#membership-data-stream-codes-messages .fr-message--error",
        text: "Habilitations doit compter au moins un flux pour un membre")

      patch "/agents/#{target.id}", params: {membership: {role: "member", data_stream_codes: [1, "AEC"]}}.to_json,
        headers: {"CONTENT_TYPE" => "application/json"}

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload.data_stream_codes).to eq(["AEC"])
    end

    it "refuses the agent of another organisation, writing nothing, the refusal logged" do
      sign_in_with_proof
      outsider = create(:membership, :local_administrator)

      events = capture_semantic_logger_events do
        expect { modify(outsider, role: "member", data_stream_codes: ["CERTDC"]) }.not_to change { written }
      end

      expect(response).to have_http_status(:not_found)
      expect(events).to include(a_refusal_on("/agents/#{outsider.id}"))
    end

    {
      "without a proof" => nil,
      "with a proof older than 15 minutes" => -> { grant_proof(age: 16.minutes) }
    }.each do |case_name, proof|
      it "departs for a reauthentication #{case_name}, back to the form, writing nothing" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        instance_exec(&proof) if proof
        target = colleague
        expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
        expect_reauthentication_logout

        expect { modify(target, job_title: "Juriste") }.not_to change { written }

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "agent_update", "purpose" => proof_purpose,
          "return_to" => "/agents/#{target.id}/modifier")
      end
    end

    it "shows an invalid phone under its field, the input kept" do
      sign_in_with_proof
      target = colleague
      stub_organisation_subscriptions

      expect { modify(target, phone_number: "12 34", data_stream_codes: ["CERTDC"]) }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_title("Erreur - Modifier l'agent Alice Bernard - HubEE", exact: true)
      expect(page).to have_css("#membership-phone-number-messages .fr-message--error", text: "Téléphone n'est pas valide")
      expect(page).to have_field("membership_phone_number", with: "12 34")
      expect(page).to have_css("form[action='/agents/#{target.id}'] input[name='_method'][value='patch']", visible: :hidden)
    end

    # Ni habilitations ni étendue dans l'envoi : l'accès ne change pas, quel que soit le client.
    it "leaves the data streams of a local administrator restricted to some untouched when only his job title is sent" do
      sign_in_with_proof
      target = colleague(role: "local_administrator", data_stream_codes: ["AEC"])
      stub_organisation_subscriptions

      modify(target, job_title: "Juriste")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload).to have_attributes(job_title: "Juriste", role: "local_administrator", data_stream_codes: ["AEC"])
      expect(Event.sole.metadata).to include("before" => {"job_title" => nil}, "after" => {"job_title" => "Juriste"})
    end

    it "leaves the habilitations of a member untouched when only his job title is sent" do
      sign_in_with_proof
      target = colleague(data_stream_codes: ["CERTDC", "OUBLIE"])
      stub_organisation_subscriptions

      modify(target, job_title: "Juriste")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload).to have_attributes(job_title: "Juriste", data_stream_codes: contain_exactly("CERTDC", "OUBLIE"))
      expect(Event.sole.metadata).to include("before" => {"job_title" => nil}, "after" => {"job_title" => "Juriste"})
    end

    it "deactivates a colleague when only his access to the portal is sent, his habilitations kept" do
      sign_in_with_proof
      target = colleague
      stub_organisation_subscriptions

      modify(target, active: "false")

      expect(response).to redirect_to("/agents/#{target.id}")
      expect(target.reload).to have_attributes(active: false, role: "member", data_stream_codes: ["CERTDC"])
      expect(Event.sole.metadata).to include("before" => {"active" => true}, "after" => {"active" => false})
    end

    context "with the form as displayed" do
      # Ce qu'un navigateur envoie du formulaire affiché, une fois modifié : les champs actifs, les cases et
      # boutons cochés seulement.
      def submit_displayed_form(target)
        form = Nokogiri::HTML(response.body).at_css("form[action='/agents/#{target.id}']")
        yield form
        fields = form.css("input[name]").reject { it[:disabled] || (it[:type].in?(%w[checkbox radio]) && !it[:checked]) }
        patch "/agents/#{target.id}", params: URI.encode_www_form(fields.map { [it[:name], it[:value].to_s] })
      end

      def uncheck_data_streams(form)
        form.css("input[type=checkbox][name='membership[data_stream_codes][]']").each { it.remove_attribute("checked") }
      end

      it "refuses a member with every data stream unchecked" do
        sign_in_with_proof
        target = colleague
        stub_organisation_subscriptions
        get "/agents/#{target.id}/modifier"

        expect { submit_displayed_form(target) { uncheck_data_streams(it) } }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-data-stream-codes-messages .fr-message--error",
          text: "Habilitations doit compter au moins un flux pour un membre")
      end

      # Pas de promotion sans la choisir : le membre reste membre, l'administrateur choisit en connaissance de cause.
      it "refuses a member without any data stream to propose, sent back as displayed, writing nothing" do
        sign_in_with_proof
        target = colleague(data_stream_codes: ["DEMO_API"])
        stub_api_only_subscriptions
        get "/agents/#{target.id}/modifier"

        expect { submit_displayed_form(target) { nil } }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-data-stream-codes-messages .fr-message--error",
          text: "Habilitations doit compter au moins un flux pour un membre")
        expect(page).to have_field("Membre", type: "radio", disabled: false, checked: true)
        expect(target.reload).to have_attributes(role: "member", data_stream_codes: ["DEMO_API"])
      end

      it "refuses a local administrator restricted to some data streams with none checked" do
        sign_in_with_proof
        target = colleague(role: "local_administrator", data_stream_codes: ["AEC"])
        stub_organisation_subscriptions
        get "/agents/#{target.id}/modifier"

        expect { submit_displayed_form(target) { uncheck_data_streams(it) } }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-data-stream-codes-messages .fr-message--error",
          text: "Habilitations doit compter au moins un flux quand seuls certains flux sont choisis")
        expect(page).to have_field("Seulement certains flux", type: "radio", checked: true)
      end

      # Le contrôleur Stimulus désactive les cases quand « tous les flux » est choisi : reproduit ici.
      it "moves a local administrator restricted to some data streams to every data stream" do
        sign_in_with_proof
        target = colleague(role: "local_administrator", data_stream_codes: ["AEC"])
        stub_organisation_subscriptions
        get "/agents/#{target.id}/modifier"

        submit_displayed_form(target) do |form|
          form.at_css("#data-stream-scope-all")["checked"] = "checked"
          form.at_css("#data-stream-scope-some").remove_attribute("checked")
          form.css("input[type=checkbox][name='membership[data_stream_codes][]']").each { it["disabled"] = "disabled" }
        end

        expect(response).to redirect_to("/agents/#{target.id}")
        expect(target.reload).to have_attributes(role: "local_administrator", data_stream_codes: [])
        expect(Event.sole.metadata).to include("before" => {"data_stream_codes" => ["AEC"]}, "after" => {"data_stream_codes" => []})
      end
    end

    it "shows an invalid phone on his own form, his role still read-only" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      stub_organisation_subscriptions

      modify(own_membership, phone_number: "12 34")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_checked_field("Certificat de décès électronique")
      expect(page).to have_css("#membership-own-role .fr-badge", exact_text: "Administrateur local")
      expect(page).not_to have_css("input[name='membership[role]']", visible: :all)
    end

    # L'auteur a été rétrogradé entre l'ouverture du formulaire et l'enregistrement : l'agent visé était le
    # dernier administrateur local actif. Rien n'est écrit, la saisie est ré-affichée avec le motif.
    it "refuses to demote the last active local administrator, writing nothing" do
      sign_in_with_proof
      target = colleague(role: "local_administrator", data_stream_codes: [])
      stub_organisation_subscriptions
      allow(Portail::Memberships::Update::Register).to receive(:call!).and_wrap_original do |original, context|
        own_membership.update_columns(role: "member")
        original.call(context)
      end

      expect { modify(target, role: "member", data_stream_codes: ["CERTDC"]) }.not_to change { [Event.count, target.reload.role] }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css(".fr-alert--error", text: "La structure doit garder au moins un administrateur local " \
        "actif : cette modification retirerait le dernier. Rien n'a été enregistré.")
      expect(page).to have_checked_field("Membre")
    end

    # Même refus quand l'auteur a été désactivé pendant qu'il désactivait l'autre administrateur local.
    it "refuses to deactivate the last active local administrator, writing nothing" do
      sign_in_with_proof
      target = colleague(role: "local_administrator", data_stream_codes: [])
      stub_organisation_subscriptions
      expect(Portail::Memberships::Update::Register).to receive(:call!).and_wrap_original do |original, context|
        own_membership.update_columns(active: false)
        original.call(context)
      end

      expect {
        modify(target, role: "local_administrator", data_stream_codes: [], data_stream_scope: "all", active: "false")
      }.not_to change { written }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css(".fr-alert--error", text: "La structure doit garder au moins un administrateur local " \
        "actif : cette modification retirerait le dernier. Rien n'a été enregistré.")
      expect(page).to have_checked_field("Désactivé")
      expect(target.reload).to have_attributes(role: "local_administrator", active: true)
    end

    it "renders the unavailability page when the subscriptions cannot be read on a submit carrying habilitations" do
      sign_in_with_proof
      target = colleague
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

      expect { modify(target, job_title: "Juriste", data_stream_codes: ["", "CERTDC"]) }.not_to change { written }

      expect(response).to have_http_status(:service_unavailable)
    end
  end

  describe "GET /agents" do
    # Le nom mène à la fiche, comme celui d'un abonnement : elle porte la confirmation avec ProConnect.
    it "links every agent to his page, himself included, and offers no modification link" do
      sign_in_local_administrator
      target = colleague
      stub_organisation_subscriptions

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(page).to have_css("a[href='/agents/#{target.id}'][data-turbo-prefetch='false']", exact_text: "Alice Bernard")
      expect(page).to have_link("Alex Martin", href: "/agents/#{own_membership.id}")
      expect(page).to have_link("Ajouter un agent", href: "/agents/nouveau")
      expect(page).not_to have_css("a[href$='/modifier']")
    end
  end
end
