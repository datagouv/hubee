# frozen_string_literal: true

require "rails_helper"

# La lecture des variables est éprouvée dans le spec du helper ; ici, le rendu du bandeau.
RSpec.describe "Portail important notice", type: :request do
  around do |example|
    originals = ENV.to_h.slice("NOTICE_TITLE", "NOTICE_DESCRIPTION", "NOTICE_TYPE")
    example.run
  ensure
    %w[NOTICE_TITLE NOTICE_DESCRIPTION NOTICE_TYPE].each { ENV[it] = originals[it] }
  end

  def page = Capybara.string(response.body)

  # Le lien d'évitement « Contenu » mène à main#content : le bandeau doit s'y trouver pour être lu.
  it "opens the content of the home page with the title above the description" do
    ENV["NOTICE_TITLE"] = "Gestion des agents : de nouveau disponible"
    ENV["NOTICE_DESCRIPTION"] = "Les administrateurs locaux peuvent de nouveau ajouter des agents."

    get "/"

    expect(response).to have_http_status(:success)
    notice = page.find("main#content > .fr-notice.fr-notice--info")
    expect(notice).to have_css(".fr-notice__title", text: "Gestion des agents : de nouveau disponible")
    expect(notice).to have_css(".fr-notice__desc", text: "Les administrateurs locaux peuvent de nouveau ajouter des agents.")
    # Sous 576 px, le DSFR passe déjà le titre à la ligne : une coupure de plus y laisserait une ligne vide.
    expect(notice).to have_css(".fr-notice__title + br.fr-hidden.fr-unhidden-sm + .fr-notice__desc")
  end

  it "takes the colour of NOTICE_TYPE" do
    ENV["NOTICE_TITLE"] = "Incident en cours"
    ENV["NOTICE_TYPE"] = "alert"

    get "/"

    expect(response).to have_http_status(:success)
    expect(page).to have_css("main#content > .fr-notice.fr-notice--alert", text: "Incident en cours")
  end

  it "shows the title alone without a description" do
    ENV["NOTICE_TITLE"] = "Incident en cours"

    get "/"

    expect(response).to have_http_status(:success)
    notice = page.find("main#content > .fr-notice")
    expect(notice).to have_css(".fr-notice__title", text: "Incident en cours")
    expect(notice).to have_no_css("br, .fr-notice__desc")
  end

  # Le texte vient de l'environnement : il s'échappe comme toute saisie.
  it "escapes the text of the variables" do
    ENV["NOTICE_TITLE"] = "<script>alert(1)</script>"

    get "/"

    expect(response).to have_http_status(:success)
    expect(page).to have_css(".fr-notice__title", text: "<script>alert(1)</script>")
    expect(page).to have_no_css(".fr-notice script")
  end

  it "stays on the pages of a signed-in agent" do
    ENV["NOTICE_TITLE"] = "Incident en cours"
    sign_in_member
    stub_organisation_subscriptions
    expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(build(:portail_delivery_list))

    get "/teledossiers"

    expect(response).to have_http_status(:success)
    expect(page).to have_css("main#content > .fr-notice", text: "Incident en cours")
  end

  it "renders no notice without a title, even with a description" do
    ENV["NOTICE_TITLE"] = nil
    ENV["NOTICE_DESCRIPTION"] = "Une description seule"

    get "/"

    expect(response).to have_http_status(:success)
    expect(page).to have_css("main#content", text: "Portail HubEE")
    expect(page).to have_no_css(".fr-notice")
  end
end
