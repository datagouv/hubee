# frozen_string_literal: true

# Hors de la plage des factories et des seeds, comme dans les request specs.
E2E_SIRET = "99999999911111"

# Un membre a toujours une habilitation : celle de la factory porte sur un flux que l'amont ne sert
# pas. Les étapes suivantes ajoutent les flux servis, ou remplacent le rôle et les flux.
Étantdonné("un agent rattaché à une organisation") do
  @agent = create(:agent, email: "agent@example.gouv.fr", first_name: "Alex", last_name: "Martin")
  link = OrganizationLink.find_or_create_by!(siret: E2E_SIRET, insee_code: "00001")
  create(:membership, agent: @agent, organization_link: link)
end

# ProConnect simulé : l'URL d'autorisation boucle sur notre propre callback avec le state
# attendu — le navigateur joue toute la chaîne de redirections, sans réseau.
Étantdonné("ProConnect est prêt à l'authentifier") do
  allow(Portail::ProConnect::Client).to receive(:authorization).and_return(
    Portail::ProConnect::Client::Authorization.new(
      url: "/connexion/proconnect/retour?code=test-code&state=test-state",
      state: "test-state", nonce: "test-nonce"
    )
  )
  allow(Portail::ProConnect::Client).to receive(:exchange).and_return(
    Portail::ProConnect::Client::Tokens.new(
      id_token: "test-id-token",
      info: Portail::ProConnect::Client::Info.new(
        email: @agent.email, first_name: @agent.first_name, last_name: @agent.last_name
      ),
      siret: E2E_SIRET, idp_id: nil, organization_label: "Mairie de Test"
    )
  )
  # Un `sid` neuf à chaque connexion : ProConnect en ouvre un après chaque déconnexion. Identité vérifiée
  # avec second facteur : la réauthentification ne se contente pas de moins.
  allow(Portail::ProConnect::TokenVerifier).to receive(:call) do
    {sub: @agent.provider_sub, amr: ["mfa"], acr: "eidas1-mfa", sid: "sid-#{SecureRandom.hex(4)}"}
  end
  # La déconnexion revient chez nous plutôt que de partir vers un ProConnect inexistant.
  allow(Portail::ProConnect::Client).to receive(:logout_url).and_return("/")
  # Celle d'une réauthentification revient sur son adresse dédiée, qui relance la connexion simulée.
  allow(Portail::ProConnect::Client).to receive(:reauthentication_logout_url)
    .and_return("/connexion/proconnect/reauthentification")
end

Étantdonné("il s'est connecté") do
  visit "/"
  click_button "S'identifier avec ProConnect"
  follow_proconnect_relays
  # Sous Chrome, les relais partent d'eux-mêmes : l'étape suivante n'attend pas qu'ils aient fini.
  expect(page).to have_css(".fr-header__tools-links", text: "Se déconnecter") unless Capybara.current_driver == :rack_test
end

Quand("il se rend sur l'accueil") do
  visit "/"
end

Quand("il clique sur {string}") do |label|
  click_button label
  follow_proconnect_relays
end

Alors("il est connecté au portail") do
  expect(page.find(".fr-header__tools-links")).to have_text("agent@example.gouv.fr")
end

Alors("il est revenu déconnecté à l'accueil") do
  expect(page).to have_button("S'identifier avec ProConnect")
  expect(page).to have_no_text("Connecté en tant que")
end

# Le markup du bouton et son lien d'information sont imposés par la charte ProConnect.
Alors("la page propose le bouton officiel ProConnect") do
  expect(page).to have_button("S'identifier avec ProConnect")
  expect(page).to have_css("button.proconnect-button")
  expect(page).to have_link("Qu'est-ce que ProConnect ?", href: "https://www.proconnect.gouv.fr/")
  expect(page).to have_no_button("Se déconnecter")
end

# Migré du system spec portail_home_dsfr_layout : mêmes garanties, ici en Gherkin.
Alors("la page porte le socle DSFR complet") do
  # Liens d'évitement (RGAA)
  expect(page).to have_link("Contenu", href: "#content")

  # En-tête / landmark banner
  expect(page).to have_css("header.fr-header[role='banner']")
  expect(page).to have_content("HubEE")
  expect(page).to have_content("Plateforme d'échange sécurisé de fichiers entre administrations")

  # Navigation principale : présente, sans les télédossiers, qui demandent une connexion
  expect(page).to have_css("nav.fr-nav[role='navigation']")
  expect(page).to have_no_link("Télédossiers")

  # Landmark main + contenu de la page d'accueil
  expect(page).to have_css("main#content[role='main']")
  expect(page).to have_content("Portail HubEE")

  # Pied de page / landmark contentinfo + liens légaux obligatoires DSFR
  expect(page).to have_css("footer.fr-footer[role='contentinfo']#footer")
  expect(page).to have_link("Mentions légales")
  expect(page).to have_link("Données personnelles")

  # Hotwire câblé (importmap rendu dans la mise en page)
  expect(page).to have_css("script[type='importmap']", visible: :all)
end

# --- Télédossiers ------------------------------------------------------------------------------
#
# L'API amont est jouée par le client bouchonné de la gem (features/support/world.rb) : aucune
# de nos classes n'est stubbée, toute la chaîne est traversée dans un vrai navigateur.

Étantdonné("il est habilité sur le flux {string}") do |code|
  create(:data_stream_access, membership: Membership.find_by!(agent: @agent), data_stream_code: code)
end

# Le rattachement remplacé en entier : les habilitations posées par le contexte sont retirées. Rôle et
# habilitations se valident ensemble (Membership#data_stream_codes=).
def e2e_membership_as(role, data_stream_codes)
  Membership.find_by!(agent: @agent).update!(role:, data_stream_codes:)
end

# Sans habilitation, le rôle seul décide : l'administrateur local lit tout.
Étantdonné("il est administrateur local sans habilitation") do
  e2e_membership_as("local_administrator", [])
end

Étantdonné("il est membre habilité sur le seul flux {string}") do |code|
  e2e_membership_as("member", [code])
end

Étantdonné("il est administrateur local habilité sur le seul flux {string}") do |code|
  e2e_membership_as("local_administrator", [code])
end

