# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Access::AuthenticationLevels do
  # C'est la raison d'être de ce module : les trois listes vivaient séparément et rien
  # n'exprimait qu'elles devaient rester d'accord. Ajouter un niveau MFA doit désormais
  # suffire à le rendre acceptable, sans seconde modification.
  it "derives what it accepts from the floor and the second-factor levels" do
    expect(described_class::ACCEPTED)
      .to eq([described_class::MINIMUM, *described_class::SECOND_FACTOR])
  end

  # Au niveau 0, l'identité ou le lien à l'organisation peut n'être que déclaré : le second
  # facteur est ce qui le rend acceptable.
  it "accepts eidas0 only with a second factor" do
    expect(described_class.accepted?("eidas0-mfa")).to be(true)
    expect(described_class.accepted?("eidas0")).to be(false)
    expect(described_class.accepted?("eidas1")).to be(true)
  end

  it "counts eidas0-mfa as a second factor, not the floor" do
    expect(described_class::SECOND_FACTOR).to eq(%w[eidas0-mfa eidas1-mfa eidas2 eidas3])
    expect(described_class.second_factor?("eidas0-mfa")).to be(true)
    expect(described_class.second_factor?("eidas1")).to be(false)
  end

  # Une exigence qui accepterait encore le plancher enverrait deux consignes
  # contradictoires dans la même requête, et ProConnect ignorerait l'exigence.
  it "keeps the floor out of the levels demanded as essential" do
    [described_class::SECOND_FACTOR, described_class::VERIFIED_IDENTITY].each do |levels|
      expect(levels).to be_present
      expect(levels).not_to include(described_class::MINIMUM)
    end
  end

  # La réauthentification exige l'identité vérifiée, la connexion seulement un second facteur. Un
  # niveau ajouté à la connexion ne doit pas suffire à la réauthentification.
  it "keeps eidas0-mfa out of the verified identity" do
    expect(described_class::VERIFIED_IDENTITY).to eq(%w[eidas1-mfa eidas2 eidas3])
    expect(described_class::VERIFIED_IDENTITY).not_to include("eidas0-mfa")
  end

  it "tells a verified identity by its level alone" do
    expect(described_class.verified_identity?("eidas1-mfa")).to be(true)
    expect(described_class.verified_identity?("eidas3")).to be(true)
    expect(described_class.verified_identity?("eidas0-mfa")).to be(false)
    expect(described_class.verified_identity?("eidas1")).to be(false)
  end

  # La réauthentification juge le niveau accepté avant l'identité vérifiée.
  it "knows nothing it would not accept" do
    expect(described_class::SECOND_FACTOR).to all(satisfy { described_class.accepted?(it) })
    expect(described_class::VERIFIED_IDENTITY).to all(satisfy { described_class.accepted?(it) })
  end
end
