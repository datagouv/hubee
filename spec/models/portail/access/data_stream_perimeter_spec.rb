# frozen_string_literal: true

require "rails_helper"

# Le rôle ne tranche que la liste vide : tout pour l'administrateur local, rien pour le membre.
RSpec.describe Portail::Access::DataStreamPerimeter do
  # Un membre a toujours une habilitation (Membership#member_habilitated) : la règle reste posée, en
  # défense, sur un rattachement non enregistré.
  context "for a member without habilitation" do
    let(:membership) { build(:membership, data_stream_codes: []) }

    it "gives no access at all" do
      expect(described_class.none?(membership)).to be(true)
      expect(described_class.covers?(membership, "CERTDC")).to be(false)
    end
  end

  context "for a member habilitated on CERTDC and AEC" do
    let(:membership) { create(:membership, data_stream_codes: ["CERTDC", "AEC"]) }

    it "covers those data streams only" do
      expect(described_class.covers?(membership, "CERTDC")).to be(true)
      expect(described_class.covers?(membership, "DEMO_AUTRE")).to be(false)
      expect(described_class.none?(membership)).to be(false)
    end

    # Deux agents de la même organisation, chacun ses flux : le périmètre est celui du
    # rattachement, pas de l'organisation.
    it "ignores the habilitations of another membership of the organisation" do
      create(:membership, organization_link: membership.organization_link, data_stream_codes: ["DEMO_AUTRE"])

      expect(described_class.covers?(membership, "DEMO_AUTRE")).to be(false)
    end
  end

  context "for a local administrator without habilitation" do
    let(:membership) { create(:membership, :local_administrator) }

    it "covers every data stream" do
      expect(described_class.covers?(membership, "AEC")).to be(true)
      expect(described_class.none?(membership)).to be(false)
    end
  end

  # Le cas qui distingue cette règle de « l'administrateur voit tout ».
  context "for a local administrator habilitated on CERTDC" do
    let(:membership) { create(:membership, :local_administrator, data_stream_codes: ["CERTDC"]) }

    it "covers that data stream only" do
      expect(described_class.covers?(membership, "CERTDC")).to be(true)
      expect(described_class.covers?(membership, "AEC")).to be(false)
    end
  end
end
