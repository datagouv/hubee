# frozen_string_literal: true

require "rails_helper"

# Le titre de l'onglet, premier texte que lit un lecteur d'écran au chargement.
RSpec.describe Portail::PageTitleHelper, type: :helper do
  it "prefixes the title of a page that shows an error" do
    expect(helper.page_title("Ajouter un agent - HubEE", error: true)).to eq("Erreur - Ajouter un agent - HubEE")
  end

  it "keeps the title of a page without error" do
    expect(helper.page_title("Ajouter un agent - HubEE", error: false)).to eq("Ajouter un agent - HubEE")
  end
end
