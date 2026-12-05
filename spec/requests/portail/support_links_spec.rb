# frozen_string_literal: true

require "rails_helper"

# L'en-tête et le pied de page offrent à l'agent, connecté ou non, le centre d'aide et un
# moyen d'écrire au support : c'est souvent avant la connexion qu'il cherche de l'aide.
RSpec.describe "Portail support links", type: :request do
  def page = Capybara.string(response.body)

  let(:help_center) { "https://hubee.crisp.help/fr/" }
  # Rien après l'adresse : ni sujet ni corps prérempli, donc rien de personnel à l'insu de l'agent.
  let(:contact) { "mailto:support@hubee.numerique.gouv.fr" }

  it "offers the help center and the support contact from the header and the footer to a signed-out visitor" do
    get "/"

    expect(response).to have_http_status(:success)
    [page.find(".fr-header__tools-links"), page.find(".fr-footer__bottom-list")].each do |links|
      expect(links).to have_link("Aide", href: help_center, title: "Aide - nouvelle fenêtre")
      expect(links).to have_link("Nous contacter", href: contact)
    end
    expect(page).to have_css("a[href='#{help_center}'][target='_blank'][rel~='noopener']", count: 2)
    # Un mailto n'ouvre pas de fenêtre : ni cible ni titre à annoncer.
    expect(page).to have_css("a[href='#{contact}']:not([target]):not([title])", count: 2)
  end

  it "keeps the help center and the support contact beside the identity of a signed-in member" do
    sign_in_member
    stub_organisation_subscriptions
    expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(build(:portail_delivery_list))

    get "/teledossiers"

    expect(response).to have_http_status(:success)
    tools = page.find(".fr-header__tools-links")
    expect(tools).to have_link("Aide", href: help_center)
    expect(tools).to have_link("Nous contacter", href: contact)
    expect(tools).to have_button("Se déconnecter")
    # L'identité d'abord, puis les actions côte à côte, la déconnexion tout à droite.
    expect(tools.all("li").map { |item| item.text.squish })
      .to eq(["Connecté en tant que Alex (#{Agent.last.email})", "Aide", "Nous contacter", "Se déconnecter"])
    footer = page.find(".fr-footer__bottom-list")
    expect(footer).to have_link("Aide", href: help_center)
    expect(footer).to have_link("Nous contacter", href: contact)
  end
end
