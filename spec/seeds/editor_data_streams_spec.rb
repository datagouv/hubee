# frozen_string_literal: true

require "rails_helper"
# Sous db/ : ni autoloadé ni eager-loadé, la spec le charge elle-même.
require Rails.root.join("db/seeds/editor_data_streams")

RSpec.describe Seeds::EditorDataStreams do
  describe ".apply!" do
    it "pairs each editor of the data file with each data stream it serves" do
      described_class.apply!(EditorDataStream)

      expect(EditorDataStream.count).to eq(45)
      expect(EditorDataStream.distinct.count(:editor_siret)).to eq(13)
      expect(EditorDataStream.where(data_stream_code: "FormulaireQF").pluck(:editor_siret, :editor_insee_code))
        .to contain_exactly(%w[32855218700069 51504], %w[25770538400044 15014], %w[81122842800017 77407],
          %w[44973625500018 22113])
      expect(EditorDataStream.where(editor_siret: "25770538400044").pluck(:data_stream_code))
        .to contain_exactly("CERTDC", "EtatCivil", "depotDossierPACS", "FormulaireQF")
      expect(EditorDataStream.all).to all(be_valid)
    end

    # La jointure avec le référentiel décide de ce code atypique.
    it "keeps the INSEE code as the data file spells it" do
      described_class.apply!(EditorDataStream)

      expect(EditorDataStream.where(editor_siret: "44321098400052").pluck(:editor_insee_code, :data_stream_code))
        .to contain_exactly(%w[5829C CERTDC], %w[5829C recensementCitoyen])
    end

    it "replays without duplicating a pair, leaving the others in place" do
      create(:editor_data_stream, editor_siret: "35142130000036", editor_insee_code: "44109", data_stream_code: "CERTDC")
      kept = create(:editor_data_stream, editor_siret: "12345678900011", editor_insee_code: "75056")

      described_class.apply!(EditorDataStream)
      described_class.apply!(EditorDataStream)

      expect(EditorDataStream.count).to eq(46)
      expect(kept.reload).to be_persisted
    end
  end
end
