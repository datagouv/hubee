# frozen_string_literal: true

require "rails_helper"

# Le contrat d'affichage des champs, éprouvé sur la liste et le détail : c'est cette parité
# que le helper achète.
RSpec.describe Portail::DeliveriesHelper, type: :helper do
  describe "#delivery_state" do
    # Deux états : un libellé codé en dur passerait un test à une seule valeur.
    it "translates each state into its own French label" do
      expect(helper.delivery_state(build(:portail_delivery, state: "acknowledged"))).to eq("Reçu")
      expect(helper.delivery_state(build(:portail_delivery, state: "done"))).to eq("Traité")
    end

    it "falls back to a dash for a state the upstream added without us" do
      expect(helper.delivery_state(build(:portail_delivery, state: "inconnu"))).to eq("—")
    end
  end

  describe "#delivery_state_label" do
    # Sans ce repli, I18n résout la clé tronquée vers son parent : le Hash entier des libellés.
    it "falls back to a dash for a missing state" do
      expect(helper.delivery_state_label(nil)).to eq("—")
      expect(helper.delivery_state_label("")).to eq("—")
    end

    # Supervisé par HubEE : l'état n'a pas de libellé sur le portail, seulement le repli neutre.
    it "falls back to a dash for the hidden integration error state" do
      expect(helper.delivery_state_label("integration_error")).to eq("—")
    end
  end

  describe "#delivery_transmitted_at and #delivery_updated_at" do
    # Deux dates distinctes : chaque champ doit rendre la sienne.
    it "writes each date in full" do
      delivery = build(:portail_delivery,
        transmitted_at: Time.zone.local(2026, 8, 20, 14, 30),
        updated_at: Time.zone.local(2026, 9, 1, 9, 5))

      expect(helper.delivery_transmitted_at(delivery)).to eq("jeudi 20 août 2026 14h30")
      expect(helper.delivery_updated_at(delivery)).to eq("mardi 01 septembre 2026 09h05")
    end

    it "falls back to a dash for every date the upstream may leave empty" do
      delivery = build(:portail_delivery, transmitted_at: nil, updated_at: nil)

      expect(helper.delivery_transmitted_at(delivery)).to eq("—")
      expect(helper.delivery_updated_at(delivery)).to eq("—")
    end
  end

  describe "#delivery_list_time" do
    # Format court : la liste tient sans défilement, à côté du menu des états.
    it "writes the day and the time in short" do
      expect(helper.delivery_list_time(Time.zone.local(2026, 8, 20, 14, 30))).to eq("20/08/2026 14h30")
    end

    it "falls back to a dash when the upstream leaves the date empty" do
      expect(helper.delivery_list_time(nil)).to eq("—")
    end
  end

  describe "#delivery_applicant_lines" do
    {
      "a full name and an email" => {fields: {}, lines: ["George DUBOIS", "g.dubois@example.com"]},
      "a first name and an email" => {fields: {last_name: nil}, lines: ["George", "g.dubois@example.com"]},
      "a last name and an email" => {fields: {first_name: ""}, lines: ["DUBOIS", "g.dubois@example.com"]},
      "a name without email" => {fields: {email: nil}, lines: ["George DUBOIS"]},
      "a name and a blank email" => {fields: {email: " "}, lines: ["George DUBOIS"]},
      "an email without name" => {fields: {first_name: nil, last_name: nil}, lines: ["g.dubois@example.com"]},
      "an email and a blank name" => {fields: {first_name: " ", last_name: ""}, lines: ["g.dubois@example.com"]},
      "blank fields only" => {fields: {first_name: " ", last_name: "", email: " "}, lines: ["Non communiqué"]}
    }.each do |applicant, setup|
      it "renders #{setup[:lines].join(" then ")} for an applicant with #{applicant}" do
        delivery = build(:portail_delivery, applicant: build(:portail_applicant, **setup[:fields]))

        expect(helper.delivery_applicant_lines(delivery)).to eq(setup[:lines])
      end
    end

    it "says the applicant is not provided when the upstream serves none" do
      expect(helper.delivery_applicant_lines(build(:portail_delivery, applicant: nil))).to eq(["Non communiqué"])
    end
  end

  describe "#data_stream_name" do
    # Les listes et les filtres répètent le flux d'une ligne à l'autre : le nom seul y suffit.
    it "names the data stream alone, the code standing in for a missing name" do
      expect(helper.data_stream_name("CERTDC", "Certificat de décès électronique")).to eq("Certificat de décès électronique")
      expect(helper.data_stream_name("AEC", nil)).to eq("AEC")
    end
  end

  describe "#data_stream_label" do
    # Le libellé identifie le flux, le code reste : c'est lui qui sert au support.
    it "names the data stream, code kept after a dash" do
      expect(helper.data_stream_label("CERTDC", "Certificat de décès électronique"))
        .to eq("Certificat de décès électronique – CERTDC")
    end

    # Un flux sans nom connu, ou un flux qui ne se lit pas : la ligne reste identifiable. Un nom
    # blanc n'arrive jamais ici, la liste d'abonnements ne le projette pas.
    it "falls back to the code alone when no name is known" do
      expect(helper.data_stream_label("AEC", nil)).to eq("AEC")
    end
  end

  describe "#delivery_state_badge" do
    it "colours each badge from its own state" do
      done = helper.delivery_state_badge(build(:portail_delivery, state: "done"))
      refused = helper.delivery_state_badge(build(:portail_delivery, state: "refused"))

      expect(Capybara.string(done)).to have_css("p.fr-badge.fr-badge--success", text: "Traité")
      expect(Capybara.string(refused)).to have_css("p.fr-badge.fr-badge--error", text: "Refusé")
    end

    # Neutre par décision, pas par oubli.
    it "leaves a closed delivery neutral" do
      badge = helper.delivery_state_badge(build(:portail_delivery, state: "closed"))

      expect(Capybara.string(badge)).to have_css("p.fr-badge", text: "Clos")
      expect(badge).not_to include("fr-badge--")
    end

    it "falls back to a neutral badge for a state the upstream added without us" do
      badge = helper.delivery_state_badge(build(:portail_delivery, state: "inconnu"))

      expect(Capybara.string(badge)).to have_css("p.fr-badge", text: "—")
    end

    # Le détail d'un télédossier ouverte par son URL dans cet état tombe sur le même repli.
    it "falls back to a neutral badge for the hidden integration error state" do
      badge = helper.delivery_state_badge(build(:portail_delivery, state: "integration_error"))

      expect(Capybara.string(badge)).to have_css("p.fr-badge", text: "—")
      expect(badge).not_to include("fr-badge--")
    end
  end

  describe "#delivery_attachment_access" do
    let(:delivery) { build(:portail_delivery, id: "94b1b09d-b47f-4480-9b48-93b8b36108f2") }

    # Le seul cas qui remet un contenu : une pièce reçue, portée par un télédossier. Le lien est
    # l'affordance, sans badge à côté ; RGAA : le nom accessible commence par le texte visible et
    # finit par la pièce. Aucun détail : le nom du fichier dit déjà son extension, la taille a sa
    # colonne.
    it "links to the download of a received deposit piece, named after the piece" do
      link = helper.delivery_attachment_access(build(:portail_attachment, filename: "recue.pdf"), delivery)

      page = Capybara.string(link)
      expect(page).to have_link("Télécharger",
        href: "/teledossiers/94b1b09d-b47f-4480-9b48-93b8b36108f2/pieces/a1111111-1111-1111-1111-111111111111")
      expect(page).to have_link(exact_text: "Télécharger, recue.pdf")
      # Sans détail, l'icône n'a plus à réserver sa ligne : réalignée comme celle de l'archive.
      expect(page).to have_css("a.fr-link.fr-link--download.delivery-download-link[data-turbo='false']")
      expect(page).to have_css("a span.fr-sr-only", exact_text: ", recue.pdf")
      expect(page).to have_no_css(".fr-link__detail")
      expect(page).to have_no_css("a[aria-label]")
      expect(page).to have_no_css("a.fr-btn")
      expect(page).to have_no_css("p.fr-badge")
      # Surtout pas `download` : le navigateur enregistrerait la réponse quelle qu'elle soit, et
      # une page d'erreur finirait en fichier HTML sur le disque de l'agent.
      expect(page).to have_no_css("a[download]")
    end

    # RGAA : sans ça, le nom accessible du lien s'arrête à « Télécharger », identique à celui de
    # toutes les autres pièces. Le repli est celui du fichier remis et de la trace.
    it "names a piece the partner did not name after the shared fallback" do
      link = helper.delivery_attachment_access(build(:portail_attachment, filename: ""), delivery)

      expect(Capybara.string(link)).to have_link(exact_text: "Télécharger, piece")
    end

    # Le nom vient du partenaire : il se lit comme du texte, jamais comme du balisage.
    it "escapes the piece name in the accessible name" do
      link = helper.delivery_attachment_access(
        build(:portail_attachment, filename: "<img src=x onerror=alert(1)>.pdf"), delivery
      )

      page = Capybara.string(link)
      expect(page).to have_link(exact_text: "Télécharger, <img src=x onerror=alert(1)>.pdf")
      expect(page).to have_no_css("img")
    end

    it "shows the state of a deposit piece that is not received, as the reason" do
      badge = helper.delivery_attachment_access(build(:portail_attachment, state: "corrupted"), delivery)

      expect(Capybara.string(badge)).to have_css("p.fr-badge.fr-badge--sm.fr-badge--error", text: "Corrompue")
      expect(Capybara.string(badge)).to have_no_link
    end

    # Le clic ouvre la fenêtre d'attente si la préparation tarde : le lien dit ce qu'elle annoncera.
    it "wires an active link to the waiting dialog" do
      link = helper.delivery_attachment_access(build(:portail_attachment, filename: "recue.pdf"), delivery)

      expect(Capybara.string(link)).to have_css(
        "a[data-action='click->download-wait#start'][data-download-wait-target='link']" \
        "[data-download-wait-kind-param='piece'][data-download-wait-name-param='recue.pdf']" \
        "[data-download-wait-range-param=\"moins d'une minute\"][data-turbo='false']"
      )
    end

    # Le DSFR désactive un lien en lui ôtant son `href` ; le nom accessible reste celui de la pièce.
    it "renders a disabled link, named after the piece, when the history is nearly full" do
      full = build(:portail_delivery, events: build_list(:portail_event, 55))

      page = Capybara.string(helper.delivery_attachment_access(build(:portail_attachment, filename: "recue.pdf"), full))

      expect(page).to have_css("a.fr-link.fr-link--download.delivery-download-link[role='link'][aria-disabled='true']:not([href])")
      expect(page).to have_css("a", exact_text: "Télécharger, recue.pdf")
      expect(page).to have_no_css("a[href]")
      expect(page).to have_no_css("a[data-action]")
    end
  end

  describe "#delivery_archive_access" do
    def delivery_with(*states, added: [])
      build(:portail_delivery, id: "94b1b09d-b47f-4480-9b48-93b8b36108f2",
        attachments: states.map { |state| build(:portail_attachment, state:) },
        events: [build(:portail_event, attachments: added.map { |state| build(:portail_attachment, state:) })])
    end

    # Le nom dit ce qui se prépare ; la taille, somme des pièces reçues, ne sert qu'à la fourchette.
    it "wires the archive link to the waiting dialog, sized by the received pieces" do
      delivery = build(:portail_delivery, attachments: [
        build(:portail_attachment, byte_size: 30.megabytes),
        build(:portail_attachment, byte_size: 2_000.megabytes),
        build(:portail_attachment, state: "pending", byte_size: 5_000.megabytes)
      ])

      page = Capybara.string(helper.delivery_archive_access(delivery))

      expect(page).to have_css("a.delivery-archive-link[data-action='click->download-wait#start']" \
        "[data-download-wait-kind-param='archive'][data-download-wait-name-param='Archive des 2 pièces reçues']" \
        "[data-download-wait-range-param='1 à 2 minutes']")
    end

    it "names no range for an archive with a piece of unknown size" do
      delivery = build(:portail_delivery, attachments: [build(:portail_attachment, byte_size: nil)])

      page = Capybara.string(helper.delivery_archive_access(delivery))

      expect(page).to have_css("a.delivery-archive-link[data-download-wait-name-param='Archive de la pièce reçue']")
      expect(page).to have_no_css("a[data-download-wait-range-param]")
    end

    it "renders a disabled archive link, with its label, when the history is nearly full" do
      full = build(:portail_delivery, events: build_list(:portail_event, 55))

      page = Capybara.string(helper.delivery_archive_access(full))

      expect(page).to have_css("a.fr-link--download.delivery-archive-link[role='link'][aria-disabled='true']:not([href])",
        exact_text: "Télécharger l'archive de la pièce reçue (ZIP)")
      expect(page).to have_no_css("a[href]")
      expect(page).to have_no_css("a[data-action]")
    end

    # Le compte dit ce que l'agent recevra ; le total ne s'ajoute que quand il en manque. Le format
    # fait partie du libellé, juste avant l'icône.
    it "counts the received pieces, and the total only when some are missing" do
      labels = {
        "a single received piece" => {states: %w[received], label: "Télécharger l'archive de la pièce reçue"},
        "every piece received" => {states: %w[received received], label: "Télécharger les 2 pièces reçues"},
        "one received out of three" => {states: %w[received pending corrupted],
                                        label: "Télécharger 1 pièce reçue sur 3"},
        "two received out of three" => {states: %w[received rejected received],
                                        label: "Télécharger 2 pièces reçues sur 3"}
      }

      labels.each do |name, example|
        expect(Capybara.string(helper.delivery_archive_access(delivery_with(*example[:states]))))
          .to have_link(exact_text: "#{example[:label]} (ZIP)"), name
      end
    end

    # Une pièce ajoutée compte comme une pièce du dépôt, reçue ou manquante.
    it "counts the pieces added by the history with those of the deposit" do
      labels = {
        "an added piece received" => {states: %w[received], added: %w[received],
                                      label: "Télécharger les 2 pièces reçues"},
        "an added piece missing" => {states: %w[received], added: %w[pending],
                                     label: "Télécharger 1 pièce reçue sur 2"}
      }

      labels.each do |name, example|
        expect(Capybara.string(helper.delivery_archive_access(delivery_with(*example[:states], added: example[:added]))))
          .to have_link(exact_text: "#{example[:label]} (ZIP)"), name
      end
    end

    it "offers the archive when the only received piece was added" do
      page = Capybara.string(helper.delivery_archive_access(delivery_with("pending", added: %w[received])))

      expect(page).to have_link(exact_text: "Télécharger 1 pièce reçue sur 2 (ZIP)",
        href: "/teledossiers/94b1b09d-b47f-4480-9b48-93b8b36108f2/archive")
    end

    # Surtout pas `download` : une page d'erreur finirait en fichier sur le disque de l'agent. Tout
    # est reçu : le libellé dit le format, rien ne s'affiche sous le lien.
    it "links a DSFR download link to the archive, outside Turbo, its format in the label" do
      page = Capybara.string(helper.delivery_archive_access(delivery_with("received", "received")))

      expect(page).to have_link(exact_text: "Télécharger les 2 pièces reçues (ZIP)",
        href: "/teledossiers/94b1b09d-b47f-4480-9b48-93b8b36108f2/archive")
      expect(page).to have_css("a.fr-link.fr-link--download.delivery-download-link.delivery-archive-link[data-turbo='false'] > span",
        exact_text: "Télécharger les 2 pièces reçues")
      expect(page).to have_no_css("a .fr-link__detail")
      expect(page).to have_no_css("a .fr-sr-only")
      expect(page).to have_no_css(".delivery-attachments__archive > p")
      expect(page).to have_no_css("a[aria-describedby]")
      expect(page).to have_no_css(".fr-hint-text")
      expect(page).to have_no_css("a[download]")
      expect(page).to have_no_css("a[aria-label]")
    end

    # L'aide prend la place du détail : sous le lien, dans sa colonne, mais hors du lien.
    it "warns under the link that the pieces not received stay out of the archive" do
      page = Capybara.string(helper.delivery_archive_access(delivery_with("received", "pending")))

      expect(page).to have_link(exact_text: "Télécharger 1 pièce reçue sur 2 (ZIP)")
      expect(page).to have_css("a[aria-describedby='delivery-archive-hint']")
      expect(page).to have_css(".delivery-attachments__archive > a + p#delivery-archive-hint.fr-hint-text",
        exact_text: "Sans les pièces non reçues : l'état de chacune figure dans les tableaux.")
      expect(page).to have_no_css("a #delivery-archive-hint")
      expect(page).to have_no_css("a .fr-link__detail")
    end

    it "offers nothing without any received piece" do
      expect(helper.delivery_archive_access(delivery_with("pending", "corrupted", "rejected", "deleted"))).to be_nil
      expect(helper.delivery_archive_access(delivery_with)).to be_nil
    end
  end

  describe "#delivery_attachment_state" do
    it "colours each badge from its own attachment state" do
      rejected = helper.delivery_attachment_state(build(:portail_attachment, state: "rejected"))
      received = helper.delivery_attachment_state(build(:portail_attachment, state: "received"))

      expect(Capybara.string(rejected)).to have_css("p.fr-badge.fr-badge--error", text: "Rejetée")
      expect(Capybara.string(received)).to have_css("p.fr-badge.fr-badge--success", text: "Reçue")
    end

    it "falls back to a dash for a state the upstream added without us" do
      badge = helper.delivery_attachment_state(build(:portail_attachment, state: "inconnu"))

      expect(Capybara.string(badge)).to have_css("p.fr-badge", text: "—")
    end
  end

  describe "#delivery_attachment_size" do
    # Deux ordres de grandeur : c'est l'unité qui doit changer.
    it "renders the size in human units" do
      expect(helper.delivery_attachment_size(build(:portail_attachment, byte_size: 2048)))
        .to eq("2 ko")
      expect(helper.delivery_attachment_size(build(:portail_attachment, byte_size: 3_145_728)))
        .to eq("3 Mo")
    end

    it "falls back to a dash when the upstream serves no size" do
      expect(helper.delivery_attachment_size(build(:portail_attachment, byte_size: nil)))
        .to eq("—")
    end
  end

  it "serves the list form exactly like the detail form" do
    summary = build(:portail_delivery_summary, state: "transmitted", transmitted_at: nil)

    expect(helper.delivery_state(summary)).to eq("Nouveau")
    expect(helper.delivery_transmitted_at(summary)).to eq("—")
  end

  # La règle vit dans Access::StateTransitions, éprouvée là : ici, seulement qu'on la consulte
  # avec ce que la vue a en main.
  describe "#delivery_offered_states" do
    it "hands the table the delivery and the data stream it was given" do
      data_stream = build(:portail_data_stream, :without_awaiting_attachments)

      expect(helper.delivery_offered_states(build(:portail_delivery, :retrieved, state: "in_progress"), data_stream))
        .to eq(%w[refused done])
    end

    it "offers the table when the data stream could not be read" do
      expect(helper.delivery_offered_states(build(:portail_delivery, :retrieved, state: "in_progress"), nil))
        .to eq(%w[awaiting_attachments refused done])
    end

    it "withholds the decisions on a delivery never retrieved" do
      expect(helper.delivery_offered_states(build(:portail_delivery, state: "in_progress"), build(:portail_data_stream)))
        .to eq(%w[awaiting_attachments])
    end
  end

  describe "#delivery_states_sentence" do
    # Une alternative : l'agent choisira l'un de ces états, pas tous.
    it "names the states as a choice" do
      expect(helper.delivery_states_sentence(%w[acknowledged awaiting_attachments refused]))
        .to eq("Reçu, En attente de compléments ou Refusé")
      expect(helper.delivery_states_sentence(%w[acknowledged awaiting_attachments]))
        .to eq("Reçu ou En attente de compléments")
      expect(helper.delivery_states_sentence(%w[done])).to eq("Traité")
    end
  end

  describe "#delivery_retrieval_callout" do
    it "names every decision withheld on a blocked delivery and offers the archive" do
      page = Capybara.string(helper.delivery_retrieval_callout(build(:portail_delivery, state: "transmitted"),
        build(:portail_data_stream)))

      # Une information, pas une erreur : rien n'a échoué, une décision attend un dossier lu.
      expect(page).to have_css(".fr-alert.fr-alert--info h3.fr-alert__title", text: "Téléchargez une pièce pour faire avancer ce télédossier")
      expect(page).to have_css(".fr-alert p", text: "Les états « En cours », « Refusé » et « Traité » ne sont " \
        "proposés qu'une fois au moins une pièce jointe du télédossier téléchargée, par vous ou un autre agent")
      # Le détail se met à jour seul après un téléchargement : plus de lien pour le recharger.
      expect(page).to have_no_text("Téléchargement fait ?")
      expect(page).to have_no_link("Actualiser la page")
      expect(page).to have_link(exact_text: "Télécharger l'archive de la pièce reçue (ZIP)",
        href: "/teledossiers/94b1b09d-b47f-4480-9b48-93b8b36108f2/archive")
      expect(page).to have_css("a.fr-link.fr-link--download.delivery-download-link.delivery-archive-link[data-turbo='false'] > span",
        exact_text: "Télécharger l'archive de la pièce reçue")
      expect(page).to have_no_css("a[aria-describedby]")
      expect(page).to have_no_css("a[download]")
    end

    it "names the single decision a refused delivery still withholds" do
      page = Capybara.string(helper.delivery_retrieval_callout(build(:portail_delivery, state: "refused"),
        build(:portail_data_stream)))

      expect(page).to have_css(".fr-alert p", text: "L'état « Traité » n'est proposé qu'une fois")
    end

    it "names only the decisions the data stream allows" do
      data_stream = build(:portail_data_stream, allowed_states: %w[transmitted acknowledged in_progress done])

      page = Capybara.string(helper.delivery_retrieval_callout(build(:portail_delivery, state: "transmitted"), data_stream))

      expect(page).to have_css(".fr-alert p", text: "Les états « En cours » et « Traité » ne sont proposés")
    end

    it "counts the archive like the link of the pieces, missing ones included" do
      delivery = build(:portail_delivery, attachments: [build(:portail_attachment), build(:portail_attachment, state: "pending")])

      expect(Capybara.string(helper.delivery_retrieval_callout(delivery, build(:portail_data_stream))))
        .to have_link(exact_text: "Télécharger 1 pièce reçue sur 2 (ZIP)")
    end

    # L'explication ne vaut que pour un blocage : un état absent pour une autre raison n'a rien à
    # débloquer, et la dire là ferait chercher une récupération qui ne change rien.
    {
      "a retrieved delivery" => {state: "transmitted", traits: [:retrieved], attachment_state: "received"},
      "a delivery without any received piece" => {state: "transmitted", traits: [], attachment_state: "pending"},
      "a delivery no move can leave" => {state: "done", traits: [], attachment_state: "received"}
    }.each do |name, setup|
      it "explains nothing on #{name}" do
        delivery = build(:portail_delivery, *setup[:traits], state: setup[:state],
          attachments: [build(:portail_attachment, state: setup[:attachment_state])])

        expect(helper.delivery_retrieval_callout(delivery, build(:portail_data_stream))).to be_nil
      end
    end
  end

  # La table dit d'où chaque état s'atteint, éprouvée là : ici, laquelle des deux propositions
  # l'emporte, flux et récupération compris.
  describe "#delivery_proposed_state" do
    without_in_progress = %w[transmitted acknowledged done refused closed]
    without_received = %w[transmitted in_progress done refused closed]
    {
      "a retrieved new delivery, in place of the receipt" =>
        {state: "transmitted", traits: [:retrieved], proposed: "in_progress"},
      "a retrieved received delivery" => {state: "acknowledged", traits: [:retrieved], proposed: "in_progress"},
      "a new delivery nobody has retrieved" => {state: "transmitted", traits: [], proposed: "acknowledged"},
      "a new delivery without any piece" => {state: "transmitted", traits: [], attachments: [], proposed: "acknowledged"},
      "a received delivery without any piece" => {state: "acknowledged", traits: [], attachments: [], proposed: nil},
      "a received delivery nobody has retrieved" => {state: "acknowledged", traits: [], proposed: nil},
      "a retrieved new delivery whose data stream withholds in progress" =>
        {state: "transmitted", traits: [:retrieved], allowed_states: without_in_progress, proposed: "acknowledged"},
      "a new delivery whose data stream withholds received" =>
        {state: "transmitted", traits: [], allowed_states: without_received, proposed: nil},
      "a retrieved delivery already in progress" => {state: "in_progress", traits: [:retrieved], proposed: nil},
      "a retrieved delivery awaiting attachments" => {state: "awaiting_attachments", traits: [:retrieved], proposed: nil}
    }.each do |name, setup|
      it "proposes #{setup[:proposed] || "nothing"} on #{name}" do
        delivery = build(:portail_delivery, *setup[:traits], state: setup[:state],
          **setup.slice(:attachments))
        data_stream = build(:portail_data_stream, **setup.slice(:allowed_states))

        expect(helper.delivery_proposed_state(delivery, data_stream)).to eq(setup[:proposed])
      end
    end
  end

  describe "#delivery_accepts_attachment?" do
    it "accepts a piece when the data stream takes one from the current state" do
      delivery = build(:portail_delivery, state: "in_progress")

      expect(helper.delivery_accepts_attachment?(delivery, build(:portail_data_stream))).to be(true)
    end

    it "accepts no piece when the data stream takes none from the current state" do
      delivery = build(:portail_delivery, state: "in_progress")
      data_stream = build(:portail_data_stream, v1: build(:portail_data_stream_v1_rules, :without_attachments))

      expect(helper.delivery_accepts_attachment?(delivery, data_stream)).to be(false)
    end

    it "accepts no piece when the data stream could not be read" do
      expect(helper.delivery_accepts_attachment?(build(:portail_delivery, state: "in_progress"), nil)).to be(false)
    end
  end

  describe "#delivery_accepts_message?" do
    it "offers a message when the data stream takes one with a state change" do
      expect(helper.delivery_accepts_message?(build(:portail_data_stream))).to be(true)
    end

    it "offers no message when the data stream takes none" do
      data_stream = build(:portail_data_stream, v1: build(:portail_data_stream_v1_rules, :without_message))

      expect(helper.delivery_accepts_message?(data_stream)).to be(false)
    end

    it "offers no message when the data stream could not be read" do
      expect(helper.delivery_accepts_message?(nil)).to be(false)
    end
  end

  describe "#delivery_attachment_formats" do
    it "names each format by its extension, and keeps a type it cannot name" do
      rules = build(:portail_data_stream_v1_rules,
        attachment_content_types: ["application/pdf", "image/png", "application/x-inconnu"])

      expect(helper.delivery_attachment_formats(rules)).to eq("PDF, PNG, application/x-inconnu")
    end
  end

  describe "#delivery_attachment_kind" do
    it "names the kind of a piece that has one" do
      expect(helper.delivery_attachment_kind(build(:portail_attachment, kind: "VA_CertificatdeDeces")))
        .to eq("VA_CertificatdeDeces")
    end

    it "shows a dash for a piece without a kind" do
      expect(helper.delivery_attachment_kind(build(:portail_attachment, kind: nil))).to eq("—")
    end
  end
end
