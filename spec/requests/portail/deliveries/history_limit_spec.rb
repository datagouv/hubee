# frozen_string_literal: true

require "rails_helper"

# L'historique presque plein, vu du détail : l'amont refuse tout événement au-delà de 57, le détail
# prévient dès 55 et grise ce qui en ajouterait. Chaque rôle qui ouvre le détail est posé, avec ou
# sans habilitation : aucun ne se déduit d'un autre.
RSpec.describe "Portail::Deliveries history limit", type: :request do
  let(:delivery_id) { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }

  before do
    stub_organisation_subscriptions
    stub_data_stream
  end

  def open_detail(events:, state: "transmitted")
    expect(Portail::HubAPI::Deliveries).to receive(:find)
      .and_return(build(:portail_delivery, state:, events: build_list(:portail_event, events)))
    get "/teledossiers/#{delivery_id}"
    Capybara.string(response.body)
  end

  {
    "a member" => -> { sign_in_member },
    "a habilitated local administrator" => -> { sign_in_local_administrator(data_stream_codes: ["CERTDC"]) },
    "a local administrator without habilitation" => -> { sign_in_local_administrator }
  }.each do |role, sign_in|
    describe "GET /teledossiers/:id for #{role}" do
      it "announces the nearly full history and greys every action at 55 events" do
        instance_exec(&sign_in)

        page = open_detail(events: 55)

        expect(response).to have_http_status(:success)
        expect(page).to have_css(".fr-alert--warning h2", text: "L'historique de ce télédossier est presque plein")
        expect(page).to have_css(".fr-alert--warning", text: "55 événements")
        expect(page).to have_text("support@hubee.numerique.gouv.fr")
        expect(page).to have_css("#instruction .fr-alert--sm", text: "Changements d'état suspendus")
        expect(page).to have_css(".fr-alert--sm", text: "Téléchargements suspendus")
        expect(page).to have_button("Marquer comme reçu", disabled: true)
        expect(page).to have_no_css("a[href*='/pieces/'], a[href$='/archive']")
        expect(page).to have_css(".fr-badge--warning", text: "55 événements sur 57")
      end

      it "changes nothing at 54 events" do
        instance_exec(&sign_in)

        page = open_detail(events: 54)

        expect(response).to have_http_status(:success)
        expect(page).to have_no_text("L'historique de ce télédossier est presque plein")
        expect(page).to have_no_css(".fr-alert--sm", text: "suspendus")
        expect(page).to have_no_css(".fr-badge--warning")
        expect(page).to have_button("Marquer comme reçu", disabled: false)
        expect(page).to have_link("Télécharger", href: %r{/pieces/})
      end
    end
  end

  # Le DSFR veut l'attribut sur le champ et la classe sur son groupe : sans elle, libellés et aides
  # gardent leur couleur active à côté d'un champ grisé.
  it "greys the whole state form at 55 events, groups included" do
    sign_in_member

    page = open_detail(events: 55, state: "in_progress")

    expect(response).to have_http_status(:success)
    expect(page).to have_css(".fr-select-group.fr-select-group--disabled select[disabled]")
    expect(page).to have_css(".fr-input-group.fr-input-group--disabled textarea[disabled]")
    expect(page).to have_css(".fr-upload-group.fr-upload-group--disabled input[type='file'][disabled]")
    expect(page).to have_button("Enregistrer", disabled: true)
  end

  # À la limite, l'historique n'est plus « presque » plein : le télédossier est déjà bloqué.
  it "says the history is full once the upstream limit is reached" do
    sign_in_member

    page = open_detail(events: 57, state: "in_progress")

    expect(page).to have_css(".fr-alert--warning h2", exact_text: "L'historique de ce télédossier est plein")
    expect(page).to have_text("Il compte 57 événements, le maximum : HubEE n'en enregistre plus aucun.")
    expect(page).to have_css("#instruction .fr-alert--sm", text: "l'historique est plein (57 événements sur 57)")
    expect(page).to have_no_text("presque plein")
  end

  # L'encart invitait à télécharger pour faire avancer le dossier : à côté de liens grisés, il se
  # contredirait. L'annonce dit déjà quoi faire.
  it "drops the invitation to download a piece to move forward" do
    sign_in_member

    page = open_detail(events: 55, state: "in_progress")

    expect(response).to have_http_status(:success)
    expect(page).to have_no_text("Téléchargez")
  end
end
