# frozen_string_literal: true

require "rails_helper"

# Les réglages d'un abonnement : la réception, le mode d'accès et les courriels de télédossiers, derrière
# une réauthentification très sensible que l'envoi consomme juste avant d'écrire. Ces exemples bouchonnent
# Portail::HubAPI, sauf un qui traverse la gem : la traduction est éprouvée dans le spec de la frontière.
RSpec.describe "Portail::Subscriptions settings", type: :request do
  let(:id) { "550e8400-e29b-41d4-a716-446655440000" }
  let(:edit_path) { "/abonnements/#{id}/modifier" }
  let(:subscription_path) { "/abonnements/#{id}" }
  let(:logout_url) { "https://proconnect.test/api/v2/session/end" }

  # Un samedi matin : demain est le 6 décembre, et les dates du formulaire se lisent sans calcul.
  around { |example| travel_to(Time.zone.local(2026, 12, 5, 10)) { example.run } }

  before { stub_referential_editors }

  def page = Capybara.string(response.body)

  def grant_settings_proof(subject_id = id)
    grant_reauthentication(purpose: Portail::Access::Reauthentication.purpose(:subscription_settings, subject_id))
  end

  def sign_in_with_proof(...)
    sign_in_local_administrator(...).tap { grant_settings_proof }
  end

  def serve(subscription = build(:portail_subscription), emails: build(:portail_delivery_email_configuration), times: 1,
    delegation: nil)
    expect(Portail::HubAPI::Subscriptions).to receive(:find)
      .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE)
      .exactly(times).times
      .and_return(build(:portail_subscription_detail, subscription:, delivery_email_configuration: emails, delegation:))
  end

  def api_subscription = build(:portail_subscription, access_mode: "api")

  def arpege = build(:portail_editor)

  def internal_solution = build(:portail_editor, :internal_solution)

  # Au référentiel, mais pas dans la correspondance de la démarche.
  def berger_levrault = build(:portail_editor, siret: "75580064600373", insee_code: "92012", name: "BERGER-LEVRAULT")

  # ARPÈGE sert le flux par défaut des exemples.
  def serve_editors(*editors)
    create(:editor_data_stream, editor_siret: arpege.siret, editor_insee_code: arpege.insee_code, data_stream_code: "CERTDC")
    stub_referential_editors(editors)
  end

  # Un vrai magasin, le cache de test étant un `null_store` : ARPÈGE y figure actif, le référentiel l'a désactivé depuis.
  def cache_arpege_since_deactivated
    create(:editor_data_stream, editor_siret: arpege.siret, editor_insee_code: arpege.insee_code, data_stream_code: "CERTDC")
    cache = ActiveSupport::Cache::MemoryStore.new
    cache.write(Portail::HubAPI::Editors::CACHE_NAMESPACE, [arpege, internal_solution])
    expect(Rails).to receive(:cache).at_least(:once).and_return(cache)
    expect(Portail::HubAPI::Editors).to receive(:fetch).and_call_original
    use_hub_api_fake_client.tap do |client|
      client.add_organization(build_organization_record(type: "EDT", siret: arpege.siret, branch_code: arpege.insee_code,
        name: arpege.name, status: "Inactif"))
      client.add_organization(build_organization_record(type: "EDT", siret: internal_solution.siret,
        branch_code: internal_solution.insee_code, name: internal_solution.name))
    end
  end

  def delegation_to(editor) = build(:portail_delegation, editor_siret: editor.siret, editor_insee_code: editor.insee_code,
    editor_name: editor.name)

  def emails(frequency, *recipients) = build(:portail_delivery_email_configuration, frequency:, recipients:)

  # Tout juste validé côté HubEE : inactif, sans canal.
  def new_subscription = build(:portail_subscription, read_package: false, access_mode: nil)

  # Déjà activé une fois : sa réactivation reste à l'identité vérifiée, consommée à l'envoi.
  def inactive_subscription = build(:portail_subscription, read_package: false, access_mode: "portal")

  def expect_reauthentication_logout
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url).and_return(logout_url)
  end

  def submit(**settings) = patch(subscription_path, params: {subscription: settings})

  def unlocked? = page.has_button?("Enregistrer")

  describe "GET /abonnements/:id/modifier" do
    it "redirects a signed-out visitor to the home page" do
      get edit_path

      expect(response).to redirect_to(root_path)
    end

    # Le rôle × habilitation entier : seul le rôle ouvre les réglages.
    it "refuses a member habilitated on the data stream, before reading anything" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).not_to receive(:find)
      expect(Portail::HubAPI::Editors).not_to receive(:fetch)

      get edit_path

      expect(response).to have_http_status(:not_found)
    end

    {
      "a local administrator habilitated on the data stream" => ["CERTDC"],
      "a local administrator without habilitation" => []
    }.each do |agent, codes|
      # Sans preuve, le formulaire renvoie à la fiche ; hors Turbo, le départ quitte le domaine vers ProConnect.
      it "offers to confirm the identity with ProConnect first, on the subscription page, to #{agent}" do
        sign_in_local_administrator(data_stream_codes: codes)
        serve(times: 2)

        get edit_path
        expect(response).to redirect_to("#{subscription_path}#reglages")
        follow_redirect!

        expect(response).to have_http_status(:success)
        expect(page).to have_css(".fr-alert--info[role='status'] p",
          exact_text: "Pour modifier cet abonnement, confirmez d'abord votre connexion avec ProConnect.")
        expect(page).not_to have_css(".fr-alert--error")
        expect(page).to have_css("section#reglages h2", text: "Réglages de l'abonnement")
        expect(page).to have_css("form[method='post'][data-turbo='false'][action='#{edit_path}/reauthentification'] " \
          "button.proconnect-button", text: "S'identifier avec ProConnect")
        expect(page).to have_text("vous serez déconnecté de ProConnect")
        expect(unlocked?).to be(false)
      end

      it "opens the form to #{agent} with a proof for this subscription" do
        sign_in_with_proof(data_stream_codes: codes)
        serve

        get edit_path

        expect(response).to have_http_status(:success)
        expect(unlocked?).to be(true)
      end
    end

    # Comme la liste des abonnements : le nom, puis le code que le support relève.
    it "names the data stream by its name and its code" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(build(:portail_subscription, data_stream_name: "Certificat de décès électronique"))

      get edit_path

      expect(page).to have_css("p.fr-text--lead", exact_text: "Certificat de décès électronique – CERTDC")
    end

    it "refuses a subscription the upstream served for another organisation" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(build(:portail_subscription, :of_another_organisation))

      get edit_path

      expect(response).to have_http_status(:not_found)
    end

    it "keeps the form locked on a proof obtained for another subscription" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      grant_settings_proof("another-subscription")
      serve

      get edit_path

      expect(unlocked?).to be(false)
    end

    # Le formulaire ne consomme rien : seul l'envoi le fait, une fois la saisie valide.
    it "shows the form until when the activation is unlocked, without consuming the proof" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription, times: 2)

      get edit_path

      expect(page).to have_text("Vous pouvez activer cet abonnement jusqu'à 10 h 15")
      expect(page).to have_css("form[autocomplete='off'][action='#{subscription_path}'] input[name='_method'][value='patch']",
        visible: :all)
      expect(page).to have_field("Active dès aujourd'hui", type: "radio")
      expect(page).to have_field("Active à partir du", type: "radio")
      expect(page).to have_field("Inactive", type: "radio", checked: true)
      # Une colonne, un réglage par section bordée, son titre dans la légende de sa question.
      expect(page.all("form section.fr-border-default--grey h2").map(&:text))
        .to eq(["Réception des télédossiers", "Mode d'accès", "Être prévenu par courriel"])
      expect(page).to have_css("section > fieldset#subscription-activation > legend > h2", text: "Réception des télédossiers")
      expect(page).to have_css("section > fieldset#subscription-access-mode > legend > h2", text: "Mode d'accès")
      # Les sections prennent toute la largeur ; les champs à saisir, une longueur de lecture.
      expect(page).to have_css(".form-field-width [name='subscription[activation_date]']")
      expect(page).to have_css("#subscription-editor.form-field-width", visible: :all)
      expect(page).to have_css(".form-field-width > .subscription-recipients-combobox", visible: :all)
      expect(page).to have_css("#subscription-activation-legend .fr-hint-text",
        text: "À partir de quand la structure reçoit les télédossiers de ce flux.")
      expect(page).to have_css("#subscription-access-mode-legend .fr-hint-text", text: "Par où les télédossiers arrivent.")
      expect(page).to have_field("API", type: "radio")
      expect(page).to have_css("label[for='subscription_access_mode_api'] .fr-hint-text",
        text: "Un logiciel, le vôtre ou celui d'un éditeur, les récupère automatiquement")
      expect(page).to have_css("input[type='date'][name='subscription[activation_date]'][min='2026-12-06']")
      expect(page).to have_text("La structure cesse de recevoir les télédossiers de ce flux dès l'enregistrement.")

      get edit_path
      expect(unlocked?).to be(true)
    end

    # La date d'une réception déjà ouverte ne se change pas : elle se désactive, c'est tout.
    it "offers no scheduled activation on a subscription that already reads" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve

      get edit_path

      expect(page).to have_field("Active", type: "radio", checked: true)
      expect(page).not_to have_field("Active à partir du")
    end

    it "shows the delivery emails as served, a dismissible tag per address" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(emails: emails("daily", "a@commune.fr", "b@commune.fr"))

      get edit_path

      expect(response).to have_http_status(:success)
      expect(page).to have_css("section[aria-labelledby='subscription-notifications-heading'] " \
        "h2#subscription-notifications-heading", text: "Être prévenu par courriel")
      expect(page).to have_css("#subscription-notifications-legend", exact_text: "Fréquence")
      expect(page).to have_css("label[for='subscription_notification_frequency_none'] .fr-hint-text",
        text: "Les adresses restent enregistrées")
      # Aucun courriel d'abord, puis de la plus fréquente à la moins fréquente.
      expect(page.all("input[type='radio'][name='subscription[notification_frequency]']").map(&:value))
        .to eq(%w[none per_delivery twice_daily daily])
      expect(page).to have_field("Une fois par jour", type: "radio", checked: true)
      expect(page).to have_css("#subscription-notification-recipients:not([hidden])")
      expect(page).to have_css("ul.fr-tags-group button.fr-tag.fr-tag--dismiss[type='button'][aria-label='Retirer a@commune.fr']",
        exact_text: "a@commune.fr")
      expect(page).to have_css("input[type='hidden'][name='subscription[notification_recipients][]'][value='b@commune.fr']",
        visible: :all)
      expect(page).to have_css("input#subscription_notification_recipients_input[role='combobox'][aria-expanded='false']" \
        "[aria-controls='subscription-notification-recipients-suggestions'][name='subscription[notification_recipients_input]']")
      expect(page).to have_css("#subscription-notification-recipients fieldset > legend", text: "Adresses destinataires")
      expect(page).to have_css("label[for='subscription_notification_recipients_input']", text: "Ajouter une adresse électronique")
      # Le maximum se dit avant la saisie, et le navigateur le tient dans les mots du serveur.
      expect(page).to have_css("label[for='subscription_notification_recipients_input'] .fr-hint-text", text: "12 au plus")
      expect(page).to have_css("[data-email-recipients-max-value='12']" \
        "[data-email-recipients-too-many-message-value='Adresses destinataires : 12 adresses au plus, retirez-en une']")
      # Une adresse hors des suggestions s'ajoute par une ligne de la même liste : pas de bouton à côté du champ.
      expect(page).to have_css("#subscription-notification-recipients-suggestions > " \
        "li#subscription-notification-recipients-suggestion-add[role='option'][hidden]:first-child", visible: :all)
      expect(page).not_to have_css("#subscription-notification-recipients button", text: "Ajouter", visible: :all)
      expect(page).to have_css("[data-email-recipients-target='count']", text: "2 adresses seront prévenues")
    end

    # Cachées par « Aucun courriel », les adresses enregistrées restent dans le formulaire : elles repartent.
    it "hides the addresses without email, keeping them in the form" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(emails: emails("none", "a@commune.fr"))

      get edit_path

      expect(response).to have_http_status(:success)
      expect(page).to have_field("Aucun courriel", type: "radio", checked: true)
      expect(page).to have_css("#subscription-notification-recipients[hidden] input[type='hidden'][value='a@commune.fr']",
        visible: :all)
    end

    # Qui est suggéré : Portail::RecipientSuggestions. Ici, que la liste est bornée sur l'organisation et le flux.
    it "suggests the active agents of the organisation habilitated on the data stream" do
      admin = sign_in_with_proof(data_stream_codes: ["CERTDC"])
      link = proconnect_organization_link
      create(:membership, organization_link: link, agent: create(:agent, email: "membre@commune.fr"),
        data_stream_codes: ["CERTDC"])
      create(:membership, organization_link: link, agent: create(:agent, email: "autre-flux@commune.fr"),
        data_stream_codes: ["AEC"])
      create(:membership, agent: create(:agent, email: "ailleurs@commune.fr"), data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).not_to receive(:list)
      serve

      get edit_path

      expect(response).to have_http_status(:success)
      options = page.all("ul#subscription-notification-recipients-suggestions[role='listbox'] li[role='option'][data-address]",
        visible: :all)
      expect(options.map { it.text(:all) }).to eq([admin.email, "membre@commune.fr"])
    end

    it "answers not found for a subscription the upstream does not serve" do
      sign_in_with_proof
      expect(Portail::HubAPI::Subscriptions).to receive(:find).and_raise(Portail::HubAPI::NotFound)

      get edit_path

      expect(response).to have_http_status(:not_found)
    end

    it "offers the editors serving the data stream in API mode, the current one marked" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve_editors(internal_solution, arpege, berger_levrault)
      serve(api_subscription, delegation: delegation_to(arpege))

      get edit_path

      expect(response).to have_http_status(:success)
      # Sous l'option API, en retrait.
      expect(page).to have_css("section #subscription-access-mode + #subscription-editor.fr-ml-4w:not([hidden]) " \
        "label[for='subscription_editor']", text: "Éditeur délégué")
      expect(page.all("select#subscription_editor.fr-select option").map { [it.text, it.value, it.selected?] }).to eq([
        ["ARPÈGE (éditeur actuel)", "35142130000036-44109", true],
        ["Solution interne", "00000000000000-00000", false]
      ])
      expect(page).to have_css("#subscription-editor-messages[aria-live='polite'] .fr-message--info > span",
        text: "Changer d'éditeur ne retire pas l'accès à l'éditeur précédent : il garde les identifiants de votre structure.")
      expect(page).to have_css("#subscription-editor-messages .fr-message--info > span > a[href^='mailto:']")
      expect(page).to have_css("select#subscription_editor[aria-describedby='subscription-editor-messages']")
    end

    it "prefills the editor change notice" do
      agent = sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve_editors(internal_solution, arpege)
      serve(build(:portail_subscription, access_mode: "api", data_stream_name: "Certificat de décès"),
        delegation: delegation_to(arpege))

      get edit_path

      expect(response).to have_http_status(:success)
      link = page.find("#subscription-editor-messages .fr-message--info").find_link("support@hubee.numerique.gouv.fr")
      mail = support_mail(link)
      expect(mail[:subject]).to eq("Renouvellement des identifiants d'API après un changement d'éditeur")
      expect(mail[:body]).to include("Adresse de connexion : #{agent.email}\n" \
        "Organisation : SIRET 99999999911111, code guichet 00001\nDémarche : Certificat de décès – CERTDC\n")
    end

    # « Non renseigné » reste choisissable : on y revient après avoir essayé un éditeur.
    it "says the editor of an API subscription without one is not filled in" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(api_subscription)

      get edit_path

      expect(response).to have_http_status(:success)
      expect(page.all("select#subscription_editor option").map { [it.text, it.value, it.selected?, it.disabled?] }).to eq([
        ["Non renseigné", "", true, false],
        ["Solution interne", "00000000000000-00000", false, false]
      ])
      expect(page).to have_no_css("select#subscription_editor option[hidden]", visible: :all)
    end

    # Venu du V1 hors de la correspondance, ou devenu inactif au référentiel : il ne se propose ni ne se garde.
    it "says the editor is not filled in when the data stream does not propose the current one" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve_editors(internal_solution, arpege, berger_levrault)
      serve(api_subscription, delegation: delegation_to(berger_levrault))

      get edit_path

      expect(response).to have_http_status(:success)
      expect(page.all("select#subscription_editor option").map { [it.text, it.value, it.selected?] }).to eq([
        ["Non renseigné", "", true],
        ["ARPÈGE", "35142130000036-44109", false],
        ["Solution interne", "00000000000000-00000", false]
      ])
    end

    # Rendu caché, le navigateur le montre au choix de l'API.
    it "hides the editor field outside the API, not filled in" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve

      get edit_path

      expect(response).to have_http_status(:success)
      expect(page).to have_css("#subscription-editor[hidden] select#subscription_editor option[value=''][selected]",
        text: "Non renseigné", visible: :all)
      expect(page).to have_css("form[data-controller~='conditional-field'] #subscription-editor" \
        "[data-conditional-field-name='subscription[access_mode]'][data-conditional-field-when='api']", visible: :all)
    end

    it "offers the editors from the cache, without reading the referential" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      client = cache_arpege_since_deactivated
      serve(api_subscription, delegation: delegation_to(internal_solution))

      get edit_path

      expect(response).to have_http_status(:success)
      expect(page.all("select#subscription_editor option").map(&:value))
        .to eq(["35142130000036-44109", "00000000000000-00000"])
      expect(client.requests_to(HubApiV1::Organization::PATH)).to be_empty
    end

    it "shows the service unavailable page when the editors cannot be read" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::HubAPI::Editors).to receive(:fetch).and_return(nil)

      get edit_path

      expect(response).to have_http_status(:service_unavailable)
      expect(page).to have_css("h1", text: "Service momentanément indisponible")
    end

    it "sends back to the subscription page without a proof, without reading the editors" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      serve
      stub_referential_editors(nil)

      get edit_path

      expect(response).to redirect_to("#{subscription_path}#reglages")
      expect(Portail::HubAPI::Editors).not_to have_received(:fetch)
    end
  end

  describe "PATCH /abonnements/:id" do
    it "refuses a member habilitated on the data stream, before reading or writing anything" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).not_to receive(:find)
      expect(Portail::HubAPI::Editors).not_to receive(:fetch)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "off")

      expect(response).to have_http_status(:not_found)
    end

    # L'abonnement est relu d'abord : l'action gardée en dépend.
    it "departs for a reauthentication without a proof, after reading the subscription" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)
      expect_reauthentication_logout

      submit(activation: "off")

      expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
      expect(session[:reauthentication]).to include("action" => "subscription_settings",
        "purpose" => "subscription_settings:#{id}", "return_to" => edit_path)
    end

    {
      "a local administrator habilitated on the data stream" => ["CERTDC"],
      "a local administrator without habilitation" => []
    }.each do |agent, codes|
      it "activates the reception on the portal for #{agent}" do
        sign_in_with_proof(data_stream_codes: codes)
        serve(new_subscription)
        expect(Portail::HubAPI::Subscriptions).to receive(:update)
          .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
            read_package: true, read_package_from: nil, access_mode: "portal")
          .and_return(build(:portail_subscription_detail))

        expect { submit(activation: "reading", access_mode: "portal") }.to change(Event, :count).by(1)

        expect(response).to redirect_to(subscription_path)
        expect(response).to have_http_status(:see_other)
        expect(flash[:notice]).to eq("La réception est activée. Le mode d'accès est maintenant Portail.")
      end
    end

    # L'amont n'est pas cru sur parole, à l'envoi comme au formulaire : rien n'est écrit ni consommé.
    it "refuses a subscription the upstream served for another organisation, without writing" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(build(:portail_subscription, :of_another_organisation, read_package: false))
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "portal")

      expect(response).to have_http_status(:not_found)
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    it "departs for a reauthentication on a proof obtained for another subscription, without writing" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      grant_settings_proof("another-subscription")
      serve(inactive_subscription)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)
      expect_reauthentication_logout

      submit(activation: "reading", access_mode: "portal")

      expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
    end

    # Deux envois simultanés passent le garde ensemble ; un seul gagne la consommation. Ici, l'autre
    # envoi la prend pendant la relecture.
    it "departs for a reauthentication without writing when another send took the proof meanwhile" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).to receive(:find) do
        Portail::Access::Reauthentication.consume!(ProviderSession.granted.sole, action: :subscription_settings,
          subject_id: id)
        build(:portail_subscription_detail, subscription: inactive_subscription)
      end
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)
      expect_reauthentication_logout

      submit(activation: "reading", access_mode: "portal")

      expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
      expect(session[:reauthentication]).to include("purpose" => "subscription_settings:#{id}", "return_to" => edit_path)
    end

    it "answers not found, without writing, when the subscription cannot be read back" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).to receive(:find).and_raise(Portail::HubAPI::NotFound)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "portal")

      expect(response).to have_http_status(:not_found)
    end

    # Double clic, onglet resté ouvert : une preuve, une écriture.
    it "writes once per proof: a second send departs for a reauthentication without writing" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(inactive_subscription, times: 2)
      expect(Portail::HubAPI::Subscriptions).to receive(:update).once.and_return(build(:portail_subscription_detail))

      submit(activation: "reading", access_mode: "portal")
      expect(response).to redirect_to(subscription_path)

      expect_reauthentication_logout
      submit(activation: "reading", access_mode: "portal")
      expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
    end

    # Une activation « aujourd'hui » se choisit par « Active dès aujourd'hui » ; la preuve reste valable.
    it "shows the form again with the input and the errors on an invalid date, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription, times: 2)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "scheduled", activation_date: "2026-12-05", access_mode: "api")

      expect(response).to have_http_status(:unprocessable_content)
      expect(unlocked?).to be(true)
      expect(page).to have_field("Active à partir du", type: "radio", checked: true)
      expect(page).to have_field("API", type: "radio", checked: true)
      expect(page).to have_text("Date d'activation : choisissez un jour après aujourd'hui")
      # Le DSFR relie l'erreur au champ qui la porte.
      expect(page).to have_css(".fr-input-group--error input[type='date'][aria-describedby='subscription-activation-date-messages']")
      expect(page).to have_css("#subscription-activation-date-messages", text: "choisissez un jour après aujourd'hui")

      get edit_path
      expect(unlocked?).to be(true)
    end

    # Le DSFR dessine le radio par `input ~ label` : enveloppés chacun par Rails, ils ne se dessinent plus.
    it "keeps the choices drawn when a choice is missing" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_text("Mode d'accès : choisissez le portail ou l'API")
      expect(page).not_to have_css(".field_with_errors")
      expect(page).to have_css(".fr-fieldset--error .fr-radio-group > input[type='radio'][value='api'] + label", text: "API")
      expect(page).to have_css(".fr-radio-group > input[type='radio'][value='reading'][checked] + label")
    end

    it "refuses a scheduled activation more than twelve months ahead, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "scheduled", activation_date: "2027-12-06", access_mode: "api")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#subscription-activation-date-messages",
        text: "choisissez un jour dans les douze mois, au plus tard le 05/12/2027")
      expect(page).to have_css("input[type='date'][min='2026-12-06'][max='2027-12-05']")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    it "shows the form again on an unreadable date" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "scheduled", activation_date: "abc", access_mode: "api")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_text("Date d'activation : indiquez le jour")
    end

    # Seuls la réception et le canal sont permis : la valeur lue n'est jamais celle du navigateur.
    it "ignores a forged read value" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          read_package: false, read_package_from: nil)
        .and_return(build(:portail_subscription_detail))

      submit(activation: "off", read_package: "true", read_package_from: "2020-01-01")

      expect(flash[:notice]).to eq("La réception est désactivée.")
    end

    it "refuses a scheduled activation forged on a subscription that already reads" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "scheduled", activation_date: "2026-12-24")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_text("Réception des télédossiers : choisissez une des options proposées")
    end

    # Rien à écrire : la preuve n'est pas consommée, l'amont n'est pas appelé.
    it "goes back to the subscription when nothing changed, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "portal")

      expect(response).to redirect_to(subscription_path)
      expect(flash[:notice]).to eq("Aucune modification.")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    # Minuit, heure de Paris, du jour choisi.
    it "schedules an activation at midnight, Paris time, of the chosen day" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          read_package: false, read_package_from: Time.utc(2026, 12, 23, 23), access_mode: "portal")
        .and_return(build(:portail_subscription_detail))

      submit(activation: "scheduled", activation_date: "2026-12-24", access_mode: "portal")

      expect(flash[:notice]).to eq("L'activation est planifiée le 24/12/2026. Le mode d'accès est maintenant Portail.")
    end

    it "cancels a scheduled activation" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(build(:portail_subscription, read_package: false, read_package_from: Time.zone.local(2026, 12, 24)))
      expect(Portail::HubAPI::Subscriptions).to receive(:update).and_return(build(:portail_subscription_detail))

      submit(activation: "off", access_mode: "portal")

      expect(flash[:notice]).to eq("L'activation planifiée est annulée.")
    end

    it "moves a scheduled activation to another day" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(build(:portail_subscription, read_package: false, read_package_from: Time.zone.local(2026, 12, 24)))
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          read_package: false, read_package_from: Time.utc(2026, 12, 30, 23))
        .and_return(build(:portail_subscription_detail))

      submit(activation: "scheduled", activation_date: "2026-12-31", access_mode: "portal")

      expect(flash[:notice]).to eq("L'activation est planifiée le 31/12/2026.")
    end

    it "activates now a subscription scheduled later" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(build(:portail_subscription, read_package: false, read_package_from: Time.zone.local(2026, 12, 24)))
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          read_package: true, read_package_from: nil)
        .and_return(build(:portail_subscription_detail))

      submit(activation: "reading", access_mode: "portal")

      expect(flash[:notice]).to eq("La réception est activée.")
    end

    # Le champ éditeur, caché, part encore : hub-api garde l'éditeur, rien ne le désigne ni ne le retire.
    it "changes the access mode alone" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(api_subscription, delegation: delegation_to(arpege))
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          access_mode: "portal")
        .and_return(build(:portail_subscription_detail))

      submit(activation: "reading", access_mode: "portal", editor: arpege.key)

      expect(flash[:notice]).to eq("Le mode d'accès est maintenant Portail.")
    end

    # Le texte du champ, envoyé sans JavaScript, s'ajoute aux tags.
    it "changes the delivery emails, traced before and after" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(emails: emails("per_delivery", "contact@commune.fr"))
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          delivery_email_configuration: Portail::Subscription::DeliveryEmailConfiguration.new(
            frequency: "daily", recipients: ["contact@commune.fr", "b@commune.fr"]
          ))
        .and_return(build(:portail_subscription_detail,
          delivery_email_configuration: emails("daily", "contact@commune.fr", "b@commune.fr")))

      submit(activation: "reading", access_mode: "portal", notification_frequency: "daily",
        notification_recipients: ["", "contact@commune.fr"], notification_recipients_input: "b@commune.fr")

      expect(response).to redirect_to(subscription_path)
      expect(flash[:notice]).to eq("Les 2 adresses seront prévenues par courriel : « Une fois par jour ».")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_present
      expect(Event.sole.metadata.values_at("before", "after").map { it.slice("notification_frequency", "notification_recipients") })
        .to eq([
          {"notification_frequency" => "per_delivery", "notification_recipients" => ["contact@commune.fr"]},
          {"notification_frequency" => "daily", "notification_recipients" => ["contact@commune.fr", "b@commune.fr"]}
        ])
    end

    it "turns the delivery emails off, the addresses kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(emails: emails("daily", "contact@commune.fr"))
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          delivery_email_configuration: Portail::Subscription::DeliveryEmailConfiguration.new(
            frequency: "none", recipients: ["contact@commune.fr"]
          ))
        .and_return(build(:portail_subscription_detail, delivery_email_configuration: emails("none", "contact@commune.fr")))

      submit(activation: "reading", access_mode: "portal", notification_frequency: "none",
        notification_recipients: ["", "contact@commune.fr"], notification_recipients_input: "")

      expect(flash[:notice]).to eq("Aucun courriel de télédossier ne sera envoyé.")
    end

    # Retirer le dernier tag laisse le seul champ caché vide : la liste est vidée, pas ignorée.
    it "refuses to empty the addresses while emails are sent, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(emails: emails("daily", "contact@commune.fr"))
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "portal", notification_frequency: "daily", notification_recipients: [""])

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#subscription-notification-recipients-messages[aria-live='polite'] .fr-message--error",
        text: "Adresses destinataires : indiquez au moins une adresse, ou choisissez « Aucun courriel »")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    # Rien n'est jeté : l'adresse tapée refusée reste dans le champ, où elle se corrige sans JavaScript, nommée
    # par le message, dans un bloc visible même sans courriel.
    it "shows a typed invalid address in error, even without email, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(emails: emails("daily", "contact@commune.fr"))
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "portal", notification_frequency: "none",
        notification_recipients: ["", "contact@commune.fr"], notification_recipients_input: "pas-une-adresse")

      expect(response).to have_http_status(:unprocessable_content)
      expect(unlocked?).to be(true)
      expect(page).to have_field("Aucun courriel", type: "radio", checked: true)
      expect(page).to have_css("#subscription-notification-recipients:not([hidden]) .fr-input-group--error " \
        "input.fr-input--error[aria-describedby='subscription-notification-recipients-messages']")
      expect(page).to have_css("#subscription-notification-recipients-messages .fr-message--error[data-place='field']",
        text: "Adresses destinataires : « pas-une-adresse » n'est pas une adresse électronique valide")
      expect(page).to have_field("subscription[notification_recipients_input]", with: "pas-une-adresse")
      expect(page.all("button.fr-tag--dismiss").map(&:text)).to eq(["contact@commune.fr"])
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    # Une adresse lue invalide part dès que les courriels changent : son tag reste, avec le message qui la nomme.
    it "shows a served invalid address in error on its tag" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(emails: emails("daily", "pas-une-adresse"))
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "portal", notification_frequency: "per_delivery",
        notification_recipients: ["", "pas-une-adresse"], notification_recipients_input: "")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css(".fr-message--error[data-place='tag'][data-address='pas-une-adresse']",
        text: "Adresses destinataires : « pas-une-adresse » n'est pas une adresse électronique valide")
      expect(page).to have_css("button.fr-tag--dismiss", exact_text: "pas-une-adresse")
      expect(page).to have_field("subscription[notification_recipients_input]", with: "")
    end

    # L'écriture a été tentée : la preuve est consommée, la page le dit et propose de recommencer.
    it "says why the upstream refused, the proof consumed" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(inactive_subscription)
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .and_raise(Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :another_active_subscription))

      expect { submit(activation: "reading", access_mode: "portal") }.not_to change(Event, :count)

      expect(response).to have_http_status(:conflict)
      expect(page).to have_css(".fr-alert--error[role='alert']", text: "Un autre abonnement de votre structure reçoit déjà ce flux")
      expect(page).to have_button("S'identifier avec ProConnect")
      expect(unlocked?).to be(false)
    end

    {
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :access_mode_required) =>
        "Choisissez le portail ou l'API : la réception ne s'active pas sans mode d'accès. Aucun réglage n'a changé.",
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :not_allowed) =>
        "Cette modification n'est pas permise pour cet abonnement. Aucun réglage n'a changé.",
      # Minuit passé entre la saisie et l'envoi : le jour choisi n'est plus futur.
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :activation_date_passed) =>
        "Le jour choisi est arrivé entre-temps : choisissez un jour après aujourd'hui, ou « Active dès aujourd'hui ». Aucun réglage n'a changé.",
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :recipients_required) =>
        "Indiquez au moins une adresse destinataire, ou choisissez « Aucun courriel ». Aucun réglage n'a changé.",
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :invalid_recipients) =>
        "Une des adresses destinataires n'a pas été acceptée : vérifiez leur écriture. Aucun réglage n'a changé.",
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :editor_not_found) =>
        "L'éditeur choisi n'est pas connu de HubEE : choisissez-en un autre, ou écrivez au support. Aucun réglage n'a changé.",
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :editor_requires_api) =>
        "Un éditeur ne se désigne qu'en mode d'accès API. Aucun réglage n'a changé.",
      Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :a_reason_yet_unknown) =>
        "La modification a été refusée. Aucun réglage n'a changé.",
      # Un réglage que la gem refuse avant l'appel : un bug d'appel, rien n'est écrit.
      Portail::HubAPI::InvalidRequest.new("read_package_from requires read_package") =>
        "La modification a été refusée. Aucun réglage n'a changé."
    }.each do |error, message|
      reason = error.try(:reason) || error.class.name.demodulize
      it "says the upstream refused (#{reason})" do
        sign_in_with_proof(data_stream_codes: ["CERTDC"])
        serve(new_subscription)
        expect(Portail::HubAPI::Subscriptions).to receive(:update).and_raise(error)

        submit(activation: "reading", access_mode: "portal")

        expect(response).to have_http_status(:conflict)
        expect(page).to have_css(".fr-alert--error[role='alert'] p", exact_text: message)
      end
    end

    it "links the editor_not_found refusal to a prefilled mail naming the chosen editor" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve_editors(arpege, internal_solution)
      serve(build(:portail_subscription, access_mode: "api", data_stream_name: "Certificat de décès"),
        delegation: delegation_to(internal_solution))
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .and_raise(Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :editor_not_found))

      submit(activation: "reading", access_mode: "api", editor: arpege.key)

      expect(response).to have_http_status(:conflict)
      alert = page.find(".fr-alert--error[role='alert']")
      expect(alert).to have_css("p", exact_text: "L'éditeur choisi n'est pas connu de HubEE : choisissez-en un autre, " \
        "ou écrivez au support. Aucun réglage n'a changé.")
      mail = support_mail(alert.find_link("Écrire au support"))
      expect(mail[:subject]).to eq("Éditeur inconnu de HubEE")
      expect(mail[:body]).to include("Démarche : Certificat de décès – CERTDC\nÉditeur choisi : ARPÈGE\n")
    end

    it "links no support mail under another refusal" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .and_raise(Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :not_allowed))

      submit(activation: "reading", access_mode: "portal")

      expect(response).to have_http_status(:conflict)
      alert = page.find(".fr-alert--error[role='alert']")
      expect(alert).to have_text("Cette modification n'est pas permise pour cet abonnement.")
      expect(alert).not_to have_link
    end

    it "says the change cannot be recorded for now when the upstream is failing" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Subscriptions).to receive(:update).and_raise(Portail::HubAPI::Unavailable)

      submit(activation: "reading", access_mode: "portal")

      expect(response).to have_http_status(:service_unavailable)
      expect(page).to have_css(".fr-alert--error", text: "La modification n'a pas pu être confirmée.")
      expect(page).to have_text("Vérifiez l'état de l'abonnement sur sa fiche avant de réessayer.")
      expect(page).not_to have_text("Aucun réglage n'a changé")
    end

    it "answers not found when the subscription disappears before the write" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Subscriptions).to receive(:update).and_raise(Portail::HubAPI::NotFound)

      submit(activation: "reading", access_mode: "portal")

      expect(response).to have_http_status(:not_found)
    end

    it "designates another editor, named in the notice, traced before and after" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve_editors(arpege, internal_solution)
      serve(api_subscription, delegation: delegation_to(internal_solution))
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          delegation: Portail::Subscription::Delegation.new(editor_siret: "35142130000036", editor_insee_code: "44109",
            editor_name: "ARPÈGE"))
        .and_return(build(:portail_subscription_detail, subscription: api_subscription, delegation: delegation_to(arpege)))

      submit(activation: "reading", access_mode: "api", editor: arpege.key)

      expect(response).to redirect_to(subscription_path)
      expect(flash[:notice]).to eq("L'éditeur délégué est maintenant ARPÈGE.")
      expect(Event.sole.metadata.values_at("before", "after").map { it.slice("editor_siret", "editor_insee_code") }).to eq([
        {"editor_siret" => "00000000000000", "editor_insee_code" => "00000"},
        {"editor_siret" => "35142130000036", "editor_insee_code" => "44109"}
      ])
      expect(Event.sole.metadata["requested"]).to eq("delegation" => {
        "editor_siret" => "35142130000036", "editor_insee_code" => "44109", "editor_name" => "ARPÈGE"
      })
    end

    # « Non renseigné » ne s'enregistre pas en mode API : régler autre chose oblige aussi à choisir l'éditeur.
    it "refuses another setting of an API subscription without editor until one is chosen, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(api_subscription)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "off", access_mode: "api", editor: "")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#subscription-editor-messages .fr-message--error",
        text: "Éditeur délégué : choisissez qui se connecte à l'API pour votre structure")
      expect(page).to have_css("select#subscription_editor option[value=''][selected]", text: "Non renseigné")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    it "refuses to keep an editor the data stream does not propose, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve_editors(internal_solution, arpege, berger_levrault)
      serve(api_subscription, delegation: delegation_to(berger_levrault))
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "off", access_mode: "api", editor: berger_levrault.key)

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#subscription-editor-messages .fr-message--error",
        text: "Éditeur délégué : choisissez un des éditeurs proposés")
      expect(page).to have_css("select#subscription_editor option[value=''][selected]", text: "Non renseigné")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    # Hors mode API, la gem ne sert pas l'éditeur que hub-api garde : le retour en API le choisit de nouveau.
    it "requires an editor to switch to the API, the proof kept" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "api")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#subscription-editor:not([hidden]).fr-select-group--error #subscription-editor-messages " \
        ".fr-message--error", text: "Éditeur délégué : choisissez qui se connecte à l'API pour votre structure")
      expect(page).to have_css("select#subscription_editor option[value=''][selected]", text: "Non renseigné")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    it "switches to the API with the chosen editor" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::HubAPI::Subscriptions).to receive(:update)
        .with(id: id, siret: ProConnectTestHelper::TEST_SIRET, insee_code: ProConnectTestHelper::TEST_INSEE_CODE,
          access_mode: "api", delegation: Portail::Subscription::Delegation.new(editor_siret: "00000000000000",
            editor_insee_code: "00000", editor_name: "Solution interne"))
        .and_return(build(:portail_subscription_detail))

      submit(activation: "reading", access_mode: "api", editor: internal_solution.key)

      expect(flash[:notice]).to eq("Le mode d'accès est maintenant API. L'éditeur délégué est maintenant Solution interne.")
    end

    it "refuses an editor the data stream does not propose, the proof kept, the current one selected again" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      stub_referential_editors([arpege, internal_solution])
      serve(api_subscription, delegation: delegation_to(internal_solution))
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "api", editor: arpege.key)

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#subscription-editor-messages .fr-message--error",
        text: "Éditeur délégué : choisissez un des éditeurs proposés")
      expect(page.all("select#subscription_editor option").map { [it.value, it.selected?] })
        .to eq([["00000000000000-00000", true]])
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    it "refuses an editor still cached but deactivated since in the referential, without writing" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      client = cache_arpege_since_deactivated
      serve(api_subscription, delegation: delegation_to(internal_solution))
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "api", editor: arpege.key)

      expect(response).to have_http_status(:unprocessable_content)
      expect(page).to have_css("#subscription-editor-messages .fr-message--error",
        text: "Éditeur délégué : choisissez un des éditeurs proposés")
      expect(page.all("select#subscription_editor option").map { [it.value, it.selected?] })
        .to eq([["00000000000000-00000", true]])
      expect(client.requests_to(HubApiV1::Organization::PATH).size).to eq(1)
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    it "shows the service unavailable page, without writing, when the editors cannot be read" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve(new_subscription)
      expect(Portail::HubAPI::Editors).to receive(:fetch).and_return(nil)
      expect(Portail::HubAPI::Subscriptions).not_to receive(:update)

      submit(activation: "reading", access_mode: "portal")

      expect(response).to have_http_status(:service_unavailable)
      expect(page).to have_css("h1", text: "Service momentanément indisponible")
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end

    # Rien n'est bouchonné en deçà de la frontière : l'abonnement traverse la gem, puis se relit actif.
    it "activates a subscription through the gem, read back active" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      use_hub_api_fake_client.add_subscription(build_v2_subscription_detail(
        subscription: build_v2_subscription(read_package: false, access_mode: nil, organization: build_v2_recipient(
          siret: ProConnectTestHelper::TEST_SIRET, code_insee: ProConnectTestHelper::TEST_INSEE_CODE
        ))
      ))

      submit(activation: "reading", access_mode: "portal")
      follow_redirect!

      expect(page).to have_css(".fr-alert", text: "La réception est activée.")
      expect(page).to have_css(".fr-badge--success", text: "Actif")
      expect(page).to have_text("Portail")
    end

    it "changes the delivery emails through the gem, shown on the subscription" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      use_hub_api_fake_client.add_subscription(build_v2_subscription_detail(
        subscription: build_v2_subscription(organization: build_v2_recipient(
          siret: ProConnectTestHelper::TEST_SIRET, code_insee: ProConnectTestHelper::TEST_INSEE_CODE
        ))
      ))

      submit(notification_frequency: "twice_daily", notification_recipients: [""],
        notification_recipients_input: "A@commune.fr; b@commune.fr")
      follow_redirect!

      expect(response).to have_http_status(:success)
      expect(page).to have_css(".fr-alert", text: "Les 2 adresses seront prévenues par courriel : « Deux fois par jour ».")
      expect(page).to have_css("#subscription-recipients li", count: 2)
      expect(page).to have_css("#subscription-recipients li", text: "a@commune.fr")
      expect(page).to have_text("Deux fois par jour")
    end

    it "designates the internal solution through the gem, shown on the subscription" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      client = use_hub_api_fake_client
      client.add_organization(build_organization_record(type: "EDT", siret: "00000000000000", branch_code: "00000",
        name: "Solution interne"))
      client.add_subscription(build_v2_subscription_detail(
        subscription: build_v2_subscription(organization: build_v2_recipient(
          siret: ProConnectTestHelper::TEST_SIRET, code_insee: ProConnectTestHelper::TEST_INSEE_CODE
        ))
      ))
      expect(Portail::HubAPI::Editors).to receive(:fetch).and_call_original

      submit(access_mode: "api", editor: "00000000000000-00000")
      follow_redirect!

      expect(response).to have_http_status(:success)
      expect(page).to have_css(".fr-alert", text: "L'éditeur délégué est maintenant Solution interne.")
      expect(page).to have_css("section", text: /Éditeur délégué\s*Solution interne/)
    end
  end

  describe "POST /abonnements/:id/modifier/reauthentification" do
    let(:path) { "#{edit_path}/reauthentification" }

    it "redirects a signed-out visitor to the home page" do
      post path

      expect(response).to redirect_to(root_path)
    end

    it "refuses a member habilitated on the data stream, without departing for ProConnect" do
      sign_in_member(data_stream_codes: ["CERTDC"])
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      post path

      expect(response).to have_http_status(:not_found)
      expect(session[:reauthentication]).to be_nil
    end

    # Un administrateur local, un abonnement de son organisation : jugés avant de partir vers ProConnect.
    it "refuses a subscription the upstream served for another organisation, without departing for ProConnect" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      serve(build(:portail_subscription, :of_another_organisation))
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      post path

      expect(response).to have_http_status(:not_found)
      expect(session[:reauthentication]).to be_nil
    end

    it "answers not found, without departing, for a subscription the upstream does not serve" do
      sign_in_local_administrator(data_stream_codes: ["CERTDC"])
      expect(Portail::HubAPI::Subscriptions).to receive(:find).and_raise(Portail::HubAPI::NotFound)
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      post path

      expect(response).to have_http_status(:not_found)
    end

    {
      "a local administrator habilitated on the data stream" => ["CERTDC"],
      "a local administrator without habilitation" => []
    }.each do |agent, codes|
      it "departs for a reauthentication for #{agent}, back to the form" do
        sign_in_local_administrator(data_stream_codes: codes)
        serve
        expect_reauthentication_logout

        post path

        expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
        expect(session[:reauthentication]).to include("action" => "subscription_settings",
          "purpose" => "subscription_settings:#{id}", "return_to" => edit_path)
      end
    end

    # Un autre onglet vient de poser la preuve : le formulaire, sans la gaspiller.
    it "goes back to the form with a proof for this subscription, without consuming it" do
      sign_in_with_proof(data_stream_codes: ["CERTDC"])
      serve
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      post path

      expect(response).to redirect_to(edit_path)
      expect(ProviderSession.granted.sole.reauthentication_consumed_at).to be_nil
    end
  end
end
