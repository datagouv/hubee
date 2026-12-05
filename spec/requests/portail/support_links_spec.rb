# frozen_string_literal: true

require "rails_helper"

# Le centre d'aide est une entrée de la navigation, le support un accès rapide : l'un et l'autre
# s'offrent à l'agent, connecté ou non — c'est souvent avant la connexion qu'il cherche de l'aide.
# Le pied de page les reprend tous deux.
RSpec.describe "Portail support links", type: :request do
  def page = Capybara.string(response.body)

  let(:help_center) { "https://hubee.crisp.help/fr/" }
  # Rien après l'adresse : ni sujet ni corps prérempli, donc rien de personnel à l'insu de l'agent.
  let(:contact) { "mailto:support@hubee.numerique.gouv.fr" }

  it "offers the help center from the navigation and the support contact from the quick access to a signed-out visitor" do
    get "/"

    expect(response).to have_http_status(:success)
    expect(page.find("nav.fr-nav")).to have_link("Aide", href: help_center, title: "Aide - nouvelle fenêtre")
    expect(page.find(".fr-header__tools-links")).to have_link("Nous contacter", href: contact)
    expect(page.find(".fr-header__tools-links")).to have_no_link("Aide")
    footer = page.find(".fr-footer__bottom-list")
    expect(footer).to have_link("Aide", href: help_center, title: "Aide - nouvelle fenêtre")
    expect(footer).to have_link("Nous contacter", href: contact)
    expect(page).to have_css("a[href='#{help_center}'][target='_blank'][rel~='noopener']", count: 2)
    # Un mailto n'ouvre pas de fenêtre : ni cible ni titre à annoncer.
    expect(page).to have_css("a[href='#{contact}']:not([target]):not([title])", count: 2)
  end

  it "keeps the help center in the navigation and the support contact beside the identity of a signed-in member" do
    sign_in_member
    stub_organisation_subscriptions
    expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(build(:portail_delivery_list))

    get "/teledossiers"

    expect(response).to have_http_status(:success)
    email = Agent.last.email
    tools = page.find(".fr-header__tools-links")
    # L'adresse d'abord, puis les actions côte à côte, la déconnexion tout à droite. Le libellé
    # « Connecté en tant que » n'est que pour les lecteurs d'écran : à l'écran, l'icône de
    # compte et la déconnexion voisine suffisent, et la place manque.
    expect(tools.all("li").map { |item| item.text.squish })
      .to eq(["Connecté en tant que #{email}", "Nous contacter", "Se déconnecter"])
    identity = tools.first("li")
    expect(identity).to have_css(".fr-sr-only", exact_text: "Connecté en tant que")
    # Tronquée si longue : l'adresse entière reste au survol.
    expect(identity).to have_css("[title='#{email}']")
    expect(page.find("nav.fr-nav").all("a").map(&:text)).to eq(["Télédossiers", "Aide"])
    footer = page.find(".fr-footer__bottom-list")
    expect(footer).to have_link("Aide", href: help_center)
    expect(footer).to have_link("Nous contacter", href: contact)
  end
end
