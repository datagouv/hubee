# frozen_string_literal: true

require "rails_helper"

# Ces exemples bouchonnent Portail::HubAPI et construisent des Portail::Subscription, sauf un qui
# traverse la gem. La traduction est éprouvée dans le spec de la frontière.
RSpec.describe "Portail::Subscriptions", type: :request do
  def rows
    Nokogiri::HTML(response.body).css("table tbody tr").map do |row|
      row.css("td").map { |cell| cell.text.strip }
    end
  end

  describe "GET /abonnements" do
    it "redirects a signed-out visitor to the home page" do
      get "/abonnements"

      expect(response).to redirect_to(root_path)
    end

    # Rien n'est bouchonné en deçà de la frontière : l'abonnement traverse la gem entière.
    it "lists a subscription the upstream serves for the organisation" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      use_hub_api_fake_client.add_subscription(build_v2_subscription(
        organization: build_v2_recipient(siret: ProConnectTestHelper::TEST_SIRET,
          code_insee: ProConnectTestHelper::TEST_INSEE_CODE),
        data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"
      ))

      get "/abonnements"

      expect(response).to have_http_status(:success)
      expect(rows).to eq([["Certificat de décès électronique – CERTDC", "Portail", "Actif"]])
    end

    # Le rôle × habilitation entier : seul le rôle ouvre la page, et l'habilitation ne restreint
    # pas ce qu'elle montre.
    context "reading perimeter" do
      it "lists every subscription of the organisation to a local administrator habilitated on one data stream" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
          subscriptions: [
            build(:portail_subscription, data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"),
            build(:portail_subscription, id: "sub-2", data_stream_code: "AEC", data_stream_name: "Actes d'état civil")
          ]))

        get "/abonnements"

        expect(response).to have_http_status(:success)
        expect(rows.map(&:first)).to eq(["Actes d'état civil – AEC", "Certificat de décès électronique – CERTDC"])
      end

      it "lists every subscription of the organisation to a local administrator without habilitation" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
          subscriptions: [
            build(:portail_subscription, data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"),
            build(:portail_subscription, id: "sub-2", data_stream_code: "AEC", data_stream_name: "Actes d'état civil")
          ]))

        get "/abonnements"

        expect(response).to have_http_status(:success)
        expect(rows.map(&:first)).to eq(["Actes d'état civil – AEC", "Certificat de décès électronique – CERTDC"])
      end

      # Une 404 comme une page inexistante, le refus journalisé ; l'amont n'est pas lu.
      it "refuses the page to a member habilitated on a data stream" do
        agent = sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Subscriptions).not_to receive(:list)

        events = capture_semantic_logger_events { get "/abonnements" }

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_css("h1", text: "Page introuvable")
        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {
            event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: "/abonnements",
            agent_id: agent.id, membership_id: Membership.find_by!(agent: agent).id
          }
        ))
      end

      # La requête amont porte l'organisation ; un abonnement d'une autre est écarté, pas montré.
      it "drops a subscription the upstream served for another organisation" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
          subscriptions: [
            build(:portail_subscription, data_stream_code: "CERTDC"),
            build(:portail_subscription, :of_another_organisation, id: "sub-2", data_stream_code: "AEC")
          ]))

        get "/abonnements"

        expect(response).to have_http_status(:success)
        expect(rows.map(&:first)).to eq(["CERTDC"])
      end
    end

    it "tells the access mode and whether the organisation receives the data stream" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
        subscriptions: [
          build(:portail_subscription, data_stream_code: "A_PORTAIL"),
          build(:portail_subscription, id: "sub-2", data_stream_code: "B_API", access_mode: "api"),
          build(:portail_subscription, id: "sub-3", data_stream_code: "C_DORMANT", read_package: false),
          build(:portail_subscription, id: "sub-4", data_stream_code: "D_SANS_CANAL", access_mode: nil)
        ]))

      get "/abonnements"

      expect(response).to have_http_status(:success)
      expect(rows).to eq([
        ["A_PORTAIL", "Portail", "Actif"],
        ["B_API", "API", "Actif"],
        ["C_DORMANT", "Portail", "Inactif"],
        ["D_SANS_CANAL", "—", "Actif"]
      ])
      page = Capybara.string(response.body)
      expect(page).to have_css("p#subscriptions-api-access-hint.fr-message.fr-message--info",
        exact_text: "Accès API : les télédossiers sont traités dans le logiciel métier de votre structure, ils ne " \
          "s'affichent pas au portail.")
      expect(page).to have_css("p.fr-text--lead + #subscriptions-api-access-hint ~ .fr-table")
    end

    it "invites to activate a subscription never activated, whatever its data stream" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
        subscriptions: [
          build(:portail_subscription, data_stream_code: "A_CERTDC", read_package: false, access_mode: nil),
          build(:portail_subscription, id: "sub-2", data_stream_code: "B_AUTRE", read_package: false, access_mode: nil),
          build(:portail_subscription, id: "sub-3", data_stream_code: "C_DORMANT", read_package: false)
        ]))

      get "/abonnements"

      expect(response).to have_http_status(:success)
      expect(rows).to eq([["A_CERTDC", "—", "À activer"], ["B_AUTRE", "—", "À activer"], ["C_DORMANT", "Portail", "Inactif"]])
      expect(Capybara.string(response.body)).to have_css("td p.fr-badge.fr-badge--warning", text: "À activer", count: 2)
    end

    it "explains no API access when no subscription goes through the API" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
        subscriptions: [build(:portail_subscription), build(:portail_subscription, id: "sub-2", access_mode: nil)]))

      get "/abonnements"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_css(".fr-table")
      expect(Capybara.string(response.body)).not_to have_css(".fr-message--info")
    end

    it "links each subscription to its detail" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
        subscriptions: [build(:portail_subscription, data_stream_name: "Certificat de décès électronique")]))

      get "/abonnements"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_link("Certificat de décès électronique – CERTDC",
        href: "/abonnements/550e8400-e29b-41d4-a716-446655440000")
    end

    it "says so when the organisation has no subscription" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:list)
        .and_return(build(:portail_subscription_list, subscriptions: []))

      get "/abonnements"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("Votre structure n'a aucun abonnement.")
      expect(Capybara.string(response.body)).not_to have_css("table")
    end

    it "says the list is unavailable when the upstream fails" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

      get "/abonnements"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body))
        .to have_text("La liste des abonnements est momentanément indisponible. Réessayez dans quelques instants.")
      expect(Capybara.string(response.body)).not_to have_css("table")
    end
  end

  describe "GET /abonnements/:id" do
    let(:path) { "/abonnements/550e8400-e29b-41d4-a716-446655440000" }

    it "redirects a signed-out visitor to the home page" do
      get path

      expect(response).to redirect_to(root_path)
    end

    # Rien n'est bouchonné en deçà de la frontière : le détail traverse la gem entière.
    it "shows a subscription the upstream serves for the organisation" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      use_hub_api_fake_client.add_subscription(build_v2_subscription_detail(
        subscription: build_v2_subscription(organization: build_v2_recipient(
          siret: ProConnectTestHelper::TEST_SIRET, code_insee: ProConnectTestHelper::TEST_INSEE_CODE
        ))
      ))

      get path

      expect(response).to have_http_status(:success)
      # Le nom seul : le code est dans le récapitulatif, sous « Démarche ».
      expect(Capybara.string(response.body)).to have_css("h1", exact_text: "Certificat de décès électronique")
      expect(Capybara.string(response.body)).to have_title("Abonnement Certificat de décès électronique - HubEE")
    end

    # Le rôle × habilitation entier : seul le rôle ouvre la page, l'habilitation n'y change rien.
    context "reading perimeter" do
      it "shows the subscription to a local administrator habilitated on its data stream" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Subscriptions).to receive(:find).and_return(build(:portail_subscription_detail))

        get path

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_css("h1", text: "CERTDC")
      end

      it "shows the subscription to a local administrator without habilitation" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Subscriptions).to receive(:find).and_return(build(:portail_subscription_detail))

        get path

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_css("h1", text: "CERTDC")
      end

      # Le garde du contrôleur refuse un membre avant toute lecture : une 404 comme pour une page
      # inexistante, le refus journalisé, et l'amont n'est pas appelé.
      it "refuses the page to a member habilitated on the data stream" do
        agent = sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Subscriptions).not_to receive(:find)

        events = capture_semantic_logger_events { get path }

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_css("h1", text: "Page introuvable")
        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {
            event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: path,
            agent_id: agent.id, membership_id: Membership.find_by!(agent: agent).id
          }
        ))
      end

      # L'amont n'est pas cru sur parole : l'abonnée servie est confrontée au rattachement.
      it "refuses a subscription the upstream served for another organisation" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Subscriptions).to receive(:find).and_return(build(:portail_subscription_detail,
          subscription: build(:portail_subscription, :of_another_organisation, data_stream_code: "AUTRE")))

        events = capture_semantic_logger_events { get path }

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_css("h1", text: "Page introuvable")
        expect(Capybara.string(response.body)).not_to have_text("AUTRE")
        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: path}
        ))
      end
    end

    # Ce que l'administrateur local vient vérifier : le canal, l'éditeur, qui reçoit les courriels.
    context "content" do
      def page = Capybara.string(response.body)

      def show_subscription(**attributes)
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Subscriptions).to receive(:find)
          .and_return(build(:portail_subscription_detail, **attributes))

        get path
      end

      # Les réglages demandent une réauthentification : sans preuve, la fiche propose ProConnect, avec ce que
      # l'agent va vivre ; le départ ramène au formulaire.
      it "offers to confirm the identity before changing the settings" do
        show_subscription

        settings = block("Réglages de l'abonnement")
        expect(settings).to have_text("Activer, planifier ou désactiver la réception, choisir le portail ou l'API et l'éditeur qui s'y connecte, et régler qui est prévenu par courriel, et quand.")
        expect(settings).to have_css("#subscription-settings-reauthentication", text: "confirmer votre identité avec ProConnect")
        expect(settings).to have_css(
          "form[action='/abonnements/550e8400-e29b-41d4-a716-446655440000/modifier/reauthentification'] " \
          "button.proconnect-button[aria-describedby='subscription-settings-reauthentication']"
        )
        expect(settings).not_to have_link("Modifier l'abonnement")
      end

      it "links to the settings once the identity is confirmed for this subscription" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        grant_reauthentication(purpose: Portail::Access::Reauthentication.purpose(:subscription_settings, path.split("/").last))
        expect(Portail::HubAPI::Subscriptions).to receive(:find).and_return(build(:portail_subscription_detail))

        get path

        settings = block("Réglages de l'abonnement")
        expect(settings).to have_link("Modifier l'abonnement", href: "/abonnements/550e8400-e29b-41d4-a716-446655440000/modifier")
        expect(settings).not_to have_css(".proconnect-button")
      end

      # Le récapitulatif : un intitulé discret, une valeur mise en avant.
      def value_of(label) = page.find(:xpath, "//dt[normalize-space(.)='#{label}']/following-sibling::dd[1]")

      # Les deux blocs, chacun sous son petit titre, comme sur la fiche d'un télédossier.
      def block(title) = page.find(:xpath, %(//section[h2[normalize-space(.)="#{title}"]]))

      it "sums up the activity, the access mode and the data stream" do
        show_subscription

        expect(response).to have_http_status(:success)
        expect(value_of("État")).to have_css(".fr-badge--success", text: "Actif")
        expect(value_of("Accès")).to have_text("Portail")
        expect(value_of("Démarche")).to have_text("CERTDC")
        expect(page).to have_link("Retour à la liste", href: "/abonnements")
      end

      it "says an unset access mode is not filled in" do
        show_subscription(subscription: build(:portail_subscription, access_mode: nil))

        expect(response).to have_http_status(:success)
        expect(value_of("Accès")).to have_text("Non renseignée")
      end

      it "names the editor of an API subscription, its identifiers beneath" do
        show_subscription(subscription: build(:portail_subscription, access_mode: "api"),
          delegation: build(:portail_delegation))

        expect(response).to have_http_status(:success)
        expect(block("Éditeur délégué")).to have_css(".fr-text--lg.fr-text--bold", text: "Solution interne")
        expect(block("Éditeur délégué")).to have_text("SIRET 13002526500013 · Code INSEE 75056")
      end

      it "names the internal solution without its placeholder identifiers" do
        show_subscription(subscription: build(:portail_subscription, access_mode: "api"),
          delegation: build(:portail_delegation, editor_siret: Portail::Editor::INTERNAL_SOLUTION_SIRET,
            editor_insee_code: Portail::Editor::INTERNAL_SOLUTION_INSEE_CODE, editor_name: "SOLUTION INTERNE"))

        expect(response).to have_http_status(:success)
        expect(block("Éditeur délégué")).to have_css("p.fr-text--lg.fr-text--bold.fr-mb-0", exact_text: "SOLUTION INTERNE")
        expect(block("Éditeur délégué")).to have_no_text("SIRET")
      end

      it "identifies an unnamed editor by its SIRET and INSEE code" do
        show_subscription(subscription: build(:portail_subscription, access_mode: "api"),
          delegation: build(:portail_delegation, editor_name: nil))

        expect(response).to have_http_status(:success)
        expect(block("Éditeur délégué")).to have_css(".fr-text--lg.fr-text--bold",
          text: "SIRET 13002526500013 · Code INSEE 75056")
      end

      # Se connecter soi-même se dit « Solution interne » : sans éditeur, rien n'est renseigné.
      it "says the editor of an API subscription without editor is not filled in" do
        show_subscription(subscription: build(:portail_subscription, access_mode: "api"), delegation: nil)

        expect(response).to have_http_status(:success)
        expect(block("Éditeur délégué")).to have_css("p.fr-text--lg.fr-text--bold", exact_text: "Non renseigné")
        expect(block("Éditeur délégué")).not_to have_text("se connecte elle-même")
      end

      # La gem n'en sert pas en mode portail ; l'écran ne s'y fie pas pour autant.
      it "leaves out the editor of a portal subscription" do
        show_subscription(delegation: build(:portail_delegation))

        expect(response).to have_http_status(:success)
        expect(page).to have_css("h2", text: "Être prévenu par courriel")
        expect(page).not_to have_text("Éditeur délégué")
        expect(page).not_to have_text("Solution interne")
      end

      # La fréquence est un réglage, pas un statut : du texte, pas un badge.
      it "names the frequency shortly, explains it beneath, and counts and lists the recipients" do
        show_subscription(delivery_email_configuration: build(:portail_delivery_email_configuration,
          frequency: "twice_daily", recipients: ["a@commune.fr", "b@commune.fr"]))

        expect(response).to have_http_status(:success)
        emails = block("Être prévenu par courriel")
        expect(emails).not_to have_css(".fr-badge")
        expect(value_of("Fréquence")).to have_css("p.fr-text--bold", text: "Deux fois par jour")
        expect(value_of("Fréquence")).to have_text("Un récapitulatif des télédossiers en attente, le matin et à midi")
        expect(value_of("Destinataires")).to have_text("2 adresses seront prévenues")
        expect(value_of("Destinataires").all("li").map(&:text)).to eq(["a@commune.fr", "b@commune.fr"])
      end

      # Toutes les adresses, sans repli : la liste est courte, et deux colonnes la tiennent.
      it "lists every recipient, in two columns" do
        recipients = %w[a b c d e].map { "#{it}@commune.fr" }
        show_subscription(delivery_email_configuration: build(:portail_delivery_email_configuration, recipients:))

        expect(response).to have_http_status(:success)
        expect(value_of("Destinataires")).to have_text("5 adresses seront prévenues")
        expect(value_of("Destinataires").all("ul.subscription-recipients-list li.fr-text--sm").map(&:text)).to eq(recipients)
        expect(value_of("Destinataires")).not_to have_css("details")
      end

      it "hides the recipients when no email is sent" do
        show_subscription(delivery_email_configuration: build(:portail_delivery_email_configuration,
          frequency: "none", recipients: ["a@commune.fr"]))

        expect(response).to have_http_status(:success)
        expect(value_of("Fréquence")).to have_text("Aucun courriel")
        expect(page).not_to have_text("a@commune.fr")
        expect(page).not_to have_xpath("//dt[normalize-space(.)='Destinataires']")
      end

      it "shows the recipients of an unknown frequency" do
        show_subscription(delivery_email_configuration: build(:portail_delivery_email_configuration,
          frequency: "unknown", recipients: ["a@commune.fr"]))

        expect(response).to have_http_status(:success)
        expect(value_of("Fréquence")).to have_text("Non renseignée")
        expect(value_of("Destinataires")).to have_css("li", text: "a@commune.fr")
      end

      it "says when no address is set" do
        show_subscription(delivery_email_configuration: build(:portail_delivery_email_configuration, recipients: []))

        expect(response).to have_http_status(:success)
        expect(value_of("Fréquence")).to have_text("À chaque télédossier")
        expect(value_of("Destinataires")).to have_text("Aucune adresse")
      end

      # Un doublon actif sur le même flux peut faire partir des courriels vers ces adresses : la
      # page ne l'exclut pas, elle montre ce qui est réglé.
      it "warns that an inactive subscription receives nothing, and still shows its settings" do
        show_subscription(subscription: build(:portail_subscription, read_package: false))

        expect(response).to have_http_status(:success)
        expect(value_of("État")).to have_css(".fr-badge", text: "Inactif")
        # Une alerte dans le contenu, pas un bandeau `fr-notice`, réservé à l'information de tout le site.
        expect(page).to have_css(".fr-alert.fr-alert--info",
          text: "Abonnement inactif : la structure ne reçoit pas de télédossiers par cet abonnement.")
        expect(block("Être prévenu par courriel")).to have_text("À chaque télédossier")
        expect(block("Être prévenu par courriel")).to have_css("li", text: "contact@commune.fr")
      end

      {"CERTDC" => "CERTDC", "another data stream" => "AEC"}.each do |label, code|
        it "invites to activate a #{label} subscription never activated" do
          show_subscription(subscription: build(:portail_subscription, data_stream_code: code, read_package: false,
            access_mode: nil))

          expect(response).to have_http_status(:success)
          expect(value_of("État")).to have_css(".fr-badge.fr-badge--warning", exact_text: "À activer")
        end
      end

      it "announces when a scheduled activation takes effect" do
        show_subscription(subscription: build(:portail_subscription, read_package: false,
          read_package_from: Time.zone.local(2026, 12, 24)))

        expect(response).to have_http_status(:success)
        expect(value_of("État")).to have_css(".fr-badge", text: "Activation le 24/12/2026")
        expect(page).to have_css(".fr-alert.fr-alert--info",
          text: "Activation planifiée : la structure recevra les télédossiers de ce flux à partir du 24/12/2026.")
        expect(page).not_to have_text("Abonnement inactif")
      end
    end

    it "answers not found for a subscription the upstream does not know" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:find).and_raise(Portail::HubAPI::NotFound)

      get path

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_css("h1", text: "Page introuvable")
    end

    # Le bloc ne fait que proposer : le secret n'est lu qu'au clic, par un POST qui exige une
    # réauthentification faite juste avant. Le bloc dit où en est l'agent ; le POST seul décide.
    context "credentials" do
      def page = Capybara.string(response.body)

      def section = page.find(:xpath, %(//section[h2[normalize-space(.)="Identifiants de connexion à l'API"]]))

      def consultations_path = "/abonnements/550e8400-e29b-41d4-a716-446655440000/identifiants/consultations"

      def show_subscription(access_mode:, data_stream_codes: ["CERTDC"], read_package: true, read_package_from: nil,
        reauthenticated: false)
        sign_in_local_administrator(data_stream_codes:)
        if reauthenticated
          grant_reauthentication(purpose: Portail::Access::Reauthentication.purpose(:credentials, path.split("/").last))
        end
        expect(Portail::HubAPI::Subscriptions).to receive(:find)
          .and_return(build(:portail_subscription_detail,
            subscription: build(:portail_subscription, access_mode:, read_package:, read_package_from:)))
        expect(Portail::HubAPI::Subscriptions).not_to receive(:credentials)

        get path
      end

      # Hors Turbo : sans preuve, la réponse quitte le domaine vers ProConnect. Le bouton officiel dit
      # où part l'agent ; la déconnexion qui l'attend est liée au bouton.
      it "offers to confirm the identity with ProConnect first, warning of the logout, without reading anything" do
        show_subscription(access_mode: "api")

        expect(response).to have_http_status(:success)
        expect(section).to have_css("form[method='post'][data-turbo='false'][action='#{consultations_path}'] " \
          "button.proconnect-button", text: "S'identifier avec ProConnect")
        expect(section).to have_text("confirmez d'abord votre identité avec ProConnect : vous serez déconnecté " \
          "de ProConnect, y compris de vos autres services")
        expect(section).to have_text("Chaque accès est enregistré à votre nom.")
        warning_id = section.find("p", text: "confirmez d'abord votre identité")[:id]
        expect(section).to have_css("button[aria-describedby='#{warning_id}']")
        expect(section).not_to have_button("Obtenir les identifiants")
      end

      # L'organisation prépare son logiciel avant la date : l'amont sert déjà le client OAuth.
      it "offers the credentials of a scheduled API activation" do
        show_subscription(access_mode: "api", read_package: false, read_package_from: 3.days.from_now)

        expect(section).to have_button("S'identifier avec ProConnect")
      end

      # Au retour : la preuve vaut pour cet abonnement, le bloc le dit avec son échéance. Il ne lit
      # rien et ne consomme rien : c'est le POST qui le fera.
      it "says the identity is verified until when, and offers the credentials, without consuming the proof" do
        freeze_time Time.zone.local(2026, 11, 24, 14, 27, 30)
        show_subscription(access_mode: "api", reauthenticated: true)

        expect(response).to have_http_status(:success)
        # La page ne change pas d'elle-même : passé cette heure, ou une fois la preuve utilisée (dans un
        # autre onglet par exemple), le clic repartira vers ProConnect. Le texte le dit, déconnexion comprise.
        # Une information, pas un succès : rien n'est encore obtenu.
        expect(section).to have_css(".fr-alert--info", text: "Identité vérifiée. Vous pouvez obtenir les " \
          "identifiants une fois, jusqu'à 14 h 32. Ensuite, il faudra de nouveau confirmer votre identité avec " \
          "ProConnect, ce qui vous déconnectera de vos autres services.")
        expect(section).to have_css("form[method='post'][data-turbo='false'][action='#{consultations_path}'] " \
          "button.fr-btn", text: "Obtenir les identifiants")
        expect(section).not_to have_css(".proconnect-button")
        expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
      end

      # Le retour de la réauthentification ramène au bloc, qui dit que l'agent peut continuer.
      it "brings the agent back to the block once the identity is verified" do
        agent = sign_in_local_administrator
        mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa")
        reauthenticate(from: consultations_path)
        expect(response).to redirect_to("#{path}#identifiants")
        expect(Portail::HubAPI::Subscriptions).to receive(:find)
          .and_return(build(:portail_subscription_detail, subscription: build(:portail_subscription, access_mode: "api")))
        expect(Portail::HubAPI::Subscriptions).not_to receive(:credentials)

        follow_redirect!

        # Un seul message : le bloc, pas de bandeau qui le répète en haut de page.
        expect(page).to have_css(".fr-alert", text: "Identité vérifiée.", count: 1)
        expect(page).to have_css("section#identifiants .fr-alert--info", text: "Vous pouvez obtenir les identifiants")
      end

      # Le rôle seul ouvre les identifiants : l'habilitation n'y change rien. Un membre n'atteint pas
      # le détail (voir « reading perimeter »).
      it "offers the same to a local administrator without habilitation" do
        show_subscription(access_mode: "api", data_stream_codes: [])

        expect(response).to have_http_status(:success)
        expect(section).to have_css("button.proconnect-button", text: "S'identifier avec ProConnect")
      end

      # Sans client OAuth propre, rien à proposer : le bloc ne ferait que constater un manque.
      it "leaves the block out of a portal subscription" do
        show_subscription(access_mode: "portal")

        expect(response).to have_http_status(:success)
        expect(page).not_to have_text("Identifiants de connexion à l'API")
      end

      # Inactif, l'abonnement ne sert à rien à son logiciel : rien à proposer.
      it "leaves the block out of an inactive API subscription" do
        show_subscription(access_mode: "api", read_package: false)

        expect(response).to have_http_status(:success)
        expect(page).to have_text("Abonnement inactif")
        expect(page).not_to have_text("Identifiants de connexion à l'API")
      end

      it "leaves the block out when the access mode is unset" do
        show_subscription(access_mode: nil)

        expect(response).to have_http_status(:success)
        expect(page).not_to have_text("Identifiants de connexion à l'API")
      end
    end

    it "says the service is unavailable when the upstream fails" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:find).and_raise(Portail::HubAPI::Unavailable)

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
    end
  end

  # Un identifiant que la gem refuse avant tout appel : la 404 du portail, comme pour un abonnement
  # inconnu.
  describe "GET /abonnements/:id with a malformed id" do
    # Sans bouchon : c'est le refus réel de la gem, avant tout appel, qui doit donner la 404.
    it "answers not found for a malformed id" do
      sign_in_local_administrator
      use_hub_api_fake_client

      get "/abonnements/pas-un-uuid"

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_css("h1", text: "Page introuvable")
    end

    # Un suffixe de format n'est pas un format servi : il fait partie de l'identifiant, que la gem
    # refuse. Un robot qui essaie `.json` reçoit la même 404 que pour tout identifiant malformé.
    it "answers not found for an id carrying a format suffix" do
      sign_in_local_administrator
      use_hub_api_fake_client

      get "/abonnements/pas-un-uuid.json"

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_css("h1", text: "Page introuvable")
    end
  end

  # L'entrée de menu suit la policy : un membre ne voit pas un lien qui le mènerait à une 404.
  describe "header navigation" do
    it "offers the subscriptions to a local administrator" do
      sign_in_local_administrator
      stub_organisation_subscriptions
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(build(:portail_delivery_list))

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_css("nav.fr-nav a[href='/abonnements']", text: "Abonnements")
    end

    it "does not offer them to a member" do
      sign_in_member
      stub_organisation_subscriptions
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(build(:portail_delivery_list))

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_css("nav.fr-nav a[href='/teledossiers']", text: "Télédossiers")
      expect(Capybara.string(response.body)).not_to have_link("Abonnements")
    end
  end
end
