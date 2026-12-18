# frozen_string_literal: true

require "rails_helper"

# Les rattachements sont en base ; seuls les noms de flux viennent de l'amont, par les
# abonnements de l'organisation, bouchonnés à Portail::HubAPI.
RSpec.describe "Portail::Memberships", type: :request do
  def rows
    Nokogiri::HTML(response.body).css("table tbody tr").map do |row|
      row.css("td").map { |cell| cell.text.squish }
    end
  end

  def local_link
    OrganizationLink.find_by!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE)
  end

  # L'agent connecté s'appelle Alex Martin : la connexion synchronise l'identité que sert ProConnect.
  def colleague(first_name: "Alice", last_name: "Bernard", **attributes)
    agent = create(:agent, first_name:, last_name:)
    create(:membership, agent:, organization_link: local_link, **attributes)
  end

  describe "GET /agents" do
    it "redirects a signed-out visitor to the home page" do
      get "/agents"

      expect(response).to redirect_to(root_path)
    end

    # Le rôle × habilitation entier : seul le rôle ouvre la page, et l'habilitation ne restreint
    # pas ce qu'elle montre.
    context "reading perimeter" do
      it "lists every agent of the organisation to a local administrator habilitated on one data stream" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        colleague
        stub_organisation_subscriptions

        get "/agents"

        expect(response).to have_http_status(:success)
        expect(rows.map(&:first)).to eq(["Alice Bernard", "Alex Martin"])
      end

      it "lists every agent of the organisation to a local administrator without habilitation" do
        sign_in_local_administrator
        colleague
        stub_organisation_subscriptions

        get "/agents"

        expect(response).to have_http_status(:success)
        expect(rows.map(&:first)).to eq(["Alice Bernard", "Alex Martin"])
      end

      # Une 404 comme une page inexistante, le refus journalisé ; ni la base ni l'amont ne sont lus.
      it "refuses the page to a member habilitated on a data stream" do
        agent = sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Subscriptions).not_to receive(:list)

        events = capture_semantic_logger_events { get "/agents" }

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_css("h1", text: "Page introuvable")
        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {
            event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: "/agents",
            agent_id: agent.id, membership_id: Membership.find_by!(agent: agent).id
          }
        ))
      end

      # Seul le code INSEE sépare les deux organisations.
      it "excludes an agent of another organisation sharing the SIRET" do
        sign_in_local_administrator
        outsider = create(:agent, first_name: "Zoé", last_name: "Ailleurs")
        create(:membership, agent: outsider,
          organization_link: OrganizationLink.create!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: "00002"))
        stub_organisation_subscriptions

        get "/agents"

        expect(response).to have_http_status(:success)
        expect(rows.map(&:first)).to eq(["Alex Martin"])
      end

      # Une seule ligne, et ce que dit le rattachement local, pas celui d'ailleurs.
      it "shows an agent attached elsewhere too with the local membership only" do
        sign_in_local_administrator
        local = colleague(job_title: "Juriste")
        create(:membership, :local_administrator, agent: local.agent, job_title: "Ailleurs")
        stub_organisation_subscriptions

        get "/agents"

        expect(response).to have_http_status(:success)
        expect(rows.map { |row| row.values_at(0, 2, 5) })
          .to eq([["Alice Bernard", "Juriste", "Membre"], ["Alex Martin", "—", "Administrateur local"]])
      end
    end

    it "shows every field of an agent" do
      administrator = sign_in_local_administrator
      member = colleague(phone_number: "01 23 45 67 89", mobile_phone_number: "06 12 34 56 78", job_title: "Juriste",
        data_stream_codes: ["CERTDC"])
      member.agent.update!(email: "alice.bernard@example.gouv.fr")
      stub_organisation_subscriptions
      signed_in_at = Membership.find_by!(agent: administrator).last_signed_in_at

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(rows).to eq([
        ["Alice Bernard", "alice.bernard@example.gouv.fr", "Juriste", "01 23 45 67 89", "06 12 34 56 78", "Membre",
          "Certificat de décès électronique", "Jamais"],
        # Sans habilitation, l'administrateur local lit ce que la structure reçoit par le portail.
        ["Alex Martin", administrator.email, "—", "—", "—", "Administrateur local",
          "AECCertificat de décès électronique", I18n.l(signed_in_at, format: :long)]
      ])
    end

    it "shows phones in the national form, overseas included, and a foreign one in the international form" do
      sign_in_local_administrator
      colleague(phone_number: "+32470123456", mobile_phone_number: "+262692123456", data_stream_codes: ["CERTDC"])
      stub_organisation_subscriptions

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(rows.map { |row| row.values_at(0, 3, 4) })
        .to eq([["Alice Bernard", "+32470123456", "06 92 12 34 56"], ["Alex Martin", "—", "—"]])
    end

    # NULL en dernier : un agent dont l'import n'a pas donné le nom ne passe pas devant.
    it "sorts agents by last name, then first name, then email" do
      sign_in_local_administrator
      colleague(first_name: "Alice", last_name: "Bernard")
      colleague(first_name: "Zoé", last_name: "Arnaud")
      colleague(first_name: "Bruno", last_name: "Arnaud")
      colleague(first_name: nil, last_name: nil).agent.update!(email: "sans.nom@example.gouv.fr")
      stub_organisation_subscriptions

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(rows.map(&:first))
        .to eq(["Bruno Arnaud", "Zoé Arnaud", "Alice Bernard", "Alex Martin", "sans.nom@example.gouv.fr"])
    end

    # Une habilitation sur un flux abonné seulement par l'API est dite telle : elle n'ouvre aucun télédossier
    # au portail. Une ligne d'information l'explique en haut de la liste.
    it "tells the habilitations on data streams subscribed through the API only" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      colleague(data_stream_codes: ["DEMO_API"])
      allow(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "DEMO_API", data_stream_name: "Démonstration", access_mode: "api")
      ]))

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(rows.map { |row| row[6] }).to eq(["Démonstration · par l'API", "Certificat de décès électronique"])
      page = Capybara.string(response.body)
      expect(page).to have_css("p#memberships-api-only-hint.fr-message.fr-message--info",
        exact_text: "Un flux marqué « par l'API » est reçu par le logiciel de votre structure : ses télédossiers ne " \
          "s'affichent pas au portail.")
      expect(page).to have_css("p.fr-text--lead + #memberships-api-only-hint ~ a.fr-btn[href='/agents/nouveau'] ~ .fr-table")
    end

    # Une structure abonnée par l'API, mais aucun agent habilité sur ce flux : aucun tag à expliquer.
    it "explains no API mark that no habilitation shows" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      colleague(data_stream_codes: ["CERTDC"])
      allow(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "DEMO_API", data_stream_name: "Démonstration", access_mode: "api")
      ]))

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_css(".fr-table")
      expect(Capybara.string(response.body)).not_to have_css(".fr-message--info")
    end

    # Un seul bouton pour toute la colonne : les badges des lignes restent de simples badges.
    it "explains the rights of each role from the header of the role column" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      colleague(data_stream_codes: ["CERTDC"])
      stub_organisation_subscriptions

      get "/agents"

      expect(response).to have_http_status(:success)
      page = Capybara.string(response.body)
      expect(page).to have_css("thead th:nth-child(6)", text: /\A\s*Rôle\s+Droits de chaque rôle/)
      expect(page).to have_css("thead th:nth-child(6) button.fr-btn.fr-btn--tooltip[type='button']" \
        "[aria-describedby='membership-role-rights']", exact_text: "Droits de chaque rôle")
      expect(page).to have_css("thead th:nth-child(6) span#membership-role-rights.fr-tooltip.fr-placement[role='tooltip']")
      expect(page).to have_css("tbody button.fr-btn--tooltip", count: 0)
      expect(page.all("#membership-role-rights strong").map(&:text)).to eq(["Membre", "Administrateur local"])
      expect(page).to have_css("#membership-role-rights",
        text: "Membre : gère les télédossiers des démarches sur lesquelles il est habilité.")
      expect(page).to have_css("#membership-role-rights", text: "Administrateur local : gère les agents et les " \
        "abonnements de la structure, et les télédossiers des démarches sur lesquelles il est habilité.")
    end

    # Une information d'affichage : sans les abonnements, les codes seuls, et aucune
    # habilitation accusée d'être hors abonnement.
    it "still lists agents when the subscriptions cannot be read" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      # La page, puis le bandeau d'activation.
      expect(Portail::HubAPI::Subscriptions).to receive(:list).twice.and_raise(Portail::HubAPI::Unavailable)

      get "/agents"

      expect(response).to have_http_status(:success)
      expect(rows.map { |row| row[6] }).to eq(["CERTDC"])
      expect(Capybara.string(response.body)).not_to have_css(".membership-data-streams__unsubscribed")
    end
  end

  # L'ajout d'un agent : sensible, donc deux états. Le formulaire ne s'ouvre que sur une preuve de
  # réauthentification valant encore 5 minutes ; l'envoi se contente de la preuve valable. Le décor par
  # défaut est l'administrateur local habilité : seul le rôle ouvre l'ajout, et l'habilitation ne le
  # restreint pas. Un membre a toujours une habilitation : « membre sans habilitation » n'existe pas.
  describe "adding an agent" do
    include ActiveJob::TestHelper

    let(:logout_url) { "https://proconnect.test/api/v2/session/end" }

    # Le nom de l'organisation n'orne que le courriel d'invitation : l'amont du référentiel est bouchonné.
    before do
      allow(Hubee::HubAPI::Organizations).to receive(:find).and_return(Hubee::Organization.new(name: "Mairie de Paris"))
    end

    def page = Capybara.string(response.body)

    def proof_purpose = "agent_addition:#{local_link.id}"

    # La preuve posée par une réauthentification faite il y a `age` : l'horloge ne bouge pas, la session
    # ouverte reste neuve.
    def sign_in_with_proof(age: 0.minutes, **)
      sign_in_local_administrator(**).tap do
        grant_reauthentication(purpose: proof_purpose)
        ProviderSession.granted.sole.update!(reauthenticated_at: age.ago)
      end
    end

    def expect_reauthentication_logout
      expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url).and_return(logout_url)
    end

    # Le membre porte la preuve aussi : seul son rôle doit le refuser.
    def sign_in_as(setup)
      if setup[:role] == :member
        sign_in_member(data_stream_codes: setup[:codes]).tap { grant_reauthentication(purpose: proof_purpose) }
      else
        sign_in_with_proof(data_stream_codes: setup[:codes])
      end
    end

    def add(email: "alice.martin@ville.fr", role: "member", data_stream_codes: ["CERTDC"], data_stream_scope: nil, **details)
      post "/agents", params: {membership: {email:, role:, data_stream_codes:, **details}, data_stream_scope:}.compact
    end

    def written = [Agent.count, Membership.count, DataStreamAccess.count, Event.count]

    # La même matrice sur la page, le départ vers ProConnect et l'ajout lui-même : aucune ne se déduit
    # d'une autre. Un membre est refusé avant toute lecture, base, amont ou ProConnect.
    {
      "a member habilitated on a data stream" => {role: :member, codes: ["CERTDC"]},
      "a local administrator habilitated on a data stream" => {role: :local_administrator, codes: ["CERTDC"]},
      "a local administrator without habilitation" => {role: :local_administrator, codes: []}
    }.each do |agent, setup|
      context "as #{agent}" do
        if setup[:role] == :member
          it "refuses the form, reading nothing upstream and not departing for ProConnect" do
            sign_in_as(setup)
            expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
            expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

            get "/agents/nouveau"

            expect(response).to have_http_status(:not_found)
          end

          it "refuses the addition, writing nothing and reading nothing upstream" do
            sign_in_as(setup)
            expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
            expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

            expect { add }.not_to change { written }

            expect(response).to have_http_status(:not_found)
            expect(Agent.find_by(email: "alice.martin@ville.fr")).to be_nil
          end
        else
          it "shows the form" do
            sign_in_as(setup)
            stub_organisation_subscriptions

            get "/agents/nouveau"

            expect(response).to have_http_status(:success)
            expect(page).to have_css("h1", text: "Ajouter un agent")
            expect(page).to have_button("Ajouter l'agent")
          end

          it "adds the agent" do
            sign_in_as(setup)
            stub_organisation_subscriptions

            expect { add }.to change(Membership, :count).by(1)

            expect(response).to redirect_to("/agents")
          end
        end
      end
    end

    # Le rôle se juge avant la preuve : sans elle, un membre n'est pas envoyé chez ProConnect.
    it "refuses the addition of a member without a proof before the reauthentication guard" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      expect { add }.not_to change { written }

      expect(response).to have_http_status(:not_found)
      expect(session[:reauthentication]).to be_nil
    end

    describe "GET /agents/nouveau" do
      it "redirects a signed-out visitor to the home page" do
        get "/agents/nouveau"

        expect(response).to redirect_to(root_path)
      end

      it "shows the form with the subscribed data streams and the deadline of the proof" do
        sign_in_with_proof(age: 5.minutes)
        stub_organisation_subscriptions
        deadline = I18n.l(ProviderSession.granted.sole.reauthenticated_at + 15.minutes, format: :hour)

        get "/agents/nouveau"

        expect(response).to have_http_status(:success)
        # Une information, pas un succès : l'ajout n'a pas encore eu lieu.
        expect(page).to have_css(".fr-alert--info", text: "Vous pouvez ajouter un agent jusqu'à #{deadline}")
        expect(page).not_to have_css(".fr-alert--success", text: "Vous pouvez ajouter un agent")
        # Hors Turbo : l'envoi peut partir vers ProConnect (preuve périmée), un autre domaine.
        expect(page).to have_css("form[action='/agents'][method='post'][data-turbo='false']")
        expect(page).to have_link("Annuler", href: "/agents", class: "fr-btn--secondary")
        # Le modèle de formulaire du DSFR : les champs sont obligatoires sauf mention, dite au-dessus du formulaire.
        expect(page).to have_css("form > p.fr-hint-text:first-of-type",
          text: "Sauf mention contraire « (optionnel) » dans le libellé, tous les champs sont obligatoires.")
        # Trois sections bordées sur toute la largeur ; leurs champs, sur une longueur de lecture.
        expect(page.all("form section.fr-border-default--grey > h2").map(&:text))
          .to eq(["Agent", "Coordonnées", "Rôle et habilitations"])
        expect(page).to have_css("section .fr-col-md-8 input#membership_email")
        expect(page).to have_field("Adresse électronique", type: "email")
        expect(page).to have_css("label[for='membership_job_title']", text: /\A\s*Fonction \(optionnel\)\s*\z/)
        # Par l'identifiant : « Téléphone » est aussi le début du libellé de « Téléphone mobile ».
        expect(page).to have_field("membership_phone_number", type: "tel")
        expect(page).to have_css("label[for='membership_phone_number']", text: /\A\s*Téléphone \(optionnel\)\s+Un numéro/)
        expect(page).to have_field("membership_mobile_phone_number", type: "tel")
        expect(page).to have_css("label[for='membership_mobile_phone_number']",
          text: /\A\s*Téléphone mobile \(optionnel\)\s+Un numéro/)
        expect(page).to have_checked_field("Membre")
        expect(page).to have_unchecked_field("Administrateur local")
        # L'étendue des flux n'est à choisir que pour l'administrateur local : cachée au membre, rôle par
        # défaut. Hors du rattachement : ce n'est pas un attribut.
        expect(page).to have_css("form[data-controller='data-stream-scope']")
        expect(page).to have_css("#membership-data-stream-scope[hidden]", visible: :hidden)
        expect(page.all("input[type='radio'][name='data_stream_scope']", visible: :hidden).map { it[:value] })
          .to eq(["all", "some"])
        expect(page).to have_css("label[for='data-stream-scope-all']", visible: :hidden,
          text: /\A\s*Tous les flux de la structure\s+Y compris ceux des abonnements à venir\.\s*\z/)
        expect(page).to have_field("Tous les flux de la structure", type: "radio", visible: :hidden, checked: false)
        expect(page).to have_field("Seulement certains flux", type: "radio", visible: :hidden, checked: false)
        expect(page).to have_css("fieldset#membership-role[aria-labelledby='membership-role-legend']:not([role])")
        expect(page.all("input[name='membership[data_stream_codes][]']").map { it[:value] }).to eq(["AEC", "CERTDC"])
        expect(page).to have_unchecked_field("Certificat de décès électronique", disabled: false)
        expect(page).to have_unchecked_field("AEC", disabled: false)
        expect(page.all("input[name='membership[data_stream_codes][]']").map { it["data-data-stream-scope-target"] })
          .to eq(["code", "code"])
        # Une note au-dessus des cases plutôt qu'un indice dans la légende, qu'on ne lisait pas.
        expect(page).not_to have_css("#membership-data-stream-codes-legend .fr-hint-text")
        # Hors de la légende, la note reste annoncée avec le groupe de cases.
        expect(page).to have_css("fieldset#membership-data-stream-codes[aria-describedby='membership-data-stream-codes-hint']")
        expect(page).to have_css("#membership-data-stream-codes .fr-message--info", text: "Seuls sont proposés les flux " \
          "reçus par le portail ou dont le canal n'est pas encore choisi. Les flux reçus par l'API n'apparaissent pas : " \
          "leurs télédossiers sont traités dans le logiciel métier.")
        expect(page).to have_button("Ajouter l'agent")
        expect(page).not_to have_css("button.proconnect-button")
      end

      # Lu avec le nom du choix, au moment de choisir.
      it "explains the rights of each role under its choice" do
        sign_in_with_proof
        stub_organisation_subscriptions

        get "/agents/nouveau"

        expect(response).to have_http_status(:success)
        expect(page).to have_css("label[for='membership_role_member'] .fr-hint-text",
          exact_text: "Gère les télédossiers des démarches sur lesquelles il est habilité.")
        expect(page).to have_css("label[for='membership_role_local_administrator'] .fr-hint-text",
          exact_text: "Gère les agents et les abonnements de la structure, et les télédossiers des démarches sur " \
            "lesquelles il est habilité.")
        expect(page).to have_css("label[for='membership_role_member']", text: /\A\s*Membre\s+Gère [^.]+\.\s*\z/)
        expect(page).to have_css("label[for='membership_role_local_administrator']",
          text: /\A\s*Administrateur local\s+Gère [^.]+\.\s*\z/)
      end

      # Un membre a toujours une habilitation : sans flux à proposer, seul un administrateur local s'ajoute. Le
      # choix reste visible, désactivé, pour dire pourquoi il manque.
      it "offers only the local administrator role when every data stream is subscribed through the API" do
        sign_in_with_proof
        allow(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list, subscriptions: [
          build(:portail_subscription, data_stream_code: "DEMO_API", access_mode: "api")
        ]))

        get "/agents/nouveau"

        expect(page).to have_field("Membre", type: "radio", disabled: true, checked: false)
        expect(page).to have_css("label[for='membership_role_member']",
          text: /\A\s*Membre\s+Gère les télédossiers [^.]+\.\s+Indisponible : aucun flux à proposer\.\s*\z/)
        expect(page).to have_checked_field("Administrateur local")
        expect(page).not_to have_css("input[name='membership[data_stream_codes][]']")
        # Aucun flux à choisir : tous les flux, seul choix possible.
        expect(page).not_to have_css("#membership-data-stream-scope[hidden]")
        expect(page).to have_field("Tous les flux de la structure", type: "radio", checked: true, disabled: false)
        expect(page).to have_field("Seulement certains flux", type: "radio", checked: false, disabled: true)
        expect(page).to have_css("#membership-data-stream-codes .fr-message--info",
          text: "Aucun flux à proposer : seul un administrateur local peut être ajouté.")
        expect(page).to have_css("#membership-data-stream-codes .fr-message--info", text: /\ASeuls sont proposés/)
        expect(page).to have_button("Ajouter l'agent")
      end

      # Tout canal sauf l'API, qui n'a pas de dossiers au portail. Un abonnement qui n'est pas en vigueur
      # (inactif, suspendu, refusé ou programmé), ou dont le canal n'est pas encore choisi, est proposé, mention
      # à l'appui : l'habilitation peut se prendre à l'avance. La mention suit le nom sur la même ligne, et une
      # note sous les cases l'explique une fois : toutes les cases gardent la même hauteur.
      it "proposes the data streams subscribed outside the API, telling those not in force or without a channel yet" do
        sign_in_with_proof
        allow(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list, subscriptions: [
          build(:portail_subscription, data_stream_code: "CERTDC", data_stream_name: "Certificat de décès"),
          build(:portail_subscription, id: "sub-2", data_stream_code: "AEC", data_stream_name: "État civil", read_package: false),
          build(:portail_subscription, id: "sub-3", data_stream_code: "DEMO_API", access_mode: "api"),
          build(:portail_subscription, id: "sub-4", data_stream_code: "SANS_CANAL", data_stream_name: "Nouveau flux", access_mode: nil, read_package: false)
        ]))

        get "/agents/nouveau"

        expect(page.all("input[name='membership[data_stream_codes][]']").map { it[:value] }).to eq(["CERTDC", "AEC", "SANS_CANAL"])
        expect(page).not_to have_css("#membership-data-stream-codes .fr-checkbox-group .fr-hint-text")
        # Un badge neutre, petit, collé au nom : il se repère sans changer la hauteur de la case.
        expect(page).to have_css("label.fr-label", text: /\A\s*Nouveau flux\s+canal à choisir\s*\z/)
        expect(page).to have_css("label.fr-label .fr-badge.fr-badge--sm", exact_text: "canal à choisir")
        expect(page).to have_css("label.fr-label", text: /\A\s*État civil\s+pas encore actif\s*\z/)
        expect(page).to have_css("label.fr-label .fr-badge.fr-badge--sm", exact_text: "pas encore actif")
        expect(page).to have_css("label.fr-label", text: /\A\s*Certificat de décès\s*\z/)
        expect(page).to have_css("label.fr-label .fr-badge.fr-ml-1w", count: 2)
        # Les deux explications dans un même bloc, chacune ouverte par son badge.
        notes = page.find("#membership-data-stream-codes-statuses")
        expect(notes).to have_css("p.fr-message", count: 2)
        expect(notes).to have_css("p.fr-message", exact_text: "canal à choisir L'habilitation ne donnera accès aux " \
          "télédossiers que si l'abonnement est activé par le portail.")
        expect(notes).to have_css("p.fr-message", exact_text: "pas encore actif L'habilitation ne donnera accès aux " \
          "télédossiers qu'une fois l'abonnement actif.")
        expect(notes).to have_css("p.fr-message .fr-badge.fr-badge--sm", count: 2)
      end

      it "explains no status when every proposed data stream is active through the portal" do
        sign_in_with_proof
        stub_organisation_subscriptions

        get "/agents/nouveau"

        expect(page).not_to have_css("#membership-data-stream-codes-statuses")
        expect(page).not_to have_css("#membership-data-stream-codes .fr-badge")
      end

      # La preuve ne laisserait pas le temps de remplir le formulaire : l'amont n'est pas lu, rien ne
      # s'ouvre.
      it "offers the ProConnect button without reading the subscriptions when the proof expires within 5 minutes" do
        sign_in_with_proof(age: 11.minutes)
        # Le bandeau d'activation seul : le formulaire verrouillé ne lit rien.
        expect(Portail::HubAPI::Subscriptions).to receive(:list).once.and_return(build(:portail_subscription_list))

        get "/agents/nouveau"

        expect(response).to have_http_status(:success)
        expect(page).to have_text("Ajouter un agent demande de confirmer votre connexion avec ProConnect.")
        expect(page).to have_css("form[action='/agents/nouveau/reauthentification'] button.proconnect-button")
        expect(page).not_to have_field("Adresse électronique")
        expect(page).not_to have_button("Ajouter l'agent")
      end

      it "offers the ProConnect button without a proof" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        # Le bandeau d'activation seul, comme ci-dessus.
        expect(Portail::HubAPI::Subscriptions).to receive(:list).once.and_return(build(:portail_subscription_list))

        get "/agents/nouveau"

        expect(response).to have_http_status(:success)
        expect(page).to have_css("form[action='/agents/nouveau/reauthentification'] button.proconnect-button")
        expect(page).not_to have_field("Adresse électronique")
      end

      it "renders the unavailability page when the subscriptions cannot be read" do
        sign_in_with_proof
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

        get "/agents/nouveau"

        expect(response).to have_http_status(:service_unavailable)
      end
    end

    describe "POST /agents" do
      it "redirects a signed-out visitor to the home page" do
        add

        expect(response).to redirect_to(root_path)
      end

      it "adds an agent and lists him" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect { add(data_stream_codes: ["CERTDC", "AEC"]) }.to change { written }.from([1, 1, 0, 0]).to([2, 2, 2, 2])

        expect(response).to redirect_to("/agents")
        follow_redirect!
        expect(page).to have_css(".fr-alert--success",
          text: "alice.martin@ville.fr a été ajouté à l'organisation. Un courriel d'invitation va lui être envoyé.")
        expect(rows.map { it.values_at(1, 5) }).to include(["alice.martin@ville.fr", "Membre"])
        expect(Membership.find_by!(agent: Agent.find_by!(email: "alice.martin@ville.fr")))
          .to have_attributes(organization_link: local_link, data_stream_codes: contain_exactly("CERTDC", "AEC"))
        expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once)
      end

      it "adds an agent of another organisation without touching his other membership" do
        sign_in_with_proof
        stub_organisation_subscriptions
        known = create(:agent, email: "alice.martin@ville.fr", first_name: "Alice", last_name: "Dupont")
        elsewhere = create(:membership, agent: known, data_stream_codes: ["AEC"])

        expect { add(email: "Alice.Martin@ville.fr") }.to change { written }.from([2, 2, 1, 0]).to([2, 3, 2, 1])

        expect(response).to redirect_to("/agents")
        expect(known.reload).to have_attributes(first_name: "Alice", last_name: "Dupont")
        expect(elsewhere.reload.data_stream_codes).to eq(["AEC"])
        expect(known.memberships.map(&:organization_link)).to include(elsewhere.organization_link, local_link)
      end

      it "adds a local administrator without habilitation" do
        sign_in_with_proof
        stub_organisation_subscriptions

        add(role: "local_administrator", data_stream_codes: [])

        expect(response).to redirect_to("/agents")
        expect(Membership.joins(:agent).find_by!(agents: {email: "alice.martin@ville.fr"}))
          .to have_attributes(role: "local_administrator", data_stream_codes: [])
      end

      # « Seulement certains flux » sans case cochée : la liste vide donnerait tous les flux. Le choix reste
      # affiché, les cases avec lui, et le motif sous les habilitations.
      it "refuses a local administrator restricted to some data streams without any" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect { add(role: "local_administrator", data_stream_codes: [], data_stream_scope: "some") }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-data-stream-codes-messages .fr-message--error",
          text: "Habilitations doit compter au moins un flux quand seuls certains flux sont choisis")
        expect(page).to have_field("Seulement certains flux", type: "radio", checked: true)
        expect(page).to have_field("Certificat de décès électronique", checked: false, disabled: false)
        expect(page).to have_field("AEC", checked: false, disabled: false)
      end

      it "adds a local administrator restricted to some data streams" do
        sign_in_with_proof
        stub_organisation_subscriptions

        add(role: "local_administrator", data_stream_codes: ["CERTDC"], data_stream_scope: "some")

        expect(response).to redirect_to("/agents")
        expect(Membership.joins(:agent).find_by!(agents: {email: "alice.martin@ville.fr"}))
          .to have_attributes(role: "local_administrator", data_stream_codes: ["CERTDC"])
      end

      # Le choix d'étendue reste coché quand on revient au membre : il ne compte pas pour lui.
      it "adds a member with his data streams whatever the scope left checked" do
        sign_in_with_proof
        stub_organisation_subscriptions

        add(data_stream_codes: ["CERTDC"], data_stream_scope: "all")

        expect(response).to redirect_to("/agents")
        expect(Membership.joins(:agent).find_by!(agents: {email: "alice.martin@ville.fr"}))
          .to have_attributes(role: "member", data_stream_codes: ["CERTDC"])
      end

      it "adds the agent when the proof is 14 minutes old" do
        sign_in_with_proof(age: 14.minutes)
        stub_organisation_subscriptions

        expect { add }.to change(Membership, :count).by(1)

        expect(response).to redirect_to("/agents")
      end

      it "adds the agent on a proof made for the update of an agent" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        grant_reauthentication(purpose: "agent_update:#{local_link.id}")
        stub_organisation_subscriptions
        expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

        expect { add }.to change(Membership, :count).by(1)

        expect(response).to redirect_to("/agents")
      end

      it "departs for a reauthentication on submit when the proof has expired, back to the form" do
        sign_in_with_proof(age: 16.minutes)
        expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
        expect_reauthentication_logout

        expect { add }.not_to change { written }

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "agent_addition", "purpose" => proof_purpose,
          "return_to" => "/agents/nouveau")
      end

      it "departs for a reauthentication on submit without a proof" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect_reauthentication_logout

        expect { add }.not_to change { written }

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
      end

      # Le motif du refus se lit sous l'adresse, la saisie est conservée. Le formulaire repart en POST :
      # le rattachement refusé ne doit pas se faire passer pour un enregistré.
      it "shows the reason of a refusal on the form" do
        sign_in_with_proof
        stub_organisation_subscriptions
        known = create(:agent, email: "alice.martin@ville.fr")
        create(:membership, agent: known, organization_link: local_link, data_stream_codes: ["AEC"])

        expect { add(data_stream_codes: ["CERTDC"]) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css(".fr-input-group--error #membership-email-messages .fr-message--error",
          text: "Agent est déjà rattaché à cette organisation")
        expect(page).to have_title("Erreur - Ajouter un agent - HubEE", exact: true)
        expect(page).to have_field("Adresse électronique", with: "alice.martin@ville.fr")
        expect(page).to have_checked_field("Certificat de décès électronique")
        expect(page).to have_unchecked_field("AEC")
        expect(page).to have_checked_field("Membre")
        expect(page).to have_css("form[action='/agents'][method='post']")
        expect(page).not_to have_css("form[action='/agents'] input[name='_method']", visible: :all)
        expect(Hubee::InviteAgentJob).not_to have_been_enqueued
      end

      # La saisie revient telle qu'envoyée : sans code, l'administrateur local a tous les flux, et leurs
      # cases sont cachées ; avec, il est restreint à ceux-là, cochés sous « Seulement certains flux ».
      {
        "on every data stream" => {codes: [], all: true, certdc: false, hidden: true},
        "restricted to a data stream" => {codes: ["CERTDC"], all: false, certdc: true, hidden: false}
      }.each do |case_name, data|
        it "shows again a refused local administrator #{case_name}" do
          sign_in_with_proof
          stub_organisation_subscriptions
          create(:membership, agent: create(:agent, email: "alice.martin@ville.fr"), organization_link: local_link)

          expect { add(role: "local_administrator", data_stream_codes: data[:codes]) }.not_to change { written }

          expect(response).to have_http_status(:unprocessable_content)
          expect(page).to have_checked_field("Administrateur local")
          expect(page).not_to have_css("#membership-data-stream-scope[hidden]")
          expect(page).to have_field("Tous les flux de la structure", type: "radio", checked: data[:all])
          expect(page).to have_field("Seulement certains flux", type: "radio", checked: !data[:all])
          visibility = data[:hidden] ? :hidden : :visible
          expect(page).to have_field("Certificat de décès électronique", visible: visibility, checked: data[:certdc],
            disabled: data[:hidden])
          expect(page).to have_field("AEC", visible: visibility, checked: false, disabled: data[:hidden])
        end
      end

      it "shows an invalid address under the address field" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect { add(email: "alice") }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-email-messages .fr-message--error", text: "Adresse électronique n'est pas valide")
        expect(page).to have_field("Adresse électronique", with: "alice")
      end

      # Facultatifs : la fonction et les téléphones se saisissent avec l'adresse. Un numéro national est
      # rangé en E.164.
      it "adds an agent with his job title and phones, a French national number stored in E.164" do
        sign_in_with_proof
        stub_organisation_subscriptions

        add(job_title: "Juriste", phone_number: "01 42 00 00 00", mobile_phone_number: "+33 6 12 34 56 78")

        expect(response).to redirect_to("/agents")
        expect(Membership.joins(:agent).find_by!(agents: {email: "alice.martin@ville.fr"})).to have_attributes(
          job_title: "Juriste", phone_number: "+33142000000", mobile_phone_number: "+33612345678"
        )
      end

      it "shows an invalid phone under its field, the input kept" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect { add(job_title: "Juriste", phone_number: "12 34") }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css(".fr-input-group--error #membership-phone-number-messages[aria-live='polite'] .fr-message--error",
          text: "Téléphone n'est pas valide")
        expect(page).to have_css("input#membership_phone_number.fr-input--error[value='12 34']" \
          "[aria-describedby='membership-phone-number-messages']")
        expect(page).not_to have_css("#membership-mobile-phone-number-messages")
        expect(page).to have_field("Fonction", with: "Juriste")
      end

      it "shows a tampered role under the roles" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect { add(role: "superadmin") }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("fieldset.fr-fieldset--error #membership-role-messages[aria-live='polite'] .fr-message--error",
          text: "Rôle n'est pas inclus(e) dans la liste")
        expect(page).to have_css("fieldset#membership-role[role='group'][aria-labelledby='membership-role-legend membership-role-messages']")
        expect(page).to have_unchecked_field("Membre")
        expect(page).to have_unchecked_field("Administrateur local")
        # Le DSFR dessine le radio par `input ~ label` : enveloppés chacun par Rails, ils ne se dessinent plus.
        expect(page).not_to have_css(".field_with_errors")
        expect(page).to have_css(".fr-radio-group > input[type='radio'][value='member'] + label", text: "Membre")
      end

      it "shows a missing address under the address field" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect {
          post "/agents", params: {membership: {role: "member", data_stream_codes: ["CERTDC"]}}
        }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-email-messages .fr-message--error",
          text: "Agent doit être désigné par son adresse électronique")
      end

      it "shows the missing habilitation of a member under the data streams" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect { add(data_stream_codes: []) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-data-stream-codes-messages .fr-message--error",
          text: "Habilitations doit compter au moins un flux pour un membre")
      end

      it "refuses a data stream posted outside the subscriptions" do
        sign_in_with_proof
        stub_organisation_subscriptions

        expect { add(data_stream_codes: ["CERTDC", "RECENSEMENT"]) }.not_to change { written }

        expect(response).to have_http_status(:unprocessable_content)
        expect(page).to have_css("#membership-data-stream-codes-messages .fr-message--error", text: "« RECENSEMENT »")
        expect(page).to have_checked_field("Certificat de décès électronique")
      end

      it "renders the unavailability page when the subscriptions cannot be read on submit" do
        sign_in_with_proof
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

        expect { add }.not_to change { written }

        expect(response).to have_http_status(:service_unavailable)
        expect(Hubee::InviteAgentJob).not_to have_been_enqueued
      end
    end

    it "offers the addition from the list of agents" do
      sign_in_local_administrator
      stub_organisation_subscriptions

      get "/agents"

      expect(page).to have_link("Ajouter un agent", href: "/agents/nouveau")
      # Turbo précharge au survol : la page lit l'amont, un survol ne doit pas le faire.
      expect(page).to have_css("a[href='/agents/nouveau'][data-turbo-prefetch='false']")
    end
  end

  # L'entrée de menu suit la policy : un membre ne voit pas un lien qui le mènerait à une 404.
  # Le rôle × habilitation entier, chaque case posée : aucune ne se déduit d'une autre (un membre a
  # toujours une habilitation).
  describe "header navigation" do
    {
      "a member habilitated on a data stream" => {role: :member, codes: ["CERTDC"], offered: false},
      "a local administrator habilitated on a data stream" => {role: :local_administrator, codes: ["CERTDC"], offered: true},
      "a local administrator without habilitation" => {role: :local_administrator, codes: [], offered: true}
    }.each do |agent, setup|
      it "#{setup[:offered] ? "offers" : "does not offer"} the agents to #{agent}" do
        if setup[:role] == :member
          sign_in_member(data_stream_codes: setup[:codes])
        else
          sign_in_local_administrator(data_stream_codes: setup[:codes])
        end
        stub_organisation_subscriptions
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(build(:portail_delivery_list))

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_css("nav.fr-nav a[href='/teledossiers']", text: "Télédossiers")
        if setup[:offered]
          expect(Capybara.string(response.body)).to have_css("nav.fr-nav a[href='/agents']", text: "Agents")
        else
          expect(Capybara.string(response.body)).not_to have_link("Agents")
        end
      end
    end
  end
end
