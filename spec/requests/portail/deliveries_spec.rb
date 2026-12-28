# frozen_string_literal: true

require "rails_helper"

# Ces exemples bouchonnent Portail::HubAPI et construisent des Portail::Delivery. La traduction
# de la gem est éprouvée dans le spec de la frontière, la chaîne entière dans Cucumber.
RSpec.describe "Portail::Deliveries", type: :request do
  # Ce que la frontière rend, la page écrite à plat : les bouchons ne parlent que de ce qui
  # compte pour l'exemple.
  def upstream_list(deliveries: [], **page)
    build(:portail_delivery_list, deliveries:, page: build(:portail_delivery_page, **page))
  end

  # L'organisation de l'agent connecté, dans le vocabulaire de la gem : son client bouchonné
  # filtre sur ce couple, comme l'API.
  def upstream_recipient
    build_v2_recipient(siret: ProConnectTestHelper::TEST_SIRET,
      code_insee: ProConnectTestHelper::TEST_INSEE_CODE)
  end

  # Les abonnements de l'organisation nomment ses flux, pour tout le monde : les exemples qui les
  # traversent entièrement rétablissent l'appel d'origine.
  before do
    stub_organisation_subscriptions
    stub_data_stream
  end

  describe "GET /teledossiers" do
    it "redirects a signed-out visitor to the home page" do
      get "/teledossiers"

      expect(response).to redirect_to(root_path)
    end

    # Rien n'est bouchonné en deçà de la frontière : le télédossier traverse la gem entière.
    it "lists a delivery the upstream serves for the organisation" do
      sign_in_member
      use_hub_api_fake_client.add_case(
        build_v2_delivery(state: :transmitted, recipient: upstream_recipient)
      )

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body))
        .to have_link("DGS-CERTDC-0000000000001-01", href: "/teledossiers/94b1b09d-b47f-4480-9b48-93b8b36108f2")
      expect(response.body).not_to include("g.dubois@example.fr")
    end

    it "lists the deliveries of the agent organisation" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .and_return(upstream_list(deliveries: [build(:portail_delivery_summary)]))

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("DGS-CERTDC-0000000000001-01")
      expect(Capybara.string(response.body)).to have_text("CERTDC")
    end

    # L'intitulé identifie la démarche sans connaître les codes. La liste et le filtre le
    # répètent d'une ligne à l'autre : le nom seul, le code restant au détail, pour le support.
    context "data stream names" do
      it "names the data stream of each row from the subscriptions, without its code" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        stub_organisation_subscriptions({"CERTDC" => "Certificat de décès électronique", "AEC" => "Actes d'état civil"})
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list(deliveries: [
          build(:portail_delivery_summary),
          build(:portail_delivery_summary, id: "0a11c2f4-0000-4000-8000-000000000044",
            number: "DGS-AEC-0000000000002-01", data_stream_code: "AEC")
        ]))

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        cells = Nokogiri::HTML(response.body).css("table tbody tr td:nth-child(2)").map { |cell| cell.text.strip }
        expect(cells).to eq(["Certificat de décès électronique", "Actes d'état civil"])
      end

      # Une démarche que les abonnements ne nomment pas reste listée et identifiable par son code.
      it "falls back to the code alone for a data stream the subscriptions do not name" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        stub_organisation_subscriptions({"CERTDC" => "Certificat de décès électronique", "AEC" => nil})
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list(deliveries: [
          build(:portail_delivery_summary, number: "DGS-AEC-0000000000002-01", data_stream_code: "AEC")
        ]))

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        cells = Nokogiri::HTML(response.body).css("table tbody tr td:nth-child(2)").map { |cell| cell.text.strip }
        expect(cells).to eq(["AEC"])
      end

      # Les abonnements disent aussi par où l'organisation reçoit chaque flux : sans eux, un membre
      # habilité n'a rien à lire, comme l'administrateur local.
      it "renders the page with an alert, without asking for the deliveries, when the subscriptions are unavailable" do
        sign_in_member
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
      end

      # Le filtre se choisit à la lecture, et son rappel en tag aussi.
      it "names the data streams offered by the filter and recalled as active filters" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        stub_organisation_subscriptions({"CERTDC" => "Certificat de décès électronique", "AEC" => nil})
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers", params: {flux: "CERTDC"}

        expect(response).to have_http_status(:success)
        form = Capybara.string(response.body).find("form[action='/teledossiers'][method='get']")
        expect(form).to have_checked_field("Certificat de décès électronique", exact: true)
        expect(form).to have_unchecked_field("AEC")
        tags = Capybara.string(response.body).find("ul.fr-tags-group")
        expect(tags).to have_link("Certificat de décès électronique", exact: true, href: "/teledossiers?statut=transmitted")
        expect(tags).to have_css("a.fr-tag--dismiss[aria-label='Retirer le filtre Certificat de décès électronique']")
      end

      # Des noms rangés par code se liraient dans le désordre : le filtre suit l'ordre des noms,
      # le code remplaçant un nom manquant.
      it "orders the data streams offered by the filter by name" do
        sign_in_member(data_stream_codes: ["A_FLUX", "M_FLUX", "Z_FLUX"])
        stub_organisation_subscriptions({"A_FLUX" => "Zèbre", "M_FLUX" => nil, "Z_FLUX" => "Abeille"})
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        labels = Nokogiri::HTML(response.body).css("form[action='/teledossiers'] .fr-checkbox-group label").map { |label| label.text.strip }
        expect(labels).to eq(["Abeille", "M_FLUX", "Zèbre"])
      end
    end

    it "opens on the transmitted state by default" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .with(hash_including(state: "transmitted", page: 1))
        # Le hash complet est éprouvé dans le spec de l'étape FetchList.
        .and_return(upstream_list)

      get "/teledossiers"
    end

    it "honours the state and the page requested as parameters" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        # Le hash complet est éprouvé dans le spec de l'étape FetchList.
        .with(hash_including(state: "acknowledged", page: 2))
        .and_return(upstream_list)

      get "/teledossiers", params: {statut: "acknowledged", page: "2"}
    end

    # Le menu rend ce que l'amont a compté, dans l'ordre reçu : aucune liste d'états ici.
    it "offers every state the upstream counted, with its total" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
        upstream_list(counts_by_state: {"transmitted" => 12, "acknowledged" => 3, "done" => 41})
      )

      get "/teledossiers"

      expect(response).to have_http_status(:success)

      menu = Capybara.string(response.body).find("nav.fr-sidemenu")
      expect(menu).to have_link("Nouveau 12", href: "/teledossiers?statut=transmitted")
      expect(menu).to have_link("Reçu 3", href: "/teledossiers?statut=acknowledged")
      expect(menu).to have_link("Traité 41", href: "/teledossiers?statut=done")
    end

    # Rien n'est bouchonné en deçà de la frontière : c'est elle qui masque l'état. Supervisé
    # par HubEE, l'état d'erreur d'intégration n'est pas une page du service instructeur.
    it "hides the integration error state from the menu even when the upstream counts it" do
      sign_in_member
      client = use_hub_api_fake_client
      client.add_case(build_v2_delivery(state: :transmitted, recipient: upstream_recipient))
      client.add_case(build_v2_delivery(
        id: "0a11c2f4-0000-4000-8000-000000000044", number: "DGS-CERTDC-0000000000002-01",
        state: :integration_error, recipient: upstream_recipient
      ))

      get "/teledossiers"

      expect(response).to have_http_status(:success)

      menu = Capybara.string(response.body).find("nav.fr-sidemenu")
      expect(menu).to have_link("Nouveau 1", href: "/teledossiers?statut=transmitted")
      expect(menu).to have_link("Clos 0", href: "/teledossiers?statut=closed")
      expect(menu).not_to have_link(href: "/teledossiers?statut=integration_error")
    end

    it "marks the state being shown as the current page in the menu" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .and_return(upstream_list(counts_by_state: {"done" => 41}))

      get "/teledossiers?statut=done"

      expect(response).to have_http_status(:success)

      expect(Capybara.string(response.body))
        .to have_css("nav.fr-sidemenu a[aria-current='page']", text: "Traité")
    end

    # Sans titre visible : un second « Filtrer » à côté du panneau des filtres ferait lire deux
    # zones de filtre. On est toujours dans un état, le menu se lit comme une navigation.
    it "names the state menu without a visible title" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .and_return(upstream_list(counts_by_state: {"done" => 41}))

      get "/teledossiers"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_css("nav.fr-sidemenu[aria-label='États des télédossiers']")
      expect(page).to have_button("États des télédossiers", class: "fr-sidemenu__btn")
      expect(page).to have_no_css(".fr-sidemenu__title")
      expect(page).to have_no_text("Filtrer par état")
    end

    # Le menu survit à l'état vide : le compteur d'un autre état dit à l'agent où aller.
    it "keeps the state menu alongside an empty state" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .and_return(upstream_list(deliveries: [],
          counts_by_state: {"transmitted" => 0, "done" => 41}))

      get "/teledossiers"

      expect(response).to have_http_status(:success)

      expect(Capybara.string(response.body)).to have_text("Aucun télédossier dans cet état")
      expect(Capybara.string(response.body))
        .to have_link("Traité 41", href: "/teledossiers?statut=done")
    end

    # L'amont ne sert qu'un état à la fois : une colonne « État » serait constante.
    it "does not repeat the filtered state on every row" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .and_return(upstream_list(deliveries: [build(:portail_delivery_summary)]))

      get "/teledossiers"

      expect(response).to have_http_status(:success)

      headers = Nokogiri::HTML(response.body).css("table thead th").map(&:text)
      expect(headers).to eq(["Numéro", "Flux", "Transmis le", "Mise à jour le"])
    end

    it "announces how many deliveries there are before the first row" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
        upstream_list(deliveries: [build(:portail_delivery_summary)],
          pagination: build(:portail_pagination, total: 637, total_pages: 26))
      )

      get "/teledossiers"

      expect(response).to have_http_status(:success)

      expect(Capybara.string(response.body)).to have_text("637 télédossiers")
    end

    # Un filtre refusé donne une erreur affichée, jamais un filtre réinitialisé en silence.
    it "shows the refusal when the upstream rejects the requested filter" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .and_raise(Portail::HubAPI::InvalidRequest)

      get "/teledossiers", params: {tri: "n-importe-quoi"}

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")
    end

    # Tout état hors périmètre, celui que l'amont sert comme celui qu'il ne connaît pas : le
    # portail le refuse lui-même, avant tout appel, avec la page d'un filtre refusé par l'amont.
    it "shows the same refusal for a state the portal does not serve, without asking the upstream" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).not_to receive(:list)

      get "/teledossiers", params: {statut: "integration_error"}
      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")

      get "/teledossiers", params: {statut: "n-importe-quoi"}
      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")
    end

    # Rien n'est bouchonné en deçà de la frontière : c'est le vrai refus de la gem qui se produit.
    it "shows the refusal for a non-scalar state parameter" do
      sign_in_member
      use_hub_api_fake_client

      get "/teledossiers", params: {statut: ["transmitted"]}

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")
    end

    it "shows the refusal for a non-scalar page parameter" do
      sign_in_member
      use_hub_api_fake_client

      get "/teledossiers", params: {page: ["2"]}

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")
    end

    # Un membre habilité seulement sur un flux que l'organisation reçoit par l'API.
    it "explains the lack of habilitation instead of showing a mute empty table" do
      sign_in_member(data_stream_codes: ["DEMO_API"])
      expect_organisation_subscriptions("DEMO_API" => "api")
      # Un périmètre vide ne part jamais en aval : il y vaudrait « aucun filtre ».
      expect(Portail::HubAPI::Deliveries).not_to receive(:list)

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("aucun flux")
    end

    # Une panne est un incident, signalé à la frontière : la page se rend quand même.
    it "renders the page with an alert when the upstream is failing" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

      get "/teledossiers"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
    end

    # `?page=` vide est ce qu'un formulaire soumet avec un champ vide, pas un paramètre trafiqué.
    it "falls back to the first page when the page parameter is empty" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:list)
        .with(hash_including(page: 1))
        .and_return(upstream_list)

      get "/teledossiers", params: {page: ""}
    end

    # La couverture n'instrumente pas les gabarits : sans cet exemple, le partial est un chemin mort.
    it "renders the pagination when the result spans several pages" do
      sign_in_member
      pagination = build(:portail_pagination, current_page: 2, total_pages: 5)
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
        upstream_list(pagination: pagination,
          deliveries: [build(:portail_delivery_summary)])
      )

      get "/teledossiers", params: {page: "2"}

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_link("Page précédente", href: teledossiers_path(statut: "transmitted", page: 1))
      expect(page).to have_link("Page suivante", href: teledossiers_path(statut: "transmitted", page: 3))
      # La page courante est marquée et n'est pas un lien.
      expect(page).to have_css("a.fr-pagination__link[aria-current='page']", text: "2")
    end

    it "marks the elided pages with the DSFR segment" do
      sign_in_member
      pagination = build(:portail_pagination, current_page: 20, total_pages: 40)
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
        upstream_list(pagination: pagination,
          deliveries: [build(:portail_delivery_summary)])
      )

      get "/teledossiers", params: {page: "20"}

      expect(response).to have_http_status(:success)
      elided = Nokogiri::HTML(response.body).css("nav.fr-pagination span.fr-pagination__link")
      expect(elided.map { |span| span.text.strip }).to eq(["…", "…"])
    end

    # Un contrôle qui disparaît entre deux pages déplace la navigation sous l'utilisateur.
    it "keeps the previous control in place, disabled, on the first page" do
      sign_in_member
      pagination = build(:portail_pagination, current_page: 1, total_pages: 3)
      expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
        upstream_list(pagination: pagination,
          deliveries: [build(:portail_delivery_summary)])
      )

      get "/teledossiers"

      expect(response).to have_http_status(:success)

      expect(Capybara.string(response.body))
        .to have_css("a.fr-pagination__link--prev[aria-disabled='true']:not([href])")
    end

    # La matrice rôle × habilitation côté liste : ce qui part réellement à la frontière. La
    # règle elle-même est éprouvée dans le spec de la policy.
    context "reading perimeter" do
      it "filters the list on the codes a member is habilitated to" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          # Le reste du hash est éprouvé dans le spec de l'étape FetchList.
          .with(hash_including(data_stream_codes: match_array(["CERTDC", "AEC"])))
          .and_return(upstream_list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)
      end

      it "filters the list of a local administrator with named habilitations too" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          # Le reste du hash est éprouvé dans le spec de l'étape FetchList.
          .with(hash_including(data_stream_codes: ["CERTDC"]))
          .and_return(upstream_list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)
      end

      # Le système client de l'organisation traite un flux reçu par l'API : ni le rôle ni
      # l'habilitation n'y changent rien. L'amont n'est interrogé que sur les flux reçus par le
      # portail, et ce qu'il servirait d'autre ne s'affiche pas. Sans filtre, il servirait toute
      # l'organisation. Aucune combinaison ne se déduit d'une autre.
      {
        "a member habilitated on both data streams" => {role: :member, codes: ["CERTDC", "DEMO_API"], listed: true},
        "a member habilitated on the API data stream alone" => {role: :member, codes: ["DEMO_API"], listed: false},
        "a local administrator without habilitation" => {role: :local_administrator, codes: [], listed: true},
        "a local administrator habilitated on both data streams" => {role: :local_administrator, codes: ["CERTDC", "DEMO_API"], listed: true}
      }.each do |agent, setup|
        it "#{setup[:listed] ? "lists the portal data stream alone" : "lists nothing"} to #{agent}, the organisation receiving the other through the API" do
          if setup[:role] == :member
            sign_in_member(data_stream_codes: setup[:codes])
          else
            sign_in_local_administrator(data_stream_codes: setup[:codes])
          end
          expect_organisation_subscriptions("CERTDC" => "portal", "DEMO_API" => "api")
          if setup[:listed]
            expect(Portail::HubAPI::Deliveries).to receive(:list)
              # Le reste du hash est éprouvé dans le spec de l'étape FetchList.
              .with(hash_including(data_stream_codes: ["CERTDC"]))
              .and_return(upstream_list(deliveries: [
                build(:portail_delivery_summary),
                build(:portail_delivery_summary, id: "par-api", number: "DGS-DEMO-0000000000003-01",
                  data_stream_code: "DEMO_API")
              ]))
          else
            expect(Portail::HubAPI::Deliveries).not_to receive(:list)
          end

          get "/teledossiers"

          expect(response).to have_http_status(:success)
          page = Capybara.string(response.body)
          if setup[:listed]
            expect(page).to have_link("DGS-CERTDC-0000000000001-01")
          else
            expect(page).to have_text("Vous n'êtes habilité sur aucun flux consultable dans le portail")
          end
          expect(page).to have_no_text("DGS-DEMO-0000000000003-01")
        end
      end

      # Le filtre puis chaque ligne lisent le mode d'accès : le cache de la frontière sert la même
      # lecture, une seule part à l'amont.
      it "reads the organisation subscriptions once from the upstream for the whole page" do
        sign_in_member
        expect(Portail::HubAPI::Subscriptions).to receive(:list).once.and_return(build(:portail_subscription_list))
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list(deliveries: [
          build(:portail_delivery_summary),
          build(:portail_delivery_summary, id: "0a11c2f4-0000-4000-8000-000000000045",
            number: "DGS-CERTDC-0000000000005-01")
        ]))

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_link("DGS-CERTDC-0000000000005-01")
      end

      it "tells a member habilitated on data streams received through the API alone that nothing can be shown, without asking the upstream" do
        sign_in_member(data_stream_codes: ["DEMO_API"])
        expect_organisation_subscriptions("DEMO_API" => "api")
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("Vous n'êtes habilité sur aucun flux consultable dans " \
          "le portail ; aucun télédossier ne peut vous être présenté. Rapprochez-vous de l'administrateur local de " \
          "votre structure.")
      end

      # Un administrateur local n'a personne vers qui se tourner : la page lui dit où voir le canal
      # de chaque flux, sans le renvoyer à lui-même. Les deux cas qui l'y mènent.
      {
        "habilitated on data streams received through the API alone" => {codes: ["DEMO_API"], subscriptions: {"DEMO_API" => "api"}},
        "without habilitation, the organisation receiving nothing through the portal" => {codes: [], subscriptions: {"DEMO_API" => "api"}}
      }.each do |situation, setup|
        it "points a local administrator #{situation} to the subscriptions, without asking the upstream" do
          sign_in_local_administrator(data_stream_codes: setup[:codes])
          expect_organisation_subscriptions(setup[:subscriptions])
          expect(Portail::HubAPI::Deliveries).not_to receive(:list)

          get "/teledossiers"

          expect(response).to have_http_status(:success)
          page = Capybara.string(response.body)
          expect(page).to have_css("p.fr-text--lead", text: "Aucun flux de votre périmètre n'est reçu par le portail ; " \
            "aucun télédossier ne peut vous être présenté.")
          expect(page).to have_link("Voir les abonnements de ma structure", href: "/abonnements")
          expect(page).to have_no_text("Rapprochez-vous")
        end
      end

      # L'amont est un tiers : s'il ignore le filtre, la ligne hors habilitation ne s'affiche
      # pas, la page reste servie, et l'anomalie part en alerte et sur le canal CSIRT.
      it "hides and reports a delivery the upstream served outside the habilitations" do
        agent = sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
          upstream_list(deliveries: [
            build(:portail_delivery_summary, number: "DGS-CERTDC-0000000000001-01"),
            build(:portail_delivery_summary, id: "hors-perimetre", number: "DGS-AEC-0000000000002-01",
              data_stream_code: "AEC")
          ])
        )
        expect(Sentry).to receive(:capture_message).with(
          a_string_including("Périmètre non respecté par l'amont sur /teledossiers : 1 élément"),
          level: :warning, extra: hash_including(dropped_ids: ["hors-perimetre"])
        )

        events = capture_semantic_logger_events { get "/teledossiers" }

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("DGS-CERTDC-0000000000001-01")
        expect(Capybara.string(response.body)).to have_no_text("DGS-AEC-0000000000002-01")
        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {
            event: "Portail::Access::Refusal", reason: :upstream_mismatch, path: "/teledossiers",
            dropped_ids: ["hors-perimetre"], membership_id: Membership.find_by!(agent: agent).id,
            ip_address: "127.0.0.1"
          }
        ))
      end
    end

    # L'état de navigation est porté par l'URL : rechargeable et partageable.
    context "filters and sort" do
      it "honours the filters and the sort requested as parameters" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          # Le hash complet est éprouvé dans le spec de l'étape FetchList.
          .with(hash_including(data_stream_codes: ["AEC"], transmitted_from: "2026-08-01",
            transmitted_to: "2026-08-31", sort: "updated_at", direction: "asc"))
          .and_return(upstream_list)

        get "/teledossiers", params: {flux: "AEC", du: "2026-08-01", au: "2026-08-31", tri: "updated_at", ordre: "asc"}

        expect(response).to have_http_status(:success)
      end

      # Le formulaire repart de l'URL : ce qui est demandé reste affiché, l'état compris, en
      # champ caché parce que seule l'URL le connaît. Temps figé : la borne des dates est
      # « aujourd'hui », un passage de minuit entre le rendu et l'assertion la ferait mentir.
      it "renders the filter form on the offered data streams, with the requested values kept" do
        travel_to Time.zone.local(2026, 9, 8, 12)
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers", params: {statut: "done", flux: "AEC", du: "2026-08-01", au: "2026-08-31",
                                      tri: "updated_at", ordre: "asc"}

        expect(response).to have_http_status(:success)

        # Le panneau reste replié : les tags des filtres actifs disent déjà ce qui restreint la liste.
        expect(Capybara.string(response.body))
          .to have_css("section.fr-accordion button[aria-controls='delivery-filters'][aria-expanded='false']")
        form = Capybara.string(response.body).find("form[action='/teledossiers'][method='get']", visible: :all)
        # Un groupe de cases, pas un select : nhube permettait plusieurs flux à la fois.
        expect(form).to have_css("fieldset legend", text: "Flux")
        expect(form).to have_checked_field("AEC")
        expect(form).to have_unchecked_field("Certificat de décès électronique", exact: true)
        expect(form).to have_field("À partir du", with: "2026-08-01", type: "date")
        expect(form).to have_field("Jusqu'au", with: "2026-08-31", type: "date")
        # Rien n'est transmis dans le futur : le sélecteur s'arrête à aujourd'hui.
        expect(form).to have_css("input[type='date'][name='au'][max='2026-09-08']")
        expect(form).to have_css("input[type='date'][name='du'][max='2026-09-08']")
        expect(form).to have_field("statut", type: "hidden", with: "done")
        # Le tri aussi voyage en champs cachés : filtrer ne doit pas remettre l'ordre par défaut.
        expect(form).to have_field("tri", type: "hidden", with: "updated_at")
        expect(form).to have_field("ordre", type: "hidden", with: "asc")
        expect(form).to have_button("Filtrer")

        # Les filtres posés sont rappelés en tags, chacun un lien vers la page sans lui.
        tags = Capybara.string(response.body).find("ul.fr-tags-group")
        expect(tags).to have_link("AEC", href: "/teledossiers?au=2026-08-31&du=2026-08-01&ordre=asc&statut=done&tri=updated_at")
        expect(tags).to have_link("Transmis du 01/08/2026 au 31/08/2026",
          href: "/teledossiers?flux%5B%5D=AEC&ordre=asc&statut=done&tri=updated_at")
        # Effacer les filtres n'est pas remettre l'ordre : le tri reste, comme dans les tags.
        expect(Capybara.string(response.body))
          .to have_link("Tout effacer", href: "/teledossiers?ordre=asc&statut=done&tri=updated_at")
        # Des tags supprimables, la croix à droite ; le verbe est dans l'intitulé lu.
        expect(tags).to have_css("a.fr-tag.fr-tag--dismiss[aria-label='Retirer le filtre AEC']")
        expect(tags).to have_css("a.fr-tag.fr-tag--dismiss[aria-label='Retirer le filtre Transmis du 01/08/2026 au 31/08/2026']")
      end

      # Numéro, puis période, chacun sur sa ligne, les flux ensuite : la liste des flux, longue pour
      # une structure abonnée à des dizaines de flux, ne repousse plus les champs courts loin du bouton.
      it "lays out the number, then the period on its own line, then the data streams, the button last" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)

        controls = Nokogiri::HTML(response.body).css("#delivery-filters form")
          .css("input:not([type='hidden']), button").map { |control| (control.name == "button") ? control.text.strip : control["name"] }
        expect(controls).to eq(["numero", "du", "au", "flux[]", "flux[]", "Filtrer"])
        # Les deux bornes restent groupées sous leur légende, sous le numéro et non à côté.
        page = Capybara.string(response.body)
        expect(page).to have_css("#delivery-filters form > fieldset#delivery-period legend", text: "Période de transmission")
        expect(page).to have_no_css("#delivery-filters .fr-grid-row #delivery-period")
      end

      # Des colonnes à largeur fixe : passer d'un état à l'autre ne fait plus sauter le tableau, et
      # les dates courtes le font tenir à côté du menu, sans défilement horizontal.
      it "renders the list with fixed columns and short dates" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list(deliveries: [
          build(:portail_delivery_summary, transmitted_at: Time.zone.local(2026, 8, 20, 14, 30),
            updated_at: Time.zone.local(2026, 9, 1, 9, 5))
        ]))

        get "/teledossiers"

        expect(response).to have_http_status(:success)

        table = Capybara.string(response.body).find(".fr-table.delivery-list table")
        expect(table.all("colgroup col").map { |col| col[:class] })
          .to eq(%w[delivery-list__number delivery-list__data-stream delivery-list__date delivery-list__date])
        # Seul le nom du flux passe à la ligne : un numéro coupé à ses tirets se lirait mal.
        expect(table).to have_css("tbody td:nth-child(2).fr-cell--multiline")
        expect(table).to have_css("tbody td.fr-cell--multiline", count: 1)
        expect(table).to have_css("tbody td", exact_text: "20/08/2026 14h30")
        expect(table).to have_css("tbody td", exact_text: "01/09/2026 09h05")
      end

      # Un tri est un lien d'en-tête : le tri courant est annoncé, un clic l'inverse, un clic sur
      # l'autre colonne part des plus récentes. Les filtres voyagent avec.
      it "sorts by the column headers, carrying the filters along" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          .and_return(upstream_list(deliveries: [build(:portail_delivery_summary)]))

        get "/teledossiers", params: {flux: "CERTDC", tri: "updated_at", ordre: "asc"}

        expect(response).to have_http_status(:success)

        page = Capybara.string(response.body)
        expect(page).to have_css("th[aria-sort='ascending']", text: "Mise à jour le")
        # Rails écrit les paramètres dans l'ordre alphabétique ; le sens par défaut est omis.
        expect(page).to have_link("Mise à jour le", href: "/teledossiers?flux%5B%5D=CERTDC&statut=transmitted&tri=updated_at")
        expect(page).to have_link("Transmis le", href: "/teledossiers?flux%5B%5D=CERTDC&statut=transmitted")
        expect(page).to have_no_css("th[aria-sort]", text: "Transmis le")
      end

      it "carries the filters and the sort through the state menu and the pagination" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
          upstream_list(deliveries: [build(:portail_delivery_summary)],
            counts_by_state: {"transmitted" => 12, "done" => 41},
            pagination: build(:portail_pagination, current_page: 1, total_pages: 2))
        )

        get "/teledossiers", params: {flux: "CERTDC", ordre: "asc"}

        expect(response).to have_http_status(:success)

        page = Capybara.string(response.body)
        expect(page).to have_link("Traité 41", href: "/teledossiers?flux%5B%5D=CERTDC&ordre=asc&statut=done")
        expect(page).to have_link("Page suivante", href: "/teledossiers?flux%5B%5D=CERTDC&ordre=asc&page=2&statut=transmitted")
      end

      # Sans filtre, le panneau est replié : la liste est le contenu, le filtre un outil.
      it "keeps the filter panel folded when nothing is filtered" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body))
          .to have_css("section.fr-accordion button[aria-controls='delivery-filters'][aria-expanded='false']")
        expect(Capybara.string(response.body)).to have_button("Filtrer")
      end

      # Les tags des filtres actifs disent ce qui restreint la liste : le panneau, refermé, ne se rouvre
      # ni après l'envoi ni d'un état à l'autre.
      it "keeps the filter panel folded once a filter is applied" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers", params: {flux: "CERTDC"}

        expect(Capybara.string(response.body))
          .to have_css("section.fr-accordion button[aria-controls='delivery-filters'][aria-expanded='false']")
        expect(Capybara.string(response.body)).to have_no_css("#delivery-filters.fr-collapse--expanded")
      end

      # L'amont refuserait la période sous un motif générique, et la page perdait le formulaire qui
      # permet de la corriger.
      it "shows the filters open with the period error, and no list, when the end precedes the start" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers", params: {du: "2026-06-10", au: "2026-06-01"}

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_css("section.fr-accordion button[aria-controls='delivery-filters'][aria-expanded='true']")
        expect(page).to have_css("#delivery-period.fr-fieldset--error .fr-message--error",
          text: "La date de fin doit être égale ou postérieure à la date de début.")
        expect(page).to have_field("À partir du", with: "2026-06-10")
        expect(page).to have_field("Jusqu'au", with: "2026-06-01")
        expect(page).to have_text("Corrigez la période de transmission pour afficher les télédossiers.")
        expect(page).to have_no_css("table")
        expect(page).to have_no_css(".fr-alert--error")
        # La page garde sa mise en page : le menu des états, sans compteurs, que seul l'amont donne, et
        # dont chaque lien garde la période à corriger. Le message tient la place de la liste.
        menu = page.find("nav.fr-sidemenu")
        expect(menu.all("a.fr-sidemenu__link").map { it.text.strip })
          .to eq(["Nouveau", "Reçu", "En cours", "En attente de compléments", "Traité", "Refusé", "Clos"])
        expect(menu).to have_css("a[aria-current='page']", exact_text: "Nouveau")
        expect(menu).to have_css("a[href*='statut=done'][href*='du=2026-06-10'][href*='au=2026-06-01']", exact_text: "Traité")
        expect(page.find(".fr-col-md-8")).to have_css("p.fr-text--lead", text: "Corrigez la période de transmission")
        # Annoncé dès le titre, que le lecteur d'écran lit au chargement.
        expect(page).to have_title("Erreur - Mes télédossiers - HubEE", exact: true)
      end

      # La matrice rôle × habilitation : le formulaire réaffiché propose les flux du périmètre de chacun.
      it "offers a habilitated local administrator only their data streams with the period error" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers", params: {du: "2026-06-10", au: "2026-06-01"}

        page = Capybara.string(response.body)
        expect(page).to have_css("#delivery-period.fr-fieldset--error")
        expect(page.all("input[name='flux[]']").map { it[:value] }).to eq(["CERTDC"])
      end

      it "offers a local administrator without habilitation every portal data stream with the period error" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers", params: {du: "2026-06-10", au: "2026-06-01"}

        page = Capybara.string(response.body)
        expect(page).to have_css("#delivery-period.fr-fieldset--error")
        expect(page.all("input[name='flux[]']").map { it[:value] }).to eq(["AEC", "CERTDC"])
      end

      it "offers a habilitated member only their data streams with the period error" do
        sign_in_member(data_stream_codes: ["AEC"])
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers", params: {du: "2026-06-10", au: "2026-06-01"}

        page = Capybara.string(response.body)
        expect(page).to have_css("#delivery-period.fr-fieldset--error")
        expect(page.all("input[name='flux[]']").map { it[:value] }).to eq(["AEC"])
      end

      # Au-delà de 128 caractères, la date fait lever Date.iso8601 autrement : l'amont la refuse comme une
      # autre, sans erreur serveur.
      it "leaves an overlong date to the upstream, whose refusal is shown" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          .and_raise(Portail::HubAPI::InvalidRequest, "transmitted_from is invalid")

        get "/teledossiers", params: {du: "2" * 129, au: "2026-06-01"}

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_css(".fr-alert--error", text: "L'état, le filtre ou la page demandés n'existent pas.")
      end

      # Une date illisible reste l'affaire de l'amont, qui la refuse : ce n'est pas une période inversée.
      it "leaves an unreadable date to the upstream, whose refusal is shown" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          .and_raise(Portail::HubAPI::InvalidRequest, "transmitted_from is invalid")

        get "/teledossiers", params: {du: "abc", au: "2026-06-01"}

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_css(".fr-alert--error", text: "L'état, le filtre ou la page demandés n'existent pas.")
      end

      # Les bornes croisées sont posées par le navigateur seul (period_controller.js) : rendues ici, elles
      # empêcheraient, sans JavaScript, de déplacer une date au-delà de l'autre en un envoi. Le serveur
      # refuse la période inversée de toute façon.
      it "bounds both dates by today alone, leaving the cross bounds to the browser" do
        travel_to Time.zone.local(2026, 9, 8, 12)
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers", params: {du: "2026-06-01", au: "2026-06-10"}

        page = Capybara.string(response.body)
        expect(page).to have_css("input[name='du'][max='2026-09-08']:not([min])", visible: :all)
        expect(page).to have_css("input[name='au'][max='2026-09-08']:not([min])", visible: :all)
        expect(page).to have_css("fieldset#delivery-period[data-controller='period'][data-period-today-value='2026-09-08']", visible: :all)
      end

      it "explains above the list that only the portal deliveries of active subscriptions are listed" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          .and_return(upstream_list(deliveries: [build(:portail_delivery_summary)]))

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_css("h1 + p.fr-message.fr-message--info",
          exact_text: "Seuls les télédossiers des abonnements actifs reçus par le portail s'affichent ici. " \
            "Ceux des abonnements reçus par l'API sont traités dans le logiciel métier de votre structure.")
        expect(page).to have_css(".fr-message--info ~ .fr-grid-row .delivery-list")
      end

      # Le formulaire reste sur la liste vide : c'est lui qui permet de lever le filtre.
      it "keeps the filter form and says so when nothing matches the filters" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers", params: {du: "2026-08-01"}

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("Aucun télédossier ne correspond à vos critères")
        expect(Capybara.string(response.body)).to have_button("Filtrer")
      end

      it "filters on several data streams at once" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC", "DEMO"])
        stub_organisation_subscriptions({"CERTDC" => nil, "AEC" => nil, "DEMO" => nil})
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          # Le hash complet est éprouvé dans le spec de l'étape FetchList.
          .with(hash_including(data_stream_codes: ["AEC", "DEMO"]))
          .and_return(upstream_list)

        get "/teledossiers", params: {flux: ["AEC", "DEMO"]}

        expect(response).to have_http_status(:success)
      end

      # Le flux choisi remplace le périmètre, jamais ne l'élargit.
      it "shows the refusal for a data stream outside the habilitations, without calling the upstream" do
        sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers", params: {flux: "AEC"}

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")
      end

      # Rien n'est bouchonné en deçà de la frontière : c'est le vrai refus de la date qui se produit.
      it "shows the refusal for an unreadable date" do
        sign_in_member
        use_hub_api_fake_client

        get "/teledossiers", params: {du: "31/08/2026"}

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")
      end

      # Sans habilitation nommée, les flux proposés sont ceux des abonnements de l'organisation en
      # lecture via le portail, lus en amont ; le client bouchonné les sert comme l'API.
      it "offers an unrestricted local administrator the data streams its organisation reads through the portal" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_call_original
        client = use_hub_api_fake_client
        client.add_subscription(build_v2_subscription(organization: upstream_recipient,
          data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"))
        client.add_subscription(build_v2_subscription(id: "sub-2", organization: upstream_recipient,
          data_stream_code: "AEC", data_stream_name: "Actes d'état civil"))
        # Un abonnement par l'API : l'amont ne sert pas ses dossiers, le flux n'est pas proposé.
        client.add_subscription(build_v2_subscription(id: "sub-3", organization: upstream_recipient,
          data_stream_code: "DEMO_API", data_stream_name: "Démonstration par l'API", access_mode: :api))
        # Une autre organisation du même SIRET : ses flux ne sont pas proposés.
        client.add_subscription(build_v2_subscription(id: "sub-4",
          organization: build_v2_recipient(siret: ProConnectTestHelper::TEST_SIRET, code_insee: "00002"),
          data_stream_code: "DEMO_AUTRE", data_stream_name: "Démonstration d'une autre organisation"))

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        form = Capybara.string(response.body).find("form[action='/teledossiers'][method='get']")
        expect(form).to have_unchecked_field("Actes d'état civil", exact: true)
        expect(form).to have_unchecked_field("Certificat de décès électronique", exact: true)
        expect(form).to have_no_field("Démonstration par l'API")
        expect(form).to have_no_field("Démonstration d'une autre organisation")
      end

      it "renders the page with an alert when the organisation subscriptions cannot be read" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_raise(Portail::HubAPI::Unavailable)
        expect(Portail::HubAPI::Deliveries).not_to receive(:list)

        get "/teledossiers"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
      end
    end

    context "search by number" do
      it "searches on the number as a fragment, alongside the filters and the sort" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list)
          # Le hash complet est éprouvé dans le spec de l'étape FetchList.
          .with(hash_including(number: "ID22026", data_stream_codes: ["AEC"], direction: "asc"))
          .and_return(upstream_list)

        get "/teledossiers", params: {numero: "ID22026", flux: "AEC", ordre: "asc"}

        expect(response).to have_http_status(:success)
      end

      # Le premier filtre du panneau : son titre dit qu'il ne cherche que le numéro.
      it "renders the number field first in the filter panel, announcing the number alone, with the sought number kept" do
        sign_in_member(data_stream_codes: ["CERTDC", "AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers", params: {statut: "done", numero: "ID22026", flux: "AEC", ordre: "asc"}

        expect(response).to have_http_status(:success)
        form = Capybara.string(response.body).find("form[action='/teledossiers'][method='get']")
        # Un champ seul : un libellé avec sa description, pas une légende.
        expect(form.first("fieldset, .fr-input-group")).to have_field("Numéro de télédossier", type: "search", with: "ID22026")
        expect(form).to have_css(".fr-input-group label .fr-hint-text", text: "Complet ou partiel")
        # La longueur d'un numéro complet : l'amont refuse au-delà, le navigateur arrête avant.
        expect(form).to have_css("input[type='search'][maxlength='30']")
        expect(form).to have_checked_field("AEC")
        expect(form).to have_field("statut", type: "hidden", with: "done")
        expect(form).to have_field("ordre", type: "hidden", with: "asc")
        expect(form).to have_no_field("numero", type: "hidden")

        # Le numéro est rappelé en tag, retirable seul ; « Tout effacer » le lève aussi.
        tags = Capybara.string(response.body).find("ul.fr-tags-group")
        expect(tags).to have_link("Numéro contenant « ID22026 »", href: "/teledossiers?flux%5B%5D=AEC&ordre=asc&statut=done")
        expect(tags).to have_link("AEC", href: "/teledossiers?numero=ID22026&ordre=asc&statut=done")
        expect(Capybara.string(response.body))
          .to have_link("Tout effacer", href: "/teledossiers?ordre=asc&statut=done")
      end

      it "keeps the filter form and says so when nothing matches the number" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(upstream_list)

        get "/teledossiers", params: {numero: "ID22026"}

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_text("Aucun télédossier ne correspond à vos critères")
        expect(page).to have_field("Numéro de télédossier", with: "ID22026")
        expect(page).to have_link("Numéro contenant « ID22026 »", href: "/teledossiers?statut=transmitted")
      end

      it "carries the number through the state menu, the sort headers and the pagination" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(
          upstream_list(deliveries: [build(:portail_delivery_summary)],
            counts_by_state: {"transmitted" => 1, "done" => 2},
            pagination: build(:portail_pagination, current_page: 1, total_pages: 2))
        )

        get "/teledossiers", params: {numero: "ID22026"}

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_link("Traité 2", href: "/teledossiers?numero=ID22026&statut=done")
        expect(page).to have_link("Mise à jour le", href: "/teledossiers?numero=ID22026&statut=transmitted&tri=updated_at")
        expect(page).to have_link("Page suivante", href: "/teledossiers?numero=ID22026&page=2&statut=transmitted")
      end

      # Rien n'est bouchonné en deçà de la frontière : le filtre de flux écarte le numéro, et la
      # réponse ne distingue pas « inexistant » de « hors périmètre ».
      {
        "a member" => :sign_in_member,
        "a local administrator with named habilitations" => :sign_in_local_administrator
      }.each do |role, sign_in|
        it "finds nothing, without telling more, when #{role} seeks a number outside the habilitations" do
          send(sign_in, data_stream_codes: ["CERTDC"])
          client = use_hub_api_fake_client
          client.add_case(build_v2_delivery(number: "DGS-AEC-0000000000002-01", state: :transmitted,
            data_stream_code: "AEC", recipient: upstream_recipient))

          get "/teledossiers", params: {numero: "0000000000002"}

          expect(response).to have_http_status(:success)
          expect(Capybara.string(response.body)).to have_text("Aucun télédossier ne correspond à vos critères")
          expect(Capybara.string(response.body)).to have_no_text("DGS-AEC-0000000000002-01")
        end
      end

      # Rien n'est bouchonné en deçà de la frontière : le refus de la gem arrive avant tout appel.
      it "shows the refusal for a number longer than a complete one, without calling the upstream" do
        sign_in_member
        client = use_hub_api_fake_client

        get "/teledossiers", params: {numero: "DGS-CERTDC-0000000000001-01-XXX"}

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("L'état, le filtre ou la page demandés n'existent pas")
        expect(client.requests).to be_empty
      end

      it "finds a number on any data stream the organisation reads for an unrestricted local administrator" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Subscriptions).to receive(:list).and_call_original
        client = use_hub_api_fake_client
        client.add_subscription(build_v2_subscription(organization: upstream_recipient,
          data_stream_code: "AEC", data_stream_name: "Actes d'état civil"))
        client.add_case(build_v2_delivery(number: "DGS-AEC-0000000000002-01", state: :transmitted,
          data_stream_code: "AEC", recipient: upstream_recipient))

        get "/teledossiers", params: {numero: "0000000000002"}

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_link("DGS-AEC-0000000000002-01")
      end
    end
  end

  describe "GET /teledossiers/:id" do
    let(:delivery_id) { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }

    it "redirects a signed-out visitor to the home page" do
      get "/teledossiers/#{delivery_id}"

      expect(response).to redirect_to(root_path)
    end

    # Rien n'est bouchonné en deçà de la frontière, et l'amont sert ses champs bancals : une
    # transition à une seule extrémité, un event sans date, une pièce sans taille, pas de
    # demandeur. Chacun a son repli, aucun ne fait tomber la page.
    it "renders a delivery the upstream serves, awkward fields included" do
      sign_in_member
      use_hub_api_fake_client.add_case(build_v2_delivery(
        recipient: upstream_recipient,
        data_package: build_v2_data_package(applicant: nil,
          attachments: [build_v2_attachment(byte_size: nil)]),
        events: [
          build_v2_event(metadata: {to_state: :done}),
          build_v2_event(id: "e2222222-2222-2222-2222-222222222222", created_at: nil)
        ]
      ))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_text("George DUBOIS a passé le télédossier à l'état Traité")
      expect(page).to have_text("Sans date")
      expect(Nokogiri::HTML(response.body)
        .xpath("//dt[normalize-space()='Demandeur']/following-sibling::dd[1]").text.strip).to eq("Non communiqué")
      expect(Nokogiri::HTML(response.body)
        .css("table tbody tr td:nth-child(3)").map { |cell| cell.text.strip }).to eq(["—"])
    end

    # Le type de la récupération de toutes les pièces doit traverser la frontière jusqu'à
    # l'historique affiché.
    it "tells an all-attachments download in the history" do
      sign_in_member
      use_hub_api_fake_client.add_case(build_v2_delivery(
        recipient: upstream_recipient,
        events: [build_v2_event(event_type: :"attachment.all_downloaded")]
      ))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("George DUBOIS a téléchargé l'archive des pièces")
    end

    it "shows the delivery metadata, applicant included" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("DGS-CERTDC-0000000000001-01")
      expect(Capybara.string(response.body)).to have_text("George DUBOIS")
    end

    # Nokogiri : le contenu exact de la cellule, sans ligne vide quand une valeur manque.
    {
      "the name then the email" => {
        applicant: {}, main: "George DUBOIS", secondary: ["g.dubois@example.com"]
      },
      "the name alone" => {applicant: {email: nil}, main: "George DUBOIS", secondary: []},
      "the email alone, as the main value" => {
        applicant: {first_name: nil, last_name: nil}, main: "g.dubois@example.com", secondary: []
      },
      "that nothing was provided" => {
        applicant: {first_name: nil, last_name: nil, email: nil}, main: "Non communiqué", secondary: []
      }
    }.each do |shown, setup|
      it "shows #{shown} on the applicant line" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, applicant: build(:portail_applicant, **setup[:applicant])))

        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:success)
        value = Nokogiri::HTML(response.body)
          .at_xpath("//dt[normalize-space()='Demandeur']/following-sibling::dd[1]")
        expect(value["class"]).to eq("fr-text--bold")
        expect(value.xpath("text()").text.strip).to eq(setup[:main])
        expect(value.elements.map(&:text)).to eq(setup[:secondary])
        expect(value.css("p.fr-text--regular").map(&:text)).to eq(setup[:secondary])
        expect(value.css("a")).to be_empty
      end
    end

    it "inventories the pieces that came with the deposit" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, attachments: [build(:portail_attachment,
          filename: "certificat.pdf", byte_size: 2048, state: "rejected")])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      expect(Capybara.string(response.body)).to have_text("certificat.pdf")
      expect(Capybara.string(response.body)).to have_text("2 ko")
      expect(Capybara.string(response.body)).to have_css("p.fr-badge", text: "Rejetée")
    end

    # Seule une pièce reçue du dépôt se télécharge : les autres états restent listés sans lien,
    # et les pièces d'un événement n'ont pas d'adresse. Un lien ordinaire, hors Turbo, sans
    # attribut `download` : c'est `Content-Disposition` qui remet le fichier, et une page d'erreur
    # doit pouvoir s'afficher plutôt que de finir en fichier HTML. Le lien est l'affordance :
    # pas d'étiquette à côté.
    # Une anomalie de données amont, que l'agent ne doit pas lire comme une ligne vide : le même
    # repli que le fichier remis et que la trace écrite à l'historique.
    it "names a piece the partner did not name after the shared fallback" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, attachments: [build(:portail_attachment, filename: "")])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      page = Capybara.string(response.body)
      expect(page).to have_css("td", text: "piece")
      expect(page).to have_link(exact_text: "Télécharger, piece")
    end

    it "offers a download on received deposit pieces, and not on pending ones" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery,
          attachments: [
            build(:portail_attachment, id: "a1111111-1111-1111-1111-111111111111", filename: "recue.pdf"),
            build(:portail_attachment, id: "a2222222-2222-2222-2222-222222222222", filename: "attendue.pdf", state: "pending")
          ])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_link("Télécharger",
        href: "/teledossiers/#{delivery_id}/pieces/a1111111-1111-1111-1111-111111111111", count: 1)
      expect(page).to have_css("a[href$='/pieces/a1111111-1111-1111-1111-111111111111'][data-turbo='false']")
      expect(page).to have_no_css("a[download]")
      # RGAA : des liens de même intitulé vers des cibles différentes se distinguent par leur nom accessible.
      expect(page).to have_link(exact_text: "Télécharger, recue.pdf",
        href: "/teledossiers/#{delivery_id}/pieces/a1111111-1111-1111-1111-111111111111")
      expect(page.find("tr", text: "recue.pdf")).to have_no_css("p.fr-badge")
      expect(page).to have_text("attendue.pdf")
      expect(page).to have_no_link(href: %r{/pieces/a2222222})
    end

    # Mêmes largeurs pour chaque inventaire : les tableaux du dépôt et des pièces ajoutées se
    # suivent, leurs colonnes s'alignent d'un tableau à l'autre.
    it "gives every inventory the same columns" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery,
          attachments: [build(:portail_attachment, filename: "recue.pdf")],
          events: [build(:portail_event, event_type: "attachment.created",
            attachments: [build(:portail_attachment, id: "a2222222-2222-2222-2222-222222222222", filename: "ajoutee.pdf")])])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      tables = Capybara.string(response.body).all(".fr-table.delivery-attachments table")
      expect(tables.size).to eq(2)
      tables.each do |table|
        expect(table.all("colgroup col").map { |col| col[:class] }).to eq(%w[
          delivery-attachments__filename delivery-attachments__kind delivery-attachments__size delivery-attachments__access
        ])
      end
      # Un nom de fichier long passe à la ligne plutôt que d'élargir sa colonne.
      expect(tables.first).to have_css("tbody td:first-child.fr-cell--multiline", text: "recue.pdf")
    end

    # Le total compte les pièces du dépôt et les pièces ajoutées ; celle qui manque se lit dans
    # les tableaux.
    it "offers the archive of the received pieces, deposited and added, out of all of them" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery,
          attachments: [
            build(:portail_attachment, id: "a1111111-1111-1111-1111-111111111111", filename: "recue.pdf"),
            build(:portail_attachment, id: "a2222222-2222-2222-2222-222222222222", filename: "attendue.pdf", state: "pending"),
            build(:portail_attachment, id: "a3333333-3333-3333-3333-333333333333", filename: "flux.xml")
          ],
          events: [build(:portail_event, event_type: "attachment.created", metadata: {},
            attachments: [build(:portail_attachment, id: "b1111111-1111-1111-1111-111111111111", filename: "complement.pdf")])])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      section = Capybara.string(response.body).find("section", text: "Pièces du télédossier")
      # Le lien partage la ligne du titre, et l'aide le suit dans sa colonne, hors du lien.
      heading_row = section.find("h2", text: "Pièces du télédossier").ancestor(".fr-grid-row")
      expect(heading_row).to have_link(exact_text: "Télécharger 3 pièces reçues sur 4 (ZIP)",
        href: "/teledossiers/#{delivery_id}/archive")
      expect(heading_row).to have_css("a[href$='/archive'][data-turbo='false'][aria-describedby='delivery-archive-hint']")
      expect(heading_row).to have_no_css("a[href$='/archive'] .fr-link__detail")
      expect(heading_row).to have_css(".delivery-attachments__archive > a[href$='/archive'] + p#delivery-archive-hint",
        text: "Sans les pièces non reçues")
      expect(heading_row).to have_no_css("a #delivery-archive-hint")
      expect(section.find("tr", text: "attendue.pdf")).to have_css("p.fr-badge", text: "En attente")
    end

    it "offers no archive when no piece is received" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, attachments: [build(:portail_attachment, state: "pending")])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      page = Capybara.string(response.body)
      expect(page).to have_css("p.fr-badge", text: "En attente")
      expect(page).to have_no_css("a[href$='/archive']")
      expect(page).to have_no_text("ZIP")
    end

    # La colonne « État » a disparu : c'est la dernière colonne qui dit pourquoi une pièce du
    # dépôt ne se télécharge pas, par le badge de son état à la place du lien.
    it "explains why a deposit piece cannot be downloaded in place of the link" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, attachments: [
          build(:portail_attachment, id: "a3333333-3333-3333-3333-333333333333",
            filename: "corrompue.pdf", state: "corrupted")
        ])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      # Nokogiri : c'est l'ordre des colonnes, donc une position, qu'on vérifie.
      headers = Nokogiri::HTML(response.body).css("table thead th").map { |th| th.text.strip }
      expect(headers).to eq(["Nom du fichier", "Type de pièce", "Taille", "Téléchargement"])
      row = page.find("tr", text: "corrompue.pdf")
      expect(row).to have_css("td:last-child p.fr-badge.fr-badge--sm.fr-badge--error", text: "Corrompue")
      expect(row).to have_no_link("Télécharger")
      expect(row).to have_no_css("a[href$='/pieces/a3333333-3333-3333-3333-333333333333']")
    end

    # Le même rendu et la même adresse que le dépôt : nom, format et poids en colonnes, un nom
    # accessible propre à chaque pièce. Une pièce non reçue garde son état à la place du lien.
    it "offers a download on the received pieces of each event only, rendered as the deposit ones" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, attachments: [],
          events: [build(:portail_event, id: "e2222222-2222-2222-2222-222222222222", event_type: "attachment.created",
            metadata: {}, attachments: [
              build(:portail_attachment, id: "b1111111-1111-1111-1111-111111111111", filename: "complement.pdf",
                byte_size: 2048),
              build(:portail_attachment, id: "b2222222-2222-2222-2222-222222222222", filename: "attendu.pdf",
                state: "pending")
            ])])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      table = Capybara.string(response.body).find("table", text: "complement.pdf")
      expect(table).to have_css("thead th", text: "Téléchargement")
      received = table.find("tr", text: "complement.pdf")
      expect(received).to have_css("td", text: "2 ko")
      expect(received).to have_css("td", text: "VA_CertificatdeDeces")
      expect(received).to have_link(exact_text: "Télécharger, complement.pdf",
        href: "/teledossiers/#{delivery_id}/pieces/b1111111-1111-1111-1111-111111111111")
      expect(received).to have_css("td:last-child a.fr-link.fr-link--download[data-turbo='false']")
      expect(received).to have_no_css("a[download]")
      pending_row = table.find("tr", text: "attendu.pdf")
      expect(pending_row).to have_css("td:last-child p.fr-badge.fr-badge--sm", text: "En attente")
      expect(pending_row).to have_no_link
    end

    it "keeps the pieces added later under their own subheading, with their provenance" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery,
          attachments: [build(:portail_attachment, filename: "depot.pdf")],
          events: [build(:portail_event, event_type: "attachment.created",
            author: "Camille MARTIN", metadata: {},
            attachments: [build(:portail_attachment, id: "b2", filename: "complement.pdf")])])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      section = page.find("section", text: "Pièces du télédossier")
      expect(section).to have_css("h2", text: "Pièces du télédossier")
      expect(section).to have_text("depot.pdf")
      expect(section).to have_css("h3", text: "Pièces ajoutées ensuite")
      expect(section).to have_text("complement.pdf")
      expect(section).to have_text("Camille MARTIN")
      expect(page).to have_no_css("h2", text: "Pièces ajoutées ensuite")
    end

    # RGAA : chaque tableau porte un titre, et celui d'un inventaire d'event dit sa provenance.
    it "titles each attachments table for assistive technologies" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery,
          attachments: [build(:portail_attachment)],
          events: [build(:portail_event, event_type: "attachment.created", metadata: {},
            created_at: Time.zone.local(2026, 1, 10, 16, 16),
            attachments: [build(:portail_attachment, id: "b2")])])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      captions = Nokogiri::HTML(response.body).css("table caption").map { |c| c.text.strip }
      expect(captions).to contain_exactly(
        "Pièces du dépôt", "Pièces ajoutées ensuite (Samedi 10/01 - 16:16)"
      )
      # L'heure porte déjà un tiret : la date et l'auteur se séparent autrement.
      expect(Capybara.string(response.body)).to have_text("Samedi 10/01 - 16:16, par George DUBOIS")
    end

    it "names an unknown author in the middle of the line" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery,
          events: [build(:portail_event, event_type: "attachment.created", metadata: {}, author: nil,
            created_at: Time.zone.local(2026, 1, 10, 16, 16),
            attachments: [build(:portail_attachment, id: "b2")])])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("Samedi 10/01 - 16:16, par un auteur inconnu")
    end

    it "says so plainly when nothing was attached at all" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [], events: []))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_text("Aucune pièce n'accompagnait le dépôt.")
      expect(page).to have_text("Aucune pièce n'a été ajoutée depuis le dépôt.")
      expect(page).to have_text("Aucun événement enregistré pour ce télédossier.")
    end

    it "renders the history with both ends of each state change and the message sent with it" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, events: [build(:portail_event,
          event_type: "delivery.state_changed", content: "Dossier pris en charge",
          metadata: {from_state: "transmitted", to_state: "acknowledged"})])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_text("George DUBOIS a passé le télédossier de Nouveau à Reçu")
      # Un point plein dans la frise : le changement d'état se repère d'abord.
      expect(page).to have_css("li.delivery-timeline__entry--state", text: "a passé le télédossier")
      expect(page).to have_css(".fr-highlight", text: "Message à la personne concernée")
      expect(page).to have_css(".fr-highlight .delivery-timeline__message", exact_text: "Dossier pris en charge")
    end

    # Le texte d'une trace est le nom du fichier : il entre dans la phrase, pas dans un message.
    it "names the downloaded file in the sentence rather than as a message" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, events: [build(:portail_event,
          event_type: "attachment.downloaded", content: "certificat.pdf", metadata: {})])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      page = Capybara.string(response.body)
      expect(page).to have_css("li.delivery-timeline__entry", text: "George DUBOIS a téléchargé « certificat.pdf »")
      expect(page).to have_no_css(".delivery-timeline__message")
      expect(page).to have_no_css(".fr-highlight")
    end

    # Un même événement peut changer l'état, adresser un message, joindre une pièce et commenter
    # pour les SI : chaque contenu s'affiche sous son intitulé, rien n'est tu.
    it "shows everything an event carries, each under its own heading" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, attachments: [], events: [build(:portail_event,
          event_type: "delivery.state_changed", content: "Merci de compléter le dossier",
          si_comment: "Relance J+8", metadata: {from_state: "in_progress", to_state: "awaiting_attachments"},
          attachments: [
            build(:portail_attachment, id: "b1111111-1111-1111-1111-111111111111", filename: "courrier.pdf"),
            build(:portail_attachment, id: "b2222222-2222-2222-2222-222222222222", filename: "annexe.pdf", state: "pending")
          ])])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      entry = Capybara.string(response.body).find("li.delivery-timeline__entry")
      expect(entry).to have_text("George DUBOIS a passé le télédossier de En cours à En attente de compléments")
      expect(entry).to have_css(".fr-highlight .delivery-timeline__message", exact_text: "Merci de compléter le dossier")
      expect(entry).to have_text("Pièces jointes")
      expect(entry).to have_link(exact_text: "Télécharger, courrier.pdf",
        href: "/teledossiers/#{delivery_id}/pieces/b1111111-1111-1111-1111-111111111111")
      expect(entry.find("li", text: "annexe.pdf")).to have_css(".fr-badge", text: "En attente")
      expect(entry).to have_text("Commentaire à destination des SI : Relance J+8")
    end

    # Le DSFR numérote les listes ordonnées : la frise n'en veut pas, ses lignes sont datées.
    it "renders the timeline without the list numbering of the DSFR" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_css("ol.fr-raw-list.delivery-timeline li.delivery-timeline__entry")
    end

    # Le texte vient de l'agent ou de l'amont : il se relit tel quel, retours à la ligne compris,
    # jamais interprété.
    it "keeps the line breaks of a message and shows its markup as text" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, events: [build(:portail_event, content: "Pièce illisible.\n<b>Merci</b>")])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      message = Nokogiri::HTML(response.body).at_css(".delivery-timeline__message")
      expect(message.inner_html).to eq("Pièce illisible.\n&lt;b&gt;Merci&lt;/b&gt;")
    end

    it "opens a group per month in the history" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, events: [
          build(:portail_event, id: "jan", created_at: Time.zone.local(2026, 1, 10, 16, 16)),
          build(:portail_event, id: "feb", created_at: Time.zone.local(2026, 2, 3, 9, 0))
        ])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      # Le mois est un sous-titre, pas une pastille qui se lirait comme un bouton.
      months = Nokogiri::HTML(response.body).css("h3.delivery-timeline__month").map { |m| m.text.strip }
      expect(months).to eq(["Février 2026", "Janvier 2026"])
      expect(Capybara.string(response.body)).to have_text("Samedi 10/01 - 16:16")
    end

    it "highlights a message sent to the person concerned like the text of a state change" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, events: [build(:portail_event,
          event_type: "message.created", content: "Merci de compléter", metadata: {internal: false})])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      page = Capybara.string(response.body)
      expect(page).to have_css(".fr-highlight", text: "Message à la personne concernée")
      expect(page).to have_css(".fr-highlight .delivery-timeline__message", exact_text: "Merci de compléter")
    end

    it "keeps an internal comment out of the highlight" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, events: [build(:portail_event,
          event_type: "message.created", content: "Pièce B illisible", metadata: {internal: true})])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      page = Capybara.string(response.body)
      expect(page).to have_css(".delivery-timeline__message", exact_text: "Pièce B illisible")
      expect(page).to have_no_css(".fr-highlight")
    end

    # Le garde-fou de la décision d'afficher `si_comment` : si elle s'inverse, c'est lui qui tombe.
    it "shows the SI comment, as decided, and labels it for what it is" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
        build(:portail_delivery, events: [build(:portail_event,
          si_comment: "retry #2 après timeout passerelle")])
      )

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_text("Commentaire à destination des SI : retry #2 après timeout passerelle")
    end

    it "situates the delivery with a breadcrumb and states it at a glance" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, state: "done"))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      page = Capybara.string(response.body)
      expect(page).to have_css("nav.fr-breadcrumb a[aria-current='page']",
        text: "DGS-CERTDC-0000000000001-01")
      # L'état ouvre le récapitulatif. Un télédossier traité n'a plus d'état à proposer : pas de
      # bloc d'actions vide.
      expect(page).to have_css("dl.delivery-summary > div:first-child p.fr-badge.fr-badge--success", text: "Traité")
      expect(page).to have_no_css("section#instruction")
    end

    # L'agent sait depuis quand le télédossier est dans son état, et qui l'y a mis.
    it "tells since when the delivery is in its state, and who put it there" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery, state: "in_progress",
        events: [
          build(:portail_event, id: "older", author: "George DUBOIS", created_at: Time.zone.local(2026, 8, 20, 14, 30),
            metadata: {from_state: "transmitted", to_state: "acknowledged"}),
          build(:portail_event, id: "latest", author: "Camille ROUX", created_at: Time.zone.local(2026, 9, 1, 9, 5),
            metadata: {from_state: "acknowledged", to_state: "in_progress"}),
          build(:portail_event, id: "after", event_type: "message.created", created_at: Time.zone.local(2026, 9, 2, 10, 0),
            metadata: {internal: true})
        ]))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body).find("dl.delivery-summary > div:first-child dd").text.squish)
        .to eq("En cours depuis le mardi 01 septembre 2026 09h05, par Camille ROUX")
    end

    # Sans l'enveloppe, dt et dd deviennent deux cellules indépendantes et le libellé se
    # décroche de sa valeur : un défaut que seul l'œil attrape.
    it "pairs every summary label with its own value" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      cells = Nokogiri::HTML(response.body).css("dl.delivery-summary > div")
      expect(cells.map { |cell| cell.css("dt").text.strip })
        .to eq(["État", "Flux", "Demandeur", "Transmis le", "Mise à jour le"])
      expect(cells.map { |cell| cell.css("dd").count }).to all(eq(1))
    end

    # Le quoi et le qui en gras, les dates en gris : tout au même niveau ne mettrait rien en avant.
    it "ranks the summary instead of flattening it" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      summary = Nokogiri::HTML(response.body).at_css("dl.delivery-summary")
      emphasised = summary.css("dd.fr-text--bold").map { |value| value.xpath("text()").text.strip }
      muted = summary.css("dd.fr-text-mention--grey").count

      expect(emphasised).to eq(["Certificat de décès électronique – CERTDC", "George DUBOIS"])
      expect(muted).to eq(2)
    end

    # Une seule largeur : les colonnes s'alignent d'une ligne à l'autre. La hiérarchie entre ce
    # qu'on vient chercher et ce qui le situe est portée par la couleur, pas par la largeur.
    it "lines the summary cells up instead of ranking them by width" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)

      cells = Nokogiri::HTML(response.body).css("dl.delivery-summary > div").map { |c| c["class"] }
      expect(cells).to all(include("fr-col-12", "fr-col-sm-6", "fr-col-md-4"))
      expect(cells.size).to eq(5)
    end

    it "renders a not found page when the delivery does not exist" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::NotFound)

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
    end

    # Une panne au détail est un incident, signalé à la frontière. Sans le télédossier, le portail
    # n'a rien à montrer : une page d'erreur, pas une redirection dont le message s'évapore.
    it "renders a service unavailable page when the upstream is failing" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::Unavailable)

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:service_unavailable)
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
      expect(Capybara.string(response.body)).to have_link("Retour à l'accueil", href: root_path)
    end

    # Le contrôleur puis la vue interrogent la policy : le cache de la frontière sert la même
    # lecture, une seule part à l'amont.
    it "reads the organisation subscriptions once from the upstream, however often the page asks" do
      sign_in_member
      expect(Portail::HubAPI::Subscriptions).to receive(:list).once.and_return(build(:portail_subscription_list))
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_text("DGS-CERTDC-0000000000001-01")
    end

    # Le mode d'accès du flux inconnu, le télédossier ne s'ouvre pas : une panne, pas un refus.
    it "renders a service unavailable page when the organisation subscriptions could not be read" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Subscriptions).to receive(:fetch).and_return(nil)

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:service_unavailable)
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
      expect(Capybara.string(response.body)).to have_no_text("DGS-CERTDC-0000000000001-01")
    end

    # L'identifiant vient de l'URL et finit au journal, en champ : le formateur logfmt cite les
    # valeurs, un retour à la ligne n'y forge aucune ligne.
    it "logs the unknown identifier as a field" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::NotFound)

      events = capture_semantic_logger_events { get "/teledossiers/evil%0Aforged" }

      expect(events).to include(be_a_semantic_logger_event(
        level: :info, message: "Télédossier introuvable en amont", payload_includes: {id: "evil\nforged"}
      ))
    end

    # Les deux exemples suivants forment une paire : bien formé mais inconnu, puis mal formé. Rien
    # n'est bouchonné en deçà de la frontière, ce sont les vrais refus de la gem, et ils
    # s'assertent à l'identique : la réponse ne doit rien apprendre sur ce que l'identifiant
    # désigne, et un robot qui balaie des URL ne réveille personne.
    it "renders the same not found page for a well-formed identifier the upstream does not serve" do
      sign_in_member
      use_hub_api_fake_client
      expect(Rails.error).not_to receive(:report)

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
    end

    it "renders the same not found page for a malformed identifier, without reporting" do
      sign_in_member
      use_hub_api_fake_client
      expect(Rails.error).not_to receive(:report)

      get "/teledossiers/pas-un-identifiant"

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
    end

    # La matrice rôle × habilitation côté détail, le trou que ferme la policy : la liste ne
    # montre pas un télédossier hors habilitation, mais son identifiant suffirait à l'ouvrir.
    it "names the data stream on the detail, keeping its code for the support" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body))
        .to have_text("Certificat de décès électronique – CERTDC")
    end

    # « CERTDC » seul serait satisfait par le numéro affiché sur la même page : c'est la valeur
    # exacte de la cellule du flux qu'on veut.
    it "falls back to the code when the data stream has no readable name" do
      sign_in_member
      stub_data_stream(build(:portail_data_stream, name: nil))
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

      get "/teledossiers/#{delivery_id}"

      expect(response).to have_http_status(:success)
      summary = Nokogiri::HTML(response.body).at_css("dl.delivery-summary")
      expect(summary.css("dd").map { |cell| cell.text.strip }).to include("CERTDC")
    end

    # Ce que l'agent peut faire depuis le détail, et ce qu'on ne lui montre pas.
    context "state change" do
      def open_detail(state: "in_progress")
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, :retrieved, state: state))
        get "/teledossiers/#{delivery_id}"
      end

      # Les états cibles nommés, pas des verbes : l'agent doit savoir où le dossier atterrit.
      it "offers the reachable states by name, to a habilitated agent" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        # L'invite n'est pas un choix : cachée et désactivée, elle n'entre pas dans la liste.
        expect(page).to have_select("Nouvel état",
          options: ["En attente de compléments", "Refusé", "Traité"])
        # Sans choix, pas d'envoi : le navigateur bloque avant le serveur.
        expect(page).to have_css("select#etat[required]")
        expect(page).to have_button("Enregistrer")
      end

      it "warns that the move reaches the sender under the agent name" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body))
          .to have_text("L'émetteur du dossier en sera informé et verra votre nom.")
      end

      # Fermer appartient à l'émetteur : le portail ne le propose jamais, depuis aucun état.
      it "never offers to close the delivery" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body))
          .to have_select("Nouvel état", with_options: ["Traité"])
        expect(Capybara.string(response.body))
          .to have_no_select("Nouvel état", with_options: ["Clos"])
      end

      it "hides the complements request when the data stream forbids it" do
        sign_in_member
        stub_data_stream(build(:portail_data_stream, :without_awaiting_attachments))

        open_detail

        expect(response).to have_http_status(:success)
        # Positive : `have_no_select` seul passerait aussi si le formulaire n'existait pas.
        expect(Capybara.string(response.body))
          .to have_select("Nouvel état", options: ["Refusé", "Traité"])
      end

      it "offers no decision on a delivery never retrieved" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, state: "in_progress"))

        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_select("Nouvel état", options: ["En attente de compléments"])
      end

      it "offers nothing on a delivery no move can leave" do
        sign_in_member

        open_detail(state: "done")

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_no_button("Enregistrer")
      end

      it "offers to join a piece when the data stream takes one from the current state" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_field("Pièce jointe (facultatif)", type: "file")
        expect(page).to have_text("Formats acceptés : PDF, PNG. Taille maximale : 10 Mo.")
        expect(page).to have_css("form[action$='/etat'][enctype='multipart/form-data']")
      end

      it "offers no piece when the data stream takes none from the current state" do
        sign_in_member
        stub_data_stream(build(:portail_data_stream, v1: build(:portail_data_stream_v1_rules, :without_attachments)))

        open_detail

        expect(response).to have_http_status(:success)
        # Positive : le formulaire existe, seul le champ fichier manque.
        expect(Capybara.string(response.body)).to have_select("Nouvel état")
        expect(Capybara.string(response.body)).to have_no_field("Pièce jointe (facultatif)")
      end

      it "offers a message to the person concerned when the data stream takes one" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_field("Message à la personne concernée (facultatif)", type: "textarea")
        expect(page).to have_css("textarea[name='message'][maxlength='500']")
        expect(page).to have_text("Transmis à l'émetteur du télédossier. 500 caractères maximum.")
      end

      it "offers no message when the data stream takes none" do
        sign_in_member
        stub_data_stream(build(:portail_data_stream, v1: build(:portail_data_stream_v1_rules, :without_message)))

        open_detail

        expect(response).to have_http_status(:success)
        # Positive : le formulaire existe, seul le champ message manque.
        expect(Capybara.string(response.body)).to have_select("Nouvel état")
        expect(Capybara.string(response.body)).to have_no_field("Message à la personne concernée (facultatif)")
      end

      # Dans l'ordre où l'agent décide : l'état, ce qu'il en dit, ce qu'il joint, puis l'envoi.
      it "orders the state, the message, the piece, then the button" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        controls = Nokogiri::HTML(response.body).css("form[action$='/etat'] select, form[action$='/etat'] textarea, " \
          "form[action$='/etat'] input[type='file'], form[action$='/etat'] [type='submit']")
        expect(controls.map { |control| control["name"] || control["type"] }).to eq(%w[etat message piece button])
      end
    end

    # Le raccourci « Nouveau » → « Reçu » : un geste explicite, jamais un effet de l'ouverture.
    context "receipt proposal" do
      # Sans pièce, ni explication de blocage ni proposition d'instruire : l'accusé est seul.
      def open_detail(state: "transmitted")
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, state: state, attachments: []))
        get "/teledossiers/#{delivery_id}"
      end

      it "offers a habilitated member to mark a new delivery as received, writing nothing on opening" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).not_to receive(:change_state)

        open_detail

        expect(response).to have_http_status(:success)
        callout = Capybara.string(response.body).find("#instruction .delivery-instruction__step")
        expect(callout).to have_css("h3", text: "Accuser réception de ce télédossier")
        expect(callout).to have_text("L'émetteur du dossier sera informé que vous l'avez reçu et verra votre nom.")
        expect(callout).to have_css("form[action='/teledossiers/#{delivery_id}/etat'][method='post']")
        expect(callout).to have_field("_method", type: :hidden, with: "patch")
        expect(callout).to have_field("etat", type: :hidden, with: "acknowledged")
        expect(callout).to have_button("Marquer comme reçu")
      end

      # Le dossier situé d'abord, puis ce qu'on peut en faire : l'étape suivante, puis les autres
      # états, en un seul bloc, encore visible sans défiler.
      it "places the proposal in the action block, right after the summary" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        headings = Nokogiri::HTML(response.body).css("main h1, main h2").map { |heading| heading.text.strip }
        expect(headings.first(3)).to eq(["Télédossier DGS-CERTDC-0000000000001-01", "Récapitulatif", "Faire avancer ce télédossier"])
        steps = Nokogiri::HTML(response.body).css("#instruction h3").map { |heading| heading.text.strip }
        expect(steps.first).to eq("Accuser réception de ce télédossier")
        expect(steps.last).to start_with("Changer l'état : ")
      end

      # Le cas courant : une pièce reçue que personne n'a encore téléchargée. L'accusé reste sous le
      # titre, l'explication du blocage plus bas.
      it "offers the receipt above the retrieval explanation on a new delivery nobody has retrieved" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, state: "transmitted"))

        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:success)
        titles = Nokogiri::HTML(response.body).css("#instruction h3").map { |title| title.text.strip }
        expect(titles).to eq(["Accuser réception de ce télédossier", "Téléchargez une pièce pour faire avancer ce télédossier",
          "Changer l'état : Reçu ou En attente de compléments"])
        expect(Capybara.string(response.body)).to have_no_button("Passer en cours")
      end

      # L'étape proposée d'abord ; les autres états restent à un clic, dans un panneau replié dont le
      # titre les nomme tous : rien de ce qu'il contient n'est caché.
      it "keeps the state form behind a folded panel naming every state it offers" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        toggle = page.find("#instruction .fr-accordion button.fr-accordion__btn[aria-expanded='false']")
        expect(toggle.text.squish)
          .to eq("Changer l'état : Reçu, En cours, En attente de compléments, Refusé ou Traité")
        expect(page.find("#instruction .fr-accordion .fr-collapse"))
          .to have_select("Nouvel état", options: ["Reçu", "En cours", "En attente de compléments", "Refusé", "Traité"])
      end

      it "does not offer the receipt on a delivery already past new" do
        sign_in_member

        open_detail(state: "acknowledged")

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_select("Nouvel état", with_options: ["En cours"])
        expect(Capybara.string(response.body)).to have_no_button("Marquer comme reçu")
      end

      # Aucune combinaison ne se déduit d'une autre : un agent qui ne lit pas le dossier ne voit
      # pas davantage la proposition.
      {
        "a habilitated member" => {role: :member, codes: ["CERTDC"], offered: true},
        "a member outside their habilitations" => {role: :member, codes: ["AEC"], offered: false},
        "a local administrator without habilitation" => {role: :local_administrator, codes: [], offered: true},
        "a local administrator habilitated on the data stream" => {role: :local_administrator, codes: ["CERTDC"], offered: true},
        "a local administrator outside their habilitations" => {role: :local_administrator, codes: ["AEC"], offered: false}
      }.each do |agent, setup|
        it "#{setup[:offered] ? "offers" : "does not offer"} the receipt to #{agent}" do
          if setup[:role] == :member
            sign_in_member(data_stream_codes: setup[:codes])
          else
            sign_in_local_administrator(data_stream_codes: setup[:codes])
          end

          open_detail

          page = Capybara.string(response.body)
          if setup[:offered]
            expect(response).to have_http_status(:success)
            expect(page).to have_button("Marquer comme reçu")
          else
            expect(response).to have_http_status(:not_found)
            expect(page).to have_text("Page introuvable")
            expect(page).to have_no_button("Marquer comme reçu")
          end
        end
      end
    end

    # Le passage « En cours » d'un dossier lu : un geste explicite, jamais un effet de la récupération.
    context "instruction proposal" do
      def open_detail(state: "acknowledged", traits: [:retrieved])
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, *traits, state: state))
        get "/teledossiers/#{delivery_id}"
      end

      it "offers a habilitated member to start instructing a retrieved delivery, writing nothing on opening" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).not_to receive(:change_state)

        open_detail

        expect(response).to have_http_status(:success)
        callout = Capybara.string(response.body).find("#instruction .delivery-instruction__step")
        expect(callout).to have_css("h3", text: "Commencer l'instruction de ce télédossier")
        expect(callout).to have_text("L'émetteur du dossier sera informé que vous l'instruisez et verra votre nom.")
        expect(callout).to have_css("form[action='/teledossiers/#{delivery_id}/etat'][method='post']")
        expect(callout).to have_field("_method", type: :hidden, with: "patch")
        expect(callout).to have_field("etat", type: :hidden, with: "in_progress")
        expect(callout).to have_button("Passer en cours")
      end

      # Deux mises en avant sous le titre se disputeraient l'attention : la plus avancée l'emporte.
      it "offers it on a retrieved new delivery in place of the receipt, still in the state form" do
        sign_in_member

        open_detail(state: "transmitted")

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_css(".delivery-instruction__step", count: 1)
        expect(page).to have_button("Passer en cours")
        expect(page).to have_no_button("Marquer comme reçu")
        expect(page).to have_select("Nouvel état", with_options: ["Reçu", "En cours"])
      end

      it "places the proposal right under the title" do
        sign_in_member

        open_detail

        expect(response).to have_http_status(:success)
        headings = Nokogiri::HTML(response.body).css("main h1, main h2").map { |heading| heading.text.strip }
        expect(headings.first(3)).to eq(["Télédossier DGS-CERTDC-0000000000001-01", "Récapitulatif", "Faire avancer ce télédossier"])
        expect(Nokogiri::HTML(response.body).css("#instruction h3").first.text.strip)
          .to eq("Commencer l'instruction de ce télédossier")
      end

      it "does not offer it before any piece is retrieved" do
        sign_in_member

        open_detail(traits: [])

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_text("Téléchargez une pièce pour faire avancer ce télédossier")
        expect(page).to have_no_button("Passer en cours")
      end

      it "does not offer it on a delivery without any piece" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, state: "acknowledged", attachments: []))

        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_select("Nouvel état", with_options: ["En cours"])
        expect(page).to have_no_button("Passer en cours")
      end

      it "does not offer it on a delivery already in progress" do
        sign_in_member

        open_detail(state: "in_progress")

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_select("Nouvel état", with_options: ["Traité"])
        expect(page).to have_no_button("Passer en cours")
      end

      it "does not offer it when the data stream withholds in progress" do
        sign_in_member
        stub_data_stream(build(:portail_data_stream, allowed_states: %w[transmitted acknowledged done refused closed]))

        open_detail

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_select("Nouvel état", with_options: ["Traité"])
        expect(page).to have_no_button("Passer en cours")
      end

      {
        "a habilitated member" => {role: :member, codes: ["CERTDC"], offered: true},
        "a member outside their habilitations" => {role: :member, codes: ["AEC"], offered: false},
        "a local administrator without habilitation" => {role: :local_administrator, codes: [], offered: true},
        "a local administrator habilitated on the data stream" => {role: :local_administrator, codes: ["CERTDC"], offered: true},
        "a local administrator outside their habilitations" => {role: :local_administrator, codes: ["AEC"], offered: false}
      }.each do |agent, setup|
        it "#{setup[:offered] ? "offers" : "does not offer"} it to #{agent}" do
          if setup[:role] == :member
            sign_in_member(data_stream_codes: setup[:codes])
          else
            sign_in_local_administrator(data_stream_codes: setup[:codes])
          end

          open_detail

          page = Capybara.string(response.body)
          if setup[:offered]
            expect(response).to have_http_status(:success)
            expect(page).to have_button("Passer en cours")
          else
            expect(response).to have_http_status(:not_found)
            expect(page).to have_text("Page introuvable")
            expect(page).to have_no_button("Passer en cours")
          end
        end
      end
    end

    # Le télédossier par défaut porte une pièce reçue et aucune récupération : il est bloqué.
    context "retrieval explanation" do
      def open_detail(delivery)
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery)
        get "/teledossiers/#{delivery_id}"
      end

      def headings = Nokogiri::HTML(response.body).css("#instruction h3").map { |heading| heading.text.strip }

      # Lue avant le formulaire, visuellement et au lecteur d'écran : l'agent sait avant de choisir.
      # Une fois la pièce téléchargée, le détail se met à jour seul.
      it "explains the missing decisions above the state form, which keeps offering the rest" do
        sign_in_member

        open_detail(build(:portail_delivery, state: "acknowledged"))

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_css("#instruction .fr-alert", text: "Les états « En cours », « Refusé » et « Traité » ne sont proposés")
        expect(page).to have_link(exact_text: "Télécharger l'archive de la pièce reçue (ZIP)", count: 2)
        expect(page.find("#instruction .fr-alert")).to have_no_link("Actualiser la page")
        expect(page).to have_select("Nouvel état", options: ["En attente de compléments"])
        expect(page).to have_css("#instruction .fr-alert + div select#etat")
      end

      it "stands in place of the state form when nothing else is left to offer" do
        sign_in_member

        open_detail(build(:portail_delivery, state: "awaiting_attachments"))

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_css("#instruction .fr-alert", text: "Les états « Refusé » et « Traité » ne sont proposés")
        expect(page).to have_no_select("Nouvel état")
        expect(page).to have_no_button("Enregistrer")
      end

      it "stands alone too when the data stream forbids the complements request" do
        sign_in_member
        stub_data_stream(build(:portail_data_stream, :without_awaiting_attachments))

        open_detail(build(:portail_delivery, state: "in_progress"))

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_css("#instruction .fr-alert", text: "Les états « Refusé » et « Traité » ne sont proposés")
        expect(page).to have_no_select("Nouvel état")
      end

      it "names only the decisions the data stream allows" do
        sign_in_member
        stub_data_stream(build(:portail_data_stream,
          allowed_states: %w[transmitted acknowledged in_progress awaiting_attachments done closed integration_error]))

        open_detail(build(:portail_delivery, state: "acknowledged"))

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body))
          .to have_css("#instruction .fr-alert", text: "Les états « En cours » et « Traité » ne sont proposés")
      end

      it "gives way to the instruction proposal once a piece is retrieved" do
        sign_in_member

        open_detail(build(:portail_delivery, :retrieved, state: "acknowledged"))

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        expect(page).to have_select("Nouvel état", with_options: ["En cours", "Traité"])
        expect(page).to have_no_css("#instruction .fr-alert")
        expect(page).to have_css(".delivery-instruction__step h3", text: "Commencer l'instruction de ce télédossier")
        expect(headings).not_to include("Téléchargez une pièce pour faire avancer ce télédossier")
      end

      # Aucune combinaison ne se déduit d'une autre : l'explication suit la lecture du dossier.
      {
        "a habilitated member" => {role: :member, codes: ["CERTDC"], explained: true},
        "a member outside their habilitations" => {role: :member, codes: ["AEC"], explained: false},
        "a local administrator habilitated on the data stream" => {role: :local_administrator, codes: ["CERTDC"], explained: true},
        "a local administrator without habilitation" => {role: :local_administrator, codes: [], explained: true},
        "a local administrator outside their habilitations" => {role: :local_administrator, codes: ["AEC"], explained: false}
      }.each do |agent, setup|
        it "#{setup[:explained] ? "explains" : "does not explain"} the blocking to #{agent}" do
          if setup[:role] == :member
            sign_in_member(data_stream_codes: setup[:codes])
          else
            sign_in_local_administrator(data_stream_codes: setup[:codes])
          end

          open_detail(build(:portail_delivery, state: "acknowledged"))

          page = Capybara.string(response.body)
          if setup[:explained]
            expect(response).to have_http_status(:success)
            expect(page).to have_css("#instruction .fr-alert__title", text: "Téléchargez une pièce pour faire avancer ce télédossier")
          else
            expect(response).to have_http_status(:not_found)
            expect(page).to have_text("Page introuvable")
            expect(page).to have_no_text("Téléchargez une pièce pour faire avancer ce télédossier")
          end
        end
      end
    end

    context "download wait" do
      # Seule la relecture qui suit un téléchargement se fait en morphing, à sa demande : posé sur la
      # page, le morphing vaudrait aussi pour le retour d'un changement d'état, et garderait la saisie
      # qui vient d'être envoyée.
      it "leaves morphing to the refresh that follows a download" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

        get "/teledossiers/#{delivery_id}"

        page = Capybara.string(response.body)
        expect(page).to have_no_css("meta[name='turbo-refresh-method']", visible: :all)
        expect(page).to have_no_css("meta[name='turbo-refresh-scroll']", visible: :all)
      end

      # Fermée au rendu, ouverte par le script quand un téléchargement tarde : tout ce qu'elle peut
      # dire vient du serveur, en I18n. Sans bouton Fermer d'en-tête, mais Échap la ferme.
      it "renders the wait window, closed, with every text it may show" do
        sign_in_member
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))

        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:success)
        page = Capybara.string(response.body)
        wrapper = "[data-controller='download-wait'][data-download-wait-open-delay-value='1000']" \
          "[data-download-wait-started-duration-value='1000'][data-download-wait-poll-interval-value='250']" \
          "[data-download-wait-tip-interval-value='8000']"
        expect(page).to have_css("#{wrapper} a[data-download-wait-target='link']", count: 3)
        expect(page).to have_css("#{wrapper} dialog#download-wait.fr-modal[data-fr-concealing-backdrop='false']" \
          "[data-download-wait-target='dialog'][aria-labelledby='download-wait-title']:not([open])", visible: :all)
        dialog = page.find("dialog#download-wait", visible: :all)
        expect(dialog).to have_no_css(".fr-btn--close", visible: :all)
        expect(dialog).to have_css(".fr-stepper [data-download-wait-target='stepper'][data-fr-steps='2']", visible: :all)
        expect(dialog).to have_css("[data-download-wait-target='message'][role='status']", visible: :all)
        expect(dialog).to have_css("[data-download-wait-target='fallback'][hidden]", visible: :all)
        expect(dialog).to have_css("[data-download-wait-target='footer'][hidden] button", visible: :all, exact_text: "Fermer")
        expect(dialog).to have_css(".fr-alert--warning.fr-alert--sm", visible: :all,
          text: "Ne quittez pas cette page et ne cliquez pas à nouveau")
        texts = Nokogiri::HTML5(response.body).css("dialog#download-wait template").map { it.children.text.strip }
        expect(texts).to include("Préparation du téléchargement", "Préparation de l'archive",
          "Vérifiez vos téléchargements", "Récupération du fichier", "Rassemblement des pièces dans l'archive",
          "En préparation depuis %{elapsed}")
        expect(texts).not_to include("Demande transmise à HubEE")
      end
    end

    context "reading perimeter" do
      def delivery_on(code) = build(:portail_delivery, data_stream_code: code)

      # La même page qu'un télédossier inexistant : distinguer les deux révélerait l'existence
      # d'un télédossier hors périmètre.
      def expect_a_not_found_page
        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_text("Page introuvable")
        expect(Capybara.string(response.body)).to have_no_text("DGS-CERTDC-0000000000001-01")
        expect(response.body).not_to include("g.dubois@example.com")
      end

      # La pièce reçue du télédossier par défaut : l'archive s'offre avec le détail.
      def expect_the_delivery_to_open
        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_text("DGS-CERTDC-0000000000001-01")
        expect(Capybara.string(response.body)).to have_text("g.dubois@example.com")
        expect(Capybara.string(response.body)).to have_link(exact_text: "Télécharger l'archive de la pièce reçue (ZIP)",
          href: "/teledossiers/#{delivery_id}/archive")
      end

      it "opens a delivery on a data stream the member is habilitated to" do
        sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

        expect_the_delivery_to_open
      end

      # Seul le journal distingue un refus d'une inexistence, et c'est lui qui laisse voir un
      # agent qui balaie des identifiants. Éprouvé jusqu'à l'appel au logger, sur le canal CSIRT.
      it "refuses a member on a delivery outside their habilitations, logs and alerts" do
        agent = sign_in_member(data_stream_codes: ["AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))
        expect(Sentry).to receive(:capture_message).with(
          "Accès refusé hors périmètre sur /teledossiers/#{delivery_id}",
          level: :warning, extra: hash_including(agent_id: agent.id)
        )

        events = capture_semantic_logger_events { expect_a_not_found_page }

        membership = Membership.find_by!(agent: agent)
        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {
            event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: "/teledossiers/#{delivery_id}",
            agent_id: agent.id, membership_id: membership.id, ip_address: "127.0.0.1"
          }
        ))
      end

      # Le trou du lien direct : la liste ne propose pas ce flux, mais un identifiant connu ouvrait
      # son télédossier. Le système client de l'organisation le traite, pas le portail : refusé à
      # tous, comme un télédossier hors habilitation. Aucune combinaison ne se déduit d'une autre.
      {
        "a member habilitated on the data stream" => {role: :member, codes: ["CERTDC"]},
        "a local administrator without habilitation" => {role: :local_administrator, codes: []},
        "a local administrator habilitated on the data stream" => {role: :local_administrator, codes: ["CERTDC"]}
      }.each do |agent_label, setup|
        it "refuses #{agent_label} a delivery of a data stream the organisation receives through the API, logged as out of perimeter" do
          agent = if setup[:role] == :member
            sign_in_member(data_stream_codes: setup[:codes])
          else
            sign_in_local_administrator(data_stream_codes: setup[:codes])
          end
          expect_organisation_subscriptions("CERTDC" => "api")
          expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

          events = capture_semantic_logger_events { expect_a_not_found_page }

          expect(events).to include(be_a_semantic_logger_event(
            level: :info, message: "Décision d'accès",
            payload_includes: {event: "Portail::Access::Refusal", reason: :out_of_perimeter,
                               path: "/teledossiers/#{delivery_id}", agent_id: agent.id}
          ))
        end
      end

      # La requête amont porte déjà l'organisation ; ceci vérifie que l'amont l'a respectée.
      it "refuses a delivery the upstream served for another organisation" do
        sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, :of_another_organisation))

        expect_a_not_found_page
      end

      it "opens any delivery to a local administrator without habilitation" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

        expect_the_delivery_to_open
      end

      it "opens a delivery inside the habilitations of a local administrator" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

        expect_the_delivery_to_open
      end

      it "refuses a local administrator on a delivery outside their habilitations" do
        sign_in_local_administrator(data_stream_codes: ["AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

        expect_a_not_found_page
      end

      # Même porte fermée que l'habilitation, même journal : un identifiant gardé n'ouvre pas
      # un télédossier que HubEE supervise. Le bruit CSIRT est assumé, comme pour un
      # rattachement dont les habilitations ont changé.
      it "refuses a delivery in a state the portal does not serve, logged as out of perimeter" do
        agent = sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, state: "integration_error"))

        events = capture_semantic_logger_events { expect_a_not_found_page }

        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {event: "Portail::Access::Refusal", reason: :out_of_perimeter,
                             path: "/teledossiers/#{delivery_id}", agent_id: agent.id}
        ))
      end
    end

    # La matrice rôle × habilitation sur le lien d'une pièce ajoutée, non déduite de l'archive ni
    # des pièces du dépôt.
    context "reading perimeter of the added pieces" do
      let(:event_piece_path) do
        "/teledossiers/#{delivery_id}/pieces/b1111111-1111-1111-1111-111111111111"
      end

      def delivery_with_event_piece_on(code)
        build(:portail_delivery, data_stream_code: code,
          events: [build(:portail_event, id: "e2222222-2222-2222-2222-222222222222",
            event_type: "attachment.created", metadata: {},
            attachments: [build(:portail_attachment, id: "b1111111-1111-1111-1111-111111111111",
              filename: "complement.pdf")])])
      end

      def expect_the_event_piece_link
        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:success)
        expect(Capybara.string(response.body)).to have_link(exact_text: "Télécharger, complement.pdf",
          href: event_piece_path)
      end

      def expect_no_page_nor_link
        get "/teledossiers/#{delivery_id}"

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_text("Page introuvable")
        expect(Capybara.string(response.body)).to have_no_link(href: event_piece_path)
      end

      it "links the piece of an event for a member habilitated on its data stream" do
        sign_in_member(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_with_event_piece_on("CERTDC"))

        expect_the_event_piece_link
      end

      it "links the piece of an event for a local administrator habilitated on its data stream" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_with_event_piece_on("CERTDC"))

        expect_the_event_piece_link
      end

      it "links the piece of an event for a local administrator without habilitation" do
        sign_in_local_administrator
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_with_event_piece_on("CERTDC"))

        expect_the_event_piece_link
      end

      it "shows neither the delivery nor the link to a member habilitated on another data stream" do
        sign_in_member(data_stream_codes: ["AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_with_event_piece_on("CERTDC"))

        expect_no_page_nor_link
      end

      it "shows neither the delivery nor the link to a local administrator outside their habilitations" do
        sign_in_local_administrator(data_stream_codes: ["AEC"])
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_with_event_piece_on("CERTDC"))

        expect_no_page_nor_link
      end
    end
  end
end