# Les quatre natures : lisible par le portail (deux flux), par l'API, non lisible, autre
# organisation du même SIRET. Seuls AEC et CERTDC doivent ressortir. Des UUID, comme en amont :
# la gem refuse tout autre identifiant, et le détail répondrait 404.
Étantdonné("l'API amont sert à sa structure des abonnements de toutes natures") do
  [
    {id: "00000000-0000-4000-8000-000000000001", data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"},
    {id: "00000000-0000-4000-8000-000000000002", data_stream_code: "AEC", data_stream_name: "Actes d'état civil"},
    {id: "00000000-0000-4000-8000-000000000003", data_stream_code: "DEMO_API", data_stream_name: "Démonstration par l'API", access_mode: :api},
    {id: "00000000-0000-4000-8000-000000000004", data_stream_code: "DEMO_INACTIF", data_stream_name: "Démonstration inactive", read_package: false},
    {id: "00000000-0000-4000-8000-000000000005", data_stream_code: "DEMO_AUTRE", data_stream_name: "Démonstration d'une autre organisation",
     organization: build_v2_recipient(siret: E2E_SIRET, code_insee: "00002")}
  ].each do |subscription|
    HubApiV1.client.add_subscription(build_v2_subscription(organization: e2e_recipient, **subscription))
    (@subscription_ids ||= {})[subscription[:data_stream_code]] = subscription[:id]
  end
  HubApiV1.client.add_case(e2e_delivery("DGS-AEC-0000000000002-01",
    data_stream_code: "AEC"))
end

# Le mode d'accès voyage avec l'abonnement : il décide si les télédossiers du flux s'ouvrent dans
# le portail ou restent au système client de la structure. Sans intitulé : le nommer est un autre pas.
Étantdonné("sa structure reçoit le flux {string} par le portail") do |code|
  HubApiV1.client.add_subscription(build_v2_subscription(id: "sub-portail-#{code}", organization: e2e_recipient,
    data_stream_code: code, data_stream_name: nil))
end

Étantdonné("sa structure reçoit le flux {string} par l'API") do |code|
  HubApiV1.client.add_subscription(build_v2_subscription(id: "sub-api-#{code}", organization: e2e_recipient,
    data_stream_code: code, data_stream_name: nil, access_mode: :api))
end

# L'intitulé voyage avec l'abonnement de la structure, c'est là que l'amont le sert.
Étantdonné("l'API amont nomme le flux {string} {string}") do |code, name|
  HubApiV1.client.add_subscription(build_v2_subscription(
    id: "sub-#{code}", organization: e2e_recipient,
    data_stream_code: code, data_stream_name: name
  ))
end

Étantdonné("l'API amont sert un télédossier pour son organisation") do
  HubApiV1.client.add_case(e2e_delivery("DGS-CERTDC-0000000000001-01"))
  # Déclarer le flux sert à deux choses : le nommer à l'écran, et borner ce qu'il autorise.
  HubApiV1.client.add_data_stream(build_v2_data_stream(code: "CERTDC", name: "Certificat de décès électronique"))
end

Étantdonné("l'API amont sert aussi un télédossier sur un flux non habilité") do
  @unauthorised_id = "0a11c2f4-0000-4000-8000-000000000042"
  HubApiV1.client.add_case(
    build_v2_delivery(
      id: @unauthorised_id, number: "DGS-AEC-0000000000002-01", state: :transmitted,
      data_stream_code: "AEC", recipient: e2e_recipient
    )
  )
end

Étantdonné("l'API amont sert aussi un télédossier traité pour son organisation") do
  HubApiV1.client.add_case(
    build_v2_delivery(
      id: "0a11c2f4-0000-4000-8000-000000000043", number: "DGS-CERTDC-0000000000003-01",
      state: :done, recipient: e2e_recipient
    )
  )
end

# L'identifiant dérive du numéro : distinct par télédossier, lisible dans un échec.
def e2e_delivery_id(number) = format("0a11c2f4-0000-4000-8000-%012d", number[/\d{13}/].to_i)

def e2e_delivery(number, **attributes)
  build_v2_delivery(
    id: e2e_delivery_id(number), number: number,
    state: :transmitted, recipient: e2e_recipient, **attributes
  )
end

Étantdonné("l'API amont sert aussi un télédossier {string} sur le flux {string}") do |number, code|
  HubApiV1.client.add_case(e2e_delivery(number, data_stream_code: code))
end

# Un instant en heure de Paris : c'est ainsi que le portail borne la période.
Étantdonné("l'API amont sert aussi un télédossier {string} transmis le {string}") do |number, date|
  HubApiV1.client.add_case(e2e_delivery(number, transmitted_at: Time.zone.parse(date).noon))
end

Quand("il filtre sur l'état {string}") do |label|
  within("nav.fr-sidemenu") { click_link label }
end

# Le panneau des filtres est replié tant que rien ne filtre ; sans JavaScript, le bouton ne fait
# rien et le formulaire reste atteignable.
def open_filters
  toggle = first("button.fr-accordion__btn[aria-controls='delivery-filters']", minimum: 0)
  toggle.click if toggle && toggle["aria-expanded"] == "false"
end

# Dans un vrai navigateur, le DSFR masque la case native derrière son habillage : on coche par
# le libellé, et on la retrouve avec `visible: :all`.
Quand("il filtre sur le flux {string}") do |label|
  open_filters
  check label, allow_label_click: true
  click_button "Filtrer"
end

Quand("il filtre sur les flux {string}") do |codes|
  open_filters
  codes.split(", ").each { |code| check code, allow_label_click: true }
  click_button "Filtrer"
end

Quand("il filtre sur les télédossiers transmis jusqu'au {string}") do |date|
  open_filters
  fill_in "Jusqu'au", with: Date.parse(date)
  click_button "Filtrer"
end

# Le bouton attendu d'abord : dans un navigateur, la connexion peut ne pas avoir fini d'arriver sur la liste.
Quand("il saisit le début de période {string}") do |date|
  find("button.fr-accordion__btn[aria-controls='delivery-filters']")
  open_filters
  fill_in "À partir du", with: Date.parse(date)
end

Alors("la fin de période ne peut pas précéder le {string}") do |date|
  expect(page).to have_field("Jusqu'au") { |field| field[:min] == date }
end

Quand("il cherche le numéro {string}") do |number|
  open_filters
  fill_in "Numéro de télédossier", with: number
  click_button "Filtrer"
end

Quand("il trie par « {word} le »") do |column|
  within("table thead") { click_link "#{column} le" }
end

Quand("il ouvre le télédossier {string}") do |number|
  click_link number
  mark_page
end

Étantdonné("l'API amont sert aussi un télédossier en erreur d'intégration pour son organisation") do
  @unauthorised_id = "0a11c2f4-0000-4000-8000-000000000043"
  HubApiV1.client.add_case(
    build_v2_delivery(
      id: @unauthorised_id, number: "DGS-AEC-0000000000002-01", state: :integration_error,
      recipient: e2e_recipient
    )
  )
end

Alors("le menu des états ne propose pas {string}") do |label|
  expect(page).to have_css("nav.fr-sidemenu")
  expect(page).to have_no_css("nav.fr-sidemenu a", text: label)
end

Quand("il ouvre directement ce télédossier") do
  visit "/teledossiers/#{@unauthorised_id}"
end

# Les télédossiers servis par l'amont portent la pièce par défaut de la gem, dont le client
# bouchonné sert des octets déterministes de la taille annoncée ; un complément ajoute celles de son événement.
def e2e_attachment(filename)
  build_v2_data_package.attachments.find { |attachment| attachment.filename == filename } ||
    @added_attachments&.fetch(filename)
end

def expect_attachment_disposition(filename)
  expect(page.response_headers["content-disposition"]).to eq(
    "attachment; filename=\"#{filename}\"; filename*=UTF-8''#{filename}"
  )
end

Quand("il télécharge la pièce {string}") do |filename|
  within("tr", text: filename) { click_link "Télécharger" }
end

Quand("il récupère directement la pièce {string} du télédossier {string}") do |filename, number|
  visit "/teledossiers/#{e2e_delivery_id(number)}/pieces/#{e2e_attachment(filename).id}"
end

Quand("il récupère directement la pièce {string} de ce télédossier") do |filename|
  visit "/teledossiers/#{@unauthorised_id}/pieces/#{e2e_attachment(filename).id}"
end

Alors("il voit le télédossier {string} dans la liste") do |number|
  expect(page).to have_css("table caption", text: "Nouveau")
  expect(page).to have_link(number)
end

Alors("il voit le télédossier {string} sous la démarche {string}") do |number, label|
  expect(page.find("table tbody tr", text: number)).to have_css("td:nth-child(2)", exact_text: label)
end

Alors("le filtre propose les flux {string}") do |codes|
  # `visible: :all` : le panneau est replié tant que rien ne filtre.
  within("fieldset#delivery-data-streams", visible: :all) do
    codes.split(", ").each { |code| expect(page).to have_unchecked_field(code, exact: true, visible: :all) }
    expect(page).to have_css("input[type='checkbox']", count: codes.split(", ").size, visible: :all)
  end
end

Alors("il ne voit que le télédossier {string}") do |number|
  expect(page).to have_css("table tbody tr", count: 1)
  expect(page).to have_link(number)
end

Alors("il ne voit que les télédossiers {string}") do |numbers|
  expected = numbers.split(", ")
  expect(page).to have_css("table tbody tr", count: expected.size)
  expected.each { |number| expect(page).to have_link(number) }
end

Alors("aucun télédossier ne correspond à ses critères") do
  expect(page).to have_text("Aucun télédossier ne correspond à vos critères")
  expect(page).to have_no_css("table tbody tr")
end

Alors("les télédossiers sont listés dans l'ordre {string}") do |numbers|
  expect(page.all("table tbody tr td:first-child").map(&:text)).to eq(numbers.split(", "))
end

Alors("il voit le détail du télédossier, demandeur compris") do
  expect(page).to have_css("h1", text: "Télédossier DGS-CERTDC-0000000000001-01")
  expect(page).to have_text("CERTDC")
  # Le demandeur est absent de la liste, présent au détail : ce qui distingue les deux écrans.
  expect(page).to have_css("dd", text: /George DUBOIS\s+g\.dubois@example\.fr/)
end

Alors("il voit l'inventaire des pièces et l'historique") do
  expect(page).to have_css("h2", text: "Pièces du télédossier")
  expect(page).to have_text("certificat.pdf")
  expect(page).to have_css("h2", text: "Historique")
  expect(page).to have_text("George DUBOIS a passé le télédossier de Nouveau à Reçu")
end

Alors("la liste est celle de l'état {string}") do |label|
  expect(page).to have_css("table caption", text: label)
  expect(page).to have_css("nav.fr-sidemenu a[aria-current='page']", text: label)
end

# Le fichier tel que l'amont le sert, sous son nom, en pièce jointe et jamais dans la page.
Alors("il obtient le fichier {string} en pièce jointe") do |filename|
  attachment = e2e_attachment(filename)
  expect_attachment_disposition(filename)
  expect(page.response_headers["content-type"]).to start_with("application/octet-stream")
  expect(page.body.b).to eq(HubApiV1::Testing::Factories.attachment_body_for(attachment))
end

# Un complément arrive par un événement de dépôt de pièce de l'émetteur, pas dans le dépôt.
Étantdonné("l'API amont sert aussi un télédossier {string} complété par l'émetteur de {string}, et de {string} encore en attente") do |number, received, pending|
  @added_attachments = [
    build_v2_attachment(id: "b1111111-1111-4111-8111-111111111111", filename: received, kind: nil),
    build_v2_attachment(id: "b2222222-2222-4222-8222-222222222222", filename: pending, kind: nil, state: :pending)
  ].index_by(&:filename)
  HubApiV1.client.add_case(e2e_delivery(number, events: [build_v2_event(
    id: "e1111111-1111-4111-8111-111111111111", event_type: :"attachment.created", author: "Camille LEROY",
    content: "Complément", attachments: @added_attachments.values
  )]))
end

# Les octets mêmes que l'agent a déposés, relus chez l'amont.
Alors("il obtient en pièce jointe le fichier {string} qu'il a joint") do |filename|
  expect_attachment_disposition(filename)
  expect(page.response_headers["content-type"]).to start_with("application/octet-stream")
  expect(page.body.b).to eq(Rails.root.join("spec/fixtures/files", filename).binread)
end

# La trace porte le nom de la pièce, tel que déclaré : c'est lui que la lecture V1 apparie, et
# lui que la phrase de l'historique cite.
Alors("l'historique porte le téléchargement de {string} par {string}") do |filename, author|
  expect(page).to have_css("li.delivery-timeline__entry", text: "#{author} a téléchargé « #{filename} »")
end

# Le plafond d'événements est un relevé de l'amont, pas un contrat : le fake sait le poser, les
# scénarios n'ont pas à connaître le nombre.
Étantdonné("l'historique du télédossier {string} est saturé") do |number|
  HubApiV1.client.saturate_case(e2e_delivery_id(number))
end

Alors("l'historique porte {string}") do |sentence|
  expect(page).to have_css("li", text: sentence)
end

Alors("il voit que la pièce ne peut pas être remise") do
  expect(page).to have_css("h1", text: "Cette pièce ne peut pas être remise")
end

Alors("il obtient une page introuvable, sans que le dossier lui soit montré") do
  expect(page).to have_text("Page introuvable")
  expect(page).to have_no_text("DGS-AEC-0000000000002-01")
end

Quand("il finalise le traitement du télédossier") do
  select("Traité", from: "Nouvel état")
  click_button("Enregistrer")
end

Quand("la pièce {string} du télédossier {string} passe « Reçue » entre-temps") do |filename, number|
  id = e2e_delivery_id(number)
  delivery = HubApiV1::V2::Delivery.find(id:, siret: e2e_recipient.siret, code_insee: e2e_recipient.code_insee)
  attachment = delivery.data_package.attachments.find { |candidate| candidate.filename == filename }
  HubApiV1.client.receive_attachment(case_id: id, attachment_id: attachment.id)
end

Quand("il le marque reçu") do
  within("#instruction .delivery-instruction__step", text: "Accuser réception") { click_button("Marquer comme reçu") }
end

# Le badge dit déjà « Reçu » : l'absence du bouton n'est pas vide de sens.
Alors("on ne lui propose plus de le marquer reçu") do
  expect(page).to have_css(".fr-badge", text: "Reçu")
  expect(page).to have_no_button("Marquer comme reçu")
end

Quand("il en commence l'instruction") do
  within("#instruction .delivery-instruction__step", text: "Commencer l'instruction") { click_button("Passer en cours") }
end

# L'accusé, lui, est proposé : la page n'est pas vide de propositions, seulement de celle-ci.
Alors("on ne lui propose pas encore d'en commencer l'instruction") do
  expect(page).to have_button("Marquer comme reçu")
  expect(page).to have_no_button("Passer en cours")
end

Alors("on ne lui propose plus d'en commencer l'instruction") do
  expect(page).to have_css(".fr-badge", text: "En cours")
  expect(page).to have_no_button("Passer en cours")
end

# Par la gem, comme le ferait un autre portail : la page de l'agent n'en sait rien.
Quand("{string} passe le télédossier {string} au statut « Traité » entre-temps") do |author, number|
  HubApiV1::V2::Delivery.change_state(id: e2e_delivery_id(number), state: :done, author:,
    message: "Changement du statut à DONE", siret: e2e_recipient.siret, code_insee: e2e_recipient.code_insee)
end

Alors("il apprend que le télédossier a peut-être changé d'état entre-temps") do
  expect(page).to have_css(".fr-alert--error p", exact_text: "Ce changement d'état n'est plus possible : " \
    "le télédossier a peut-être changé d'état entre-temps.")
end

Quand("il finalise le traitement du télédossier avec le message {string}") do |message|
  select("Traité", from: "Nouvel état")
  fill_in("Message à la personne concernée (facultatif)", with: message)
  click_button("Enregistrer")
end

Quand("il finalise le traitement du télédossier en joignant {string}") do |filename|
  select("Traité", from: "Nouvel état")
  attach_file("Pièce jointe (facultatif)", Rails.root.join("spec/fixtures/files", filename))
  click_button("Enregistrer")
end

Étantdonné("l'analyse antivirus refusera le prochain fichier") do
  HubApiV1.client.infect_next_upload
end

Alors("la pièce ajoutée {string} figure au détail") do |filename|
  expect(page).to have_text(filename)
end

Alors("il voit que la pièce a été refusée par l'antivirus") do
  expect(page).to have_text("refusé par l'analyse antivirus")
end

Alors("il voit le télédossier au statut {string}") do |state|
  expect(page).to have_css(".fr-badge", text: state)
end

# L'auteur est publié : l'émetteur du dossier le lit. Le nom exact, donc, pas la seule phrase.
Alors("l'historique porte le changement signé {string}") do |author|
  expect(page).to have_text("#{author} a passé le télédossier")
end

# Fermer appartient à l'émetteur : jamais proposé. Le formulaire doit exister pour que
# l'absence de « Clos » dise quelque chose.
Alors("il ne peut pas clore le télédossier") do
  expect(page).to have_select("Nouvel état")
  expect(page).to have_no_select("Nouvel état", with_options: ["Clos"])
end

Alors("il ne peut pas encore décider du télédossier") do
  expect(page).to have_select("Nouvel état", options: ["Reçu", "En attente de compléments"])
end

# --- Récupération avant décision ---------------------------------------------------------------

Étantdonné("l'API amont sert aussi un télédossier {string} en attente de compléments") do |number|
  HubApiV1.client.add_case(e2e_delivery(number, state: :awaiting_attachments))
end

# Hors de ce portail, la trace n'a pour marque que son auteur, qui n'est pas l'agent connecté.
Étantdonné("l'API amont sert aussi un télédossier {string} dont {string} a téléchargé une pièce depuis le portail V1") do |number, author|
  download = build_v2_event(id: "e2222222-2222-2222-2222-222222222222", event_type: :"attachment.downloaded",
    author:, content: "certificat.pdf")
  HubApiV1.client.add_case(e2e_delivery(number, events: [build_v2_event, download]))
end

Quand("il ouvre directement le télédossier {string}") do |number|
  visit "/teledossiers/#{e2e_delivery_id(number)}"
  mark_page
end

Quand("il télécharge l'archive proposée par l'explication") do
  within("#instruction .fr-alert", text: "Téléchargez une pièce pour faire avancer ce télédossier") { click_link(href: %r{/archive\z}) }
end

Alors("on lui explique que les états {string} attendent une pièce téléchargée") do |states|
  within("#instruction .fr-alert", text: "Téléchargez une pièce pour faire avancer ce télédossier") do
    expect(page).to have_text("Les états #{states} ne sont proposés qu'une fois au moins une pièce jointe du télédossier téléchargée")
    expect(page).to have_link(href: %r{/archive\z})
  end
end

Alors("aucun changement d'état ne lui est proposé") do
  expect(page).to have_css("h1", text: "Télédossier")
  expect(page).to have_no_select("Nouvel état")
  expect(page).to have_no_button("Enregistrer")
end

Alors("il peut décider du télédossier, sans explication") do
  expect(page).to have_select("Nouvel état", with_options: ["En cours", "Refusé", "Traité"])
  expect(page).to have_no_text("Téléchargez une pièce pour faire avancer ce télédossier")
end

Alors("il ne voit pas le télédossier {string} dans la liste") do |number|
  expect(page).to have_css("h1", text: "Les télédossiers de ma structure")
  expect(page).to have_no_link(number)
end

Alors("le télédossier lui reste fermé, explication incluse") do
  expect(page).to have_text("Page introuvable")
  expect(page).to have_no_text("Téléchargez une pièce pour faire avancer ce télédossier")
end

Alors("il est invité à télécharger d'abord une pièce du télédossier pour le passer au statut {string}") do |state|
  expect(page).to have_css(".fr-alert--error p", exact_text: "Ce changement d'état n'est pas encore possible : " \
    "téléchargez d'abord au moins une pièce jointe du télédossier pour le passer au statut « #{state} ».")
end

Alors("il voit le flux nommé {string}") do |name|
  expect(page).to have_text(name)
end

# --- Archive des pièces ------------------------------------------------------------------------

# Deux pièces reçues, dont un `.xml` qui doit partir comme les autres, et une en attente.
E2E_PARTIALLY_RECEIVED_ATTACHMENTS = [
  {id: "d1111111-1111-1111-1111-111111111111", filename: "certificat.pdf"},
  {id: "d2222222-2222-2222-2222-222222222222", filename: "flux.xml", content_type: "application/xml"},
  {id: "d3333333-3333-3333-3333-333333333333", filename: "acte.pdf", state: :pending}
].freeze

# Le décor partiel quand le scénario le sert : ses noms reprennent ceux du dépôt par défaut.
def e2e_archive_attachment(filename)
  @partially_received_attachments&.dig(filename) || e2e_attachment(filename)
end

Étantdonné("l'API amont sert aussi un télédossier {string} dont deux pièces sur trois sont reçues") do |number|
  attachments = E2E_PARTIALLY_RECEIVED_ATTACHMENTS.map { |attributes| build_v2_attachment(attributes) }
  @partially_received_attachments = attachments.index_by(&:filename)
  HubApiV1.client.add_case(e2e_delivery(number, data_package: build_v2_data_package(attachments:)))
end

Étantdonné("l'API amont sert aussi un télédossier {string} dont aucune pièce n'est reçue") do |number|
  HubApiV1.client.add_case(e2e_delivery(number, data_package: build_v2_data_package(
    attachments: [build_v2_attachment(filename: "acte.pdf", state: :pending)]
  )))
end

Alors("la pièce {string} est signalée {string}") do |filename, state|
  expect(page.find("tr", text: filename)).to have_css("p.fr-badge", text: state)
end

# L'archive sous les pièces : l'explication d'un dossier bloqué offre la même.
Quand("il télécharge l'archive {string}") do |label|
  within(".delivery-attachments__archive") { click_link label }
end

# Le nom de l'archive porte la minute du clic, à l'heure de Paris.
Quand("il télécharge l'archive {string} le {string}") do |label, instant|
  travel_to(Time.find_zone("Europe/Paris").strptime(instant, "%d/%m/%Y %H:%M")) do
    within(".delivery-attachments__archive") { click_link label }
  end
end

Alors("il obtient l'archive {string} avec les pièces {string}") do |archive, filenames|
  name = File.basename(archive, ".zip")
  expect_attachment_disposition(archive)
  expect(page.response_headers["content-type"]).to eq("application/zip")
  entries = Zip::File.open_buffer(StringIO.new(page.body.b)).entries
    .map { |entry| [entry.name, entry.get_input_stream.read.b] }
  expect(entries).to eq(filenames.split(", ").map do |filename|
    ["#{name}/#{filename}", HubApiV1::Testing::Factories.attachment_body_for(e2e_archive_attachment(filename))]
  end)
end

Alors("il est prévenu que l'historique est plein") do
  expect(page).to have_css(".fr-alert--warning h2", exact_text: "L'historique de ce télédossier est plein")
end

# Le DSFR désactive un lien en lui ôtant son `href` : rien à cliquer.
Alors("l'archive {string} est grisée") do |label|
  within(".delivery-attachments__archive") do
    expect(page).to have_css("a[aria-disabled='true']:not([href])", exact_text: label)
  end
end

Alors("aucune archive n'est proposée") do
  expect(page).to have_no_css("a[href$='/archive']")
  expect(page).to have_no_text("ZIP")
end

Alors("il voit que l'archive ne peut pas être remise") do
  expect(page.status_code).to eq(409)
  expect(page.response_headers["content-type"]).to start_with("text/html")
  expect(page.response_headers).not_to have_key("content-disposition")
  expect(page).to have_css("h1", text: "L'archive ne peut pas être remise")
end

Quand("il ouvre les abonnements depuis le menu") do
  within("nav.fr-nav") { click_link "Abonnements" }
end

Alors("il ne voit pas les abonnements dans le menu") do
  within("nav.fr-nav") { expect(page).not_to have_link("Abonnements") }
end

Quand("il ouvre directement l'adresse des abonnements") do
  visit "/abonnements"
end

Alors("les abonnements listés sont :") do |table|
  expect(page).to have_css("h1", text: "Les abonnements de ma structure")
  rows = page.all("table tbody tr").map { |row| row.all("td").map { |cell| cell.text.strip } }
  expect(rows).to eq(table.rows)
end

Alors("il obtient une page introuvable") do
  expect(page).to have_text("Page introuvable")
end

# Tiré au hasard, comme dans les specs : aucune chaîne qui ressemble à un secret dans le dépôt.
Étantdonné("l'API amont sert les identifiants de l'abonnement {string}") do |code|
  subscription_id = @subscription_ids.fetch(code)
  @client_id = "SI-#{E2E_SIRET}-00001-#{code}"
  @client_secret = SecureRandom.hex(16)
  HubApiV1.client.add_subscription_credentials(subscription_id:, credentials: build_v2_subscription_credentials(
    client_id: @client_id, client_secret: HubApiV1::Secret.new(@client_secret)
  ))
end

Quand("il ouvre l'abonnement {string} depuis la liste") do |label|
  within("nav.fr-nav") { click_link "Abonnements" }
  within("table") { click_link label }
  # Turbo navigue sans recharger : attendre le détail avant d'y chercher quoi que ce soit.
  expect(page).to have_current_path(%r{\A/abonnements/[^/]+\z})
end

# Un abonnement que l'équipe HubEE vient de valider : inactif, son canal reste à choisir.
Étantdonné("l'API amont sert à sa structure l'abonnement {string} tout juste validé") do |code|
  id = "00000000-0000-4000-8000-000000000006"
  HubApiV1.client.add_subscription(build_v2_subscription(id:, organization: e2e_recipient, data_stream_code: code,
    data_stream_name: "Nouveau flux", read_package: false, read_package_from: nil, access_mode: nil))
  (@subscription_ids ||= {})[code] = id
end

# Depuis la fiche, par le bouton ProConnect du bloc des réglages : le retour ramène au formulaire.
Quand("il ouvre la modification de l'abonnement {string}") do |label|
  step "il ouvre l'abonnement \"#{label}\" depuis la liste"
  # Titré « Activer l'abonnement » pour un abonnement jamais activé.
  settings = %(//section[h2[normalize-space(.)="Réglages de l'abonnement" or normalize-space(.)="Activer l'abonnement"]])
  within(:xpath, settings) { click_button "S'identifier avec ProConnect" }
  follow_proconnect_relays
  expect(page).to have_current_path(%r{\A/abonnements/[^/]+/modifier\z})
end

Quand("il ouvre directement la modification de l'abonnement {string}") do |code|
  visit "/abonnements/#{@subscription_ids.fetch(code)}/modifier"
end

Quand("il choisit une activation dans {int} jours") do |days|
  choose "Active à partir du", allow_label_click: true
  fill_in "Date d'activation", with: days.days.from_now.to_date.iso8601
end

Alors("la fiche montre l'état {string} et l'accès {string}") do |activity, access_mode|
  expect(page).to have_current_path(%r{\A/abonnements/[^/]+\z})
  expect(page).to have_xpath("//dt[normalize-space(.)='État']/following-sibling::dd[1]", text: activity)
  expect(page).to have_xpath("//dt[normalize-space(.)='Accès']/following-sibling::dd[1]", text: access_mode)
end

Alors("l'abonnement {string} est listé en activation dans {int} jours") do |label, days|
  expect(page).to have_text("L'activation est planifiée le")
  within("nav.fr-nav") { click_link "Abonnements" }
  row = page.find("table tbody tr", text: label)
  expect(row).to have_text("Activation le #{I18n.l(days.days.from_now.to_date, format: :day)}")
end

# Un refus du navigateur, tel que l'API du presse-papiers le rend : une promesse rejetée.
Quand("son navigateur refuse la copie") do
  page.execute_script(<<~JS)
    Object.defineProperty(navigator, "clipboard", {
      value: {writeText: () => Promise.reject(new DOMException("Refusé", "NotAllowedError"))}
    })
  JS
end

Alors("il voit les identifiants masqués, jamais en entier") do
  within("#subscription-credentials") do
    expect(page).to have_css("dl dd code", text: "#{@client_id.first(4)}••••••••")
    expect(page).to have_css("dl dd code", text: "#{@client_secret.first(4)}••••••••")
    # Des données affichées : aucun champ où le clavier s'arrêterait.
    expect(page).to have_no_css("input")
    expect(page).to have_no_text(@client_id)
    expect(page).to have_no_text(@client_secret)
    # Aucune issue de copie avant le clic.
    expect(page).to have_no_text("Copié dans le presse-papiers.")
    expect(page).to have_no_text("La copie n'a pas fonctionné.")
  end
end

# Le presse-papiers réel du navigateur, relu avec la permission que Chrome réserve à la lecture.
module ClipboardWorld
  def clipboard_text
    page.driver.browser.execute_cdp("Browser.grantPermissions",
      permissions: ["clipboardReadWrite", "clipboardSanitizedWrite"], origin: Capybara.current_session.server.base_url)
    page.evaluate_async_script("navigator.clipboard.readText().then(arguments[0])")
  end
end
World(ClipboardWorld)

Alors("le secret entier est dans son presse-papiers") do
  expect(clipboard_text).to eq(@client_secret)
end

Alors("l'identifiant client entier est dans son presse-papiers") do
  expect(clipboard_text).to eq(@client_id)
end

# La confirmation là où l'œil regarde, le temps de la lire.
Alors("le bouton {string} confirme la copie, puis revient à son libellé") do |label|
  expect(page).to have_button(label.sub("Copier", "Copié"), class: "fr-icon-check-line")
  expect(page).to have_button(label, class: "fr-icon-clipboard-line", wait: 5)
end

# Le DSFR espace le premier message d'un champ (1rem), et la liste des identifiants reprend cet
# espacement : un message affiché qui ne serait pas le premier de sa zone perdrait cette marge.
Alors("le message est espacé de l'identifiant comme un message de champ DSFR") do
  message = page.find("#subscription-credentials .fr-messages-group .fr-message")
  expect(page.evaluate_script("getComputedStyle(arguments[0]).marginTop", message)).to eq("16px")
end

Alors("il ne lit qu'une fois {string}") do |text|
  expect(page).to have_text(text, count: 1)
end

Alors("il lit {string}") do |text|
  expect(page).to have_text(text)
end

Alors("il ne lit pas {string}") do |text|
  expect(page).to have_no_text(text)
end

# --- Agents ------------------------------------------------------------------------------------

Étantdonné("un collègue membre habilité sur le flux {string}") do |code|
  colleague = create(:agent, first_name: "Alice", last_name: "Bernard")
  create(:membership, agent: colleague, data_stream_codes: [code],
    organization_link: Membership.find_by!(agent: @agent).organization_link)
end

Étantdonné("un collègue désactivé, membre habilité sur le flux {string}") do |code|
  colleague = create(:agent, first_name: "Camille", last_name: "Durand")
  create(:membership, agent: colleague, data_stream_codes: [code], active: false,
    organization_link: Membership.find_by!(agent: @agent).organization_link)
end

Quand("il ouvre les agents depuis le menu") do
  within("nav.fr-nav") { click_link "Agents" }
end

Alors("il ne voit pas les agents dans le menu") do
  within("nav.fr-nav") { expect(page).not_to have_link("Agents") }
end

Quand("il ouvre directement l'adresse des agents") do
  visit "/agents"
end

# Les colonnes qui disent l'accès. « à sa connexion » : la date que le portail vient de poser
# pour l'agent connecté, qu'aucun tableau ne peut écrire d'avance.
Alors("les agents listés sont :") do |table|
  expect(page).to have_css("h1", text: "Les agents de ma structure")
  signed_in_at = I18n.l(Membership.find_by!(agent: @agent).last_signed_in_at, format: :long)
  expected = table.rows.map { |row| row.map { |cell| (cell == "à sa connexion") ? signed_in_at : cell } }
  rows = page.all("table tbody tr").map { |row| row.all("td").map { |cell| cell.text.squish }.values_at(0, 5, 6, 7) }
  expect(rows).to eq(expected)
end

# Un élément positionné en absolu dans une cellule (un libellé masqué) peut échapper au conteneur qui défile.
Alors("le tableau des agents défile seul, sans élargir la page") do
  expect(page).to have_css("h1", text: "Les agents de ma structure")
  widths = page.evaluate_script(<<~JS)
    (() => {
      const container = document.querySelector(".fr-table__container");
      return {page: document.documentElement.scrollWidth, window: window.innerWidth,
        table: container.scrollWidth, container: container.clientWidth};
    })()
  JS
  expect(widths["page"]).to be <= widths["window"]
  expect(widths["table"]).to be > widths["container"]
end

# L'infobulle reste dans la page, masquée : le DSFR ne fait que l'afficher.
Alors("les droits de chaque rôle sont repliés") do
  expect(page).to have_css("#membership-role-rights[role='tooltip']", visible: :hidden)
  expect(page).to have_no_css("#membership-role-rights")
end

Alors("il lit les droits de chaque rôle") do
  expect(page).to have_css("#membership-role-rights[role='tooltip']",
    exact_text: "Membre : gère les télédossiers des démarches sur lesquelles il est habilité.\n" \
      "Administrateur local : gère les agents et les abonnements de la structure, et les télédossiers des " \
      "démarches sur lesquelles il est habilité.")
end

Quand("il appuie sur Échap") do
  page.send_keys(:escape)
end

Quand("il passe au clavier de « Ajouter un agent » au bouton {string}") do |label|
  find_link("Ajouter un agent").send_keys(:tab)
  expect(page.active_element).to match_css("button", exact_text: label)
end

Quand("il ouvre directement l'adresse d'ajout d'un agent") do
  visit "/agents/nouveau"
end

Quand("il saisit {string} dans {string}") do |value, label|
  fill_in label, with: value
end

# Le DSFR masque la case derrière son libellé : dans Chrome, on clique sur celui-ci.
Quand("il coche {string}") do |label|
  check label, allow_label_click: true
end

Quand("il choisit {string}") do |label|
  choose label, allow_label_click: true
end

# Le libellé, seul visible d'une case ou d'un bouton DSFR, disparaît avec eux.
Alors(/^il ne voit pas (?:la case|le choix) "([^"]*)"$/) do |label|
  expect(page).not_to have_css("label", text: label)
end

Alors("le choix {string} est retenu") do |label|
  expect(page).to have_field(label, type: "radio", checked: true, visible: :all)
end

# L'état se lit sur la case, que le DSFR masque derrière son libellé ; cochée ou non, elle reste modifiable.
Alors("la case {string} est cochée") do |label|
  expect(page).to have_field(label, checked: true, disabled: false, visible: :all)
end

Alors("la case {string} est décochée") do |label|
  expect(page).to have_field(label, checked: false, disabled: false, visible: :all)
end

# Lu en base : la liste montre les flux portail d'un administrateur local sans habilitation, sans le
# distinguer d'un administrateur restreint à ces mêmes flux.
Alors("{string} est enregistré administrateur local sans habilitation") do |email|
  expect(page).to have_css("table tbody td", text: email)
  expect(Membership.joins(:agent).find_by!(agents: {email:}))
    .to have_attributes(role: "local_administrator", data_stream_codes: [])
end

# Verrouillée : le bouton ProConnect, sans lien vers le formulaire.
Alors("la fiche de Alice Bernard ne propose pas de la modifier") do
  expect(page).to have_css("h1", exact_text: "Alice Bernard")
  expect(page).to have_button("S'identifier avec ProConnect")
  expect(page).to have_no_link("Modifier")
end

# Lu en base : la fiche ne dit pas les flux sans leur nom.
Alors("Alice Bernard est enregistrée désactivée, juriste, habilitée sur {string} et {string}") do |first, second|
  expect(page).to have_css("h1", exact_text: "Alice Bernard")
  expect(page).to have_text(/Accès au portail\s+Désactivé/)
  expect(Membership.joins(:agent).find_by!(agents: {first_name: "Alice", last_name: "Bernard"}))
    .to have_attributes(active: false, job_title: "Juriste", data_stream_codes: contain_exactly(first, second))
end

Alors("Camille Durand est enregistré actif") do
  expect(page).to have_css("h1", exact_text: "Camille Durand")
  expect(page).to have_text(/Accès au portail\s+Actif/)
  expect(Membership.joins(:agent).find_by!(agents: {first_name: "Camille", last_name: "Durand"})).to be_active
end

Alors("il est enregistré habilité sur {string} et {string}") do |first, second|
  expect(Membership.joins(:agent).find_by!(agents: {first_name: "Alex", last_name: "Martin"}))
    .to have_attributes(role: "local_administrator", data_stream_codes: contain_exactly(first, second))
end

Alors("sa fiche porte le numéro {string}") do |number|
  expect(page).to have_css("h1", exact_text: "Alex Martin")
  expect(page).to have_css("dd", exact_text: number)
end

Quand("il ouvre directement la fiche du collègue") do
  colleague = Membership.joins(:agent).find_by!(agents: {first_name: "Alice"})
  visit "/agents/#{colleague.id}"
end

Quand("il ouvre directement la modification du collègue") do
  colleague = Membership.joins(:agent).find_by!(agents: {first_name: "Alice"})
  visit "/agents/#{colleague.id}/modifier"
end

Alors("la liste des agents porte l'adresse {string}") do |email|
  expect(page).to have_css("h1", text: "Les agents de ma structure")
  expect(page).to have_css("table tbody td", text: email)
end

Quand("il clique sur le lien {string}") do |label|
  click_link label
end

Quand("il revient en arrière dans son navigateur") do
  page.go_back
end

# Le retour arrière vise l'adresse du POST : sans copie gardée par Turbo, la page est redemandée, et
# cette adresse ramène au bloc des identifiants.
Alors("il est sur l'abonnement, au bloc des identifiants") do
  expect(page).to have_css("section#identifiants")
  expect(page).to have_current_path(%r{\A/abonnements/[^/]+\z})
end

# Le secret entier ne s'affiche jamais : on le cherche aussi dans le code de la page, où le bouton de
# copie le porte.
Alors("le secret n'est nulle part dans la page") do
  expect(page).to have_no_css("[data-clipboard-text-value='#{@client_secret}']", visible: :all)
  expect(page.html).not_to include(@client_secret)
end

Alors("le jour d'activation est grisé") do
  expect(page).to have_field("Date d'activation", disabled: true)
end

Alors("le jour d'activation se saisit") do
  expect(page).to have_field("Date d'activation", disabled: false)
end

# La fiche d'un abonnement API porte deux boutons ProConnect : celui des identifiants, et celui des réglages.
Quand("il clique sur {string} du bloc des identifiants") do |label|
  within("section#identifiants") { click_button label }
end

# Les autres abonnements servis ne préviennent personne : celui-ci écrit à une adresse, à chaque télédossier.
Étantdonné("l'API amont sert à sa structure l'abonnement {string} qui prévient {string}") do |code, address|
  id = "00000000-0000-4000-8000-000000000007"
  HubApiV1.client.add_subscription(build_v2_subscription_detail(
    subscription: build_v2_subscription(id:, organization: e2e_recipient, data_stream_code: code,
      data_stream_name: "Flux à courriels"),
    delivery_email_configuration: build_v2_delivery_email_configuration(frequency: :per_delivery, recipients: [address])
  ))
end

Étantdonné("un collègue {string} est habilité sur le flux {string}") do |email, code|
  create(:membership, agent: create(:agent, email:), organization_link: OrganizationLink.find_by!(siret: E2E_SIRET),
    data_stream_codes: [code])
end

Quand("il saisit l'adresse {string} puis Entrée") do |address|
  find_field("Ajouter une adresse").set(address).send_keys(:enter)
end

# Le bouton du tag porte l'adresse dans son libellé accessible.
Quand("il retire l'adresse {string}") do |address|
  find("button.fr-tag--dismiss[aria-label='Retirer #{address}']").click
end

# Un vrai collage : le presse-papiers du navigateur, rempli avec la permission que Chrome exige.
Quand("il colle les adresses {string}") do |addresses|
  page.driver.browser.execute_cdp("Browser.grantPermissions",
    permissions: ["clipboardReadWrite", "clipboardSanitizedWrite"], origin: Capybara.current_session.server.base_url)
  page.evaluate_async_script("navigator.clipboard.writeText(arguments[0]).then(arguments[1])", addresses)
  find_field("Ajouter une adresse").send_keys([shortcut_key, "v"])
end

# Au clavier, puis Tab : c'est la sortie du champ qui le rejuge. Un retour arrière par caractère : sous macOS,
# Chrome sans interface ne sélectionne pas tout le champ par raccourci.
Quand("il vide le champ des adresses") do
  field = find_field("Ajouter une adresse")
  field.send_keys(*Array.new(field.value.length, :backspace), :tab)
end

# L'onglet ouvert prend le focus de la fenêtre ; le champ, lui, reste l'élément actif de la page.
Quand("il tape {string}, passe sur un autre onglet et revient, puis tape {string} et Entrée") do |start, rest|
  field = find_field("Ajouter une adresse")
  field.send_keys(start)
  original = current_window
  other = open_new_window(:tab)
  switch_to_window(other)
  other.close
  switch_to_window(original)
  field.send_keys(rest, :enter)
end

# Les touches dont le nom américain diffère du caractère AZERTY sont envoyées telles qu'un pilote les
# nomme sous Xwayland en disposition française : le texte reste le bon, le nom de la touche non.
AZERTY_KEYS = {
  "m" => {key: ";", code: "Semicolon", windowsVirtualKeyCode: 186},
  ";" => {key: ",", code: "Comma", windowsVirtualKeyCode: 188}
}.freeze

Quand("il tape {string} sur un clavier AZERTY") do |text|
  field = find_field("Ajouter une adresse")
  field.click
  text.each_char do |char|
    next field.send_keys(char) unless (keys = AZERTY_KEYS[char])

    page.driver.browser.execute_cdp("Input.dispatchKeyEvent", type: "keyDown", text: char, unmodifiedText: char, **keys)
    page.driver.browser.execute_cdp("Input.dispatchKeyEvent", type: "keyUp", **keys)
  end
end

Quand("il tape {string} et choisit la suggestion {string}") do |typed, address|
  find_field("Ajouter une adresse").send_keys(typed)
  find("[role='listbox'] [role='option']", exact_text: address).click
end

# Les tags affichés et les adresses qui partiront : un tag retiré ne doit rien laisser derrière lui.
Alors("les adresses retenues sont {string}") do |addresses|
  expect(page).to have_css("ul[aria-label='Adresses retenues'] .fr-tag", count: addresses.split(", ").size)
  expect(page.all("ul[aria-label='Adresses retenues'] .fr-tag").map(&:text)).to eq(addresses.split(", "))
  expect(page.all("ul[aria-label='Adresses retenues'] input[type='hidden']", visible: :all).map(&:value))
    .to eq(addresses.split(", "))
  expect(find_field("Ajouter une adresse").value).to eq("")
end

Alors("l'ajout est annoncé {string}") do |text|
  expect(page).to have_css(".fr-sr-only[aria-live='polite']", exact_text: text, visible: :all)
end

Alors("le champ des adresses contient {string}") do |text|
  expect(page).to have_field("Ajouter une adresse", with: text)
end

Alors("la fiche liste les destinataires {string}") do |addresses|
  expect(page).to have_current_path(%r{\A/abonnements/[^/]+\z})
  # Au-delà de trois, les adresses sont repliées : toutes comptent.
  expect(page.all("#subscription-recipients li", visible: :all).map { it.text(:all) }).to eq(addresses.split(", "))
end

# Le référentiel de hub-api fait l'existence et le nom d'un éditeur ; la correspondance, en base, dit quelles
# démarches il sert. « Solution interne » n'y figure pas : elle est toujours proposée.
Étantdonné("le référentiel compte l'éditeur {string}, qui sert le flux {string}, l'éditeur {string} et la solution interne") do |name, code, other|
  {name => "35142130000036", other => "38461703100057"}.each do |editor, siret|
    HubApiV1.client.add_organization(build_organization_record(type: "EDT", siret:, branch_code: "00001", name: editor))
  end
  HubApiV1.client.add_organization(build_organization_record(type: "EDT", siret: Portail::Editor::INTERNAL_SOLUTION_SIRET,
    branch_code: Portail::Editor::INTERNAL_SOLUTION_INSEE_CODE, name: "Solution interne"))
  create(:editor_data_stream, editor_siret: "35142130000036", editor_insee_code: "00001", data_stream_code: code)
end

Quand("il choisit l'éditeur {string}") do |name|
  select name, from: "Éditeur délégué"
end

Alors("les éditeurs proposés sont {string}") do |names|
  expect(page.all("select#subscription_editor option:not([value=''])").map(&:text)).to eq(names.split(", "))
end

Alors("le champ éditeur est affiché") do
  expect(page).to have_select("Éditeur délégué")
end

Alors("le champ éditeur est masqué") do
  expect(page).to have_no_select("Éditeur délégué")
end

Alors("la fiche montre l'éditeur délégué {string}") do |name|
  expect(page).to have_current_path(%r{\A/abonnements/[^/]+\z})
  expect(page).to have_xpath(%(//section[h2[normalize-space(.)="Éditeur délégué"]]), text: name)
end

Alors("les adresses sont affichées") do
  expect(page).to have_field("Ajouter une adresse")
end

Alors("les adresses sont masquées") do
  expect(page).to have_no_field("Ajouter une adresse")
end

# La fenêtre d'attente (scénarios @javascript). L'amont bouchonné tarde comme une grosse pièce :
# le portail lit tout le contenu avant d'en envoyer le premier octet.
Étantdonné("l'API amont met {int} secondes à remettre une pièce") do |seconds|
  allow(Portail::HubAPI::Attachments).to receive(:download).and_wrap_original do |original, **arguments|
    sleep seconds
    original.call(**arguments)
  end
end

# Cookie perdu ou bloqué : la fenêtre reste ouverte jusqu'au délai de secours.
Étantdonné("le signal de départ ne parvient pas à la page") do
  allow_any_instance_of(Portail::AttachmentsController).to receive(:signal_download_start)
end

# Chrome piloté gèle la page tant que le fichier n'est pas parti : l'étape suivante ne la voit
# qu'après. La page note donc chaque étape que la fenêtre affiche, ouverte.
Quand("la page note les étapes de la fenêtre d'attente") do
  page.execute_script(<<~JS)
    window.downloadWaitSteps = []
    const dialog = document.getElementById("download-wait")
    const text = (target) => dialog.querySelector(`[data-download-wait-target='${target}']`).textContent
    new MutationObserver(() => {
      const seen = `${text("stepState")} : ${text("stepTitle")}`
      if (dialog.open && window.downloadWaitSteps.at(-1) !== seen) window.downloadWaitSteps.push(seen)
    }).observe(dialog, {subtree: true, childList: true, characterData: true, attributes: true})
  JS
end

Alors("la fenêtre a montré {string} puis {string}") do |first, second|
  expect(page.evaluate_script("window.downloadWaitSteps")).to eq([first, second])
end

Étantdonné("le délai de secours de la fenêtre d'attente est de {int} secondes") do |seconds|
  stub_const("Portail::DownloadWaitHelper::FALLBACK_MINIMUM", seconds.seconds)
end

Alors("la fenêtre {string} s'ouvre à l'étape {string}") do |title, step|
  within("dialog#download-wait[open]", wait: 6) do
    expect(page).to have_css("h2", text: title)
    expect(page).to have_css(".fr-stepper__title", text: step)
  end
end

# La fenêtre s'ouvre au début de l'attente : aucune étape sautée.
Alors("elle en est à l'étape {int} sur {int}") do |current, total|
  expect(page).to have_css("dialog#download-wait[open] .fr-stepper__state", text: "Étape #{current} sur #{total}")
end

Alors("elle annonce une durée prévue") do
  expect(page).to have_css("dialog#download-wait[open]", text: "durée prévue : moins d'une minute")
end

# Un second clic ferait abandonner le premier téléchargement, dont l'amont a déjà écrit la trace.
# Le bouton Fermer n'apparaît qu'au délai de secours.
Alors("elle ne propose pas encore de la fermer") do
  within("dialog#download-wait[open]") { expect(page).to have_no_button("Fermer", wait: 0) }
end

Alors("les autres téléchargements sont suspendus pendant la préparation") do
  expect(page).to have_no_css("a[data-download-wait-target='link'][href]", visible: :all)
  expect(page).to have_css("a[data-download-wait-target='link'][aria-disabled='true']", visible: :all, minimum: 2)
end

Alors("la fenêtre d'attente se ferme d'elle-même") do
  expect(page).to have_no_css("dialog#download-wait[open]", wait: 10)
end

# Le délai d'ouverture passé, sans fenêtre : le fichier est parti avant.
Alors("aucune fenêtre d'attente ne s'ouvre") do
  sleep Portail::DownloadWaitHelper::OPEN_DELAY + 1.second
  expect(page).to have_no_css("dialog#download-wait[open]", wait: 0)
end

Alors("aucune fenêtre d'attente n'est ouverte") do
  expect(page).to have_no_css("dialog#download-wait[open]")
end

Alors("la pièce {string} est à nouveau téléchargeable") do |filename|
  within("tr", text: filename) do
    expect(page).to have_link("Télécharger", href: %r{/pieces/[^?]+\z}, wait: 10)
  end
end

Alors("la fenêtre lui dit de vérifier ses téléchargements") do
  within("dialog#download-wait[open]", wait: 10) do
    expect(page).to have_css("h2", text: "Vérifiez vos téléchargements", wait: 10)
    expect(page).to have_button("Fermer")
  end
end

Quand("il ferme la fenêtre d'attente") do
  within("dialog#download-wait[open]") { click_button "Fermer" }
end

Quand("il ouvre la pièce {string} dans un nouvel onglet") do |filename|
  within("tr", text: filename) { find_link("Télécharger").click(shortcut_key) }
end

Alors("l'explication du téléchargement attendu a disparu") do
  expect(page).to have_no_text("Téléchargez une pièce pour faire avancer ce télédossier")
end

# Une marque posée dans la page survit à un rafraîchissement Turbo, pas à un rechargement.
Alors("la page ne s'est pas rechargée") do
  expect(page.evaluate_script("window.portailPageMark")).to eq("posée")
end

Étantdonné("l'API amont sert aussi un télédossier {string} à {int} événements") do |number, count|
  events = Array.new(count) do |position|
    build_v2_event(id: format("e0000000-0000-4000-8000-%012d", position + 1), created_at: (count - position).hours.ago)
  end
  HubApiV1.client.add_case(e2e_delivery(number, events:))
end

Alors("l'historique de {int} événements est annoncé presque plein") do |count|
  expect(page).to have_css(".fr-alert--warning h2", text: "L'historique de ce télédossier est presque plein", wait: 10)
  expect(page).to have_css(".fr-alert--warning", text: "Il compte #{count} événements")
end

Alors("la pièce {string} est grisée") do |filename|
  within("tr", text: filename) { expect(page).to have_css("a[aria-disabled='true']:not([href])", text: "Télécharger") }
end

Quand("il ouvre les autres états") do
  expect(page).to have_no_css("dialog#download-wait[open]", wait: 10)
  within("#instruction") { find(".fr-accordion__btn").click }
end

Quand("il choisit l'état {string} et écrit {string}") do |state, message|
  within("#delivery-state-form") do
    select state, from: "Nouvel état"
    fill_in "Message à la personne concernée (facultatif)", with: message
  end
end

Alors("l'état {string} et le message {string} sont toujours là") do |state, message|
  within("#delivery-state-form") do
    expect(page).to have_select("Nouvel état", selected: state)
    expect(page).to have_field("Message à la personne concernée (facultatif)", with: message)
  end
end

# Sous Chrome seulement : rack_test n'exécute aucun script.
def mark_page
  return if Capybara.current_driver == :rack_test

  expect(page).to have_css("h1", text: "Télédossier")
  page.execute_script("window.portailPageMark = 'posée'")
end

Alors("son titre a le focus") do
  expect(page).to have_css("dialog#download-wait[open] #download-wait-title:focus")
end

Alors("le lien de la pièce {string} a de nouveau le focus") do |filename|
  within("tr", text: filename) { expect(page).to have_css("a[href]:focus", text: "Télécharger") }
end

# La pièce téléchargée débloque les décisions : la liste suit, même dans un champ déjà touché.
Alors("les états débloqués par le téléchargement lui sont proposés") do
  within("#delivery-state-form") { expect(page).to have_select("Nouvel état", with_options: ["Traité"]) }
end

# Le DSFR garde la main sur l'accordéon après la relecture.
Alors("il peut encore refermer puis rouvrir les autres états") do
  within("#instruction") do
    find(".fr-accordion__btn").click
    expect(page).to have_no_select("Nouvel état")
    find(".fr-accordion__btn").click
    expect(page).to have_select("Nouvel état", selected: "En attente de compléments")
  end
end

Quand("il enregistre le changement d'état") do
  within("#delivery-state-form") { click_button "Enregistrer" }
  expect(page).to have_text("L'état du télédossier a été modifié")
end

Alors("le formulaire d'état est toujours proposé") do
  expect(page).to have_field("Message à la personne concernée (facultatif)", visible: :all)
end

Alors("le message {string} n'est plus dans le formulaire") do |message|
  expect(page).to have_no_field(with: message, visible: :all)
end
