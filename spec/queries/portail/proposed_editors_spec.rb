# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::ProposedEditors do
  def editor(siret, insee_code, name) = Portail::Editor.new(siret:, insee_code:, name:)

  def internal_solution = editor("00000000000000", "00000", "Solution interne")

  describe ".for" do
    it "proposes the editors serving the data stream, by name, then the internal solution" do
      create(:editor_data_stream, editor_siret: "75580064600373", editor_insee_code: "92012", data_stream_code: "CERTDC")
      create(:editor_data_stream, editor_siret: "35142130000036", editor_insee_code: "44109", data_stream_code: "CERTDC")
      create(:editor_data_stream, editor_siret: "81122842800017", editor_insee_code: "77407", data_stream_code: "FormulaireQF")
      referential = [
        internal_solution, editor("75580064600373", "92012", "BERGER-LEVRAULT"),
        editor("81122842800017", "77407", "MUSHROOM SOFTWARE"), editor("35142130000036", "44109", "ARPÈGE"),
        editor("38461703100057", "13216", "DIGITECH")
      ]

      expect(described_class.for("CERTDC", referential:)).to eq([
        editor("35142130000036", "44109", "ARPÈGE"), editor("75580064600373", "92012", "BERGER-LEVRAULT"), internal_solution
      ])
    end

    it "proposes the internal solution alone for a data stream no editor serves" do
      referential = [editor("35142130000036", "44109", "ARPÈGE"), internal_solution]

      expect(described_class.for("CERTDC", referential:)).to eq([internal_solution])
    end

    # Le couple fait l'éditeur : un même SIRET sous un autre code INSEE en est un autre.
    it "matches an editor on its SIRET and INSEE code together" do
      create(:editor_data_stream, editor_siret: "35142130000036", editor_insee_code: "44109", data_stream_code: "CERTDC")
      referential = [editor("35142130000036", "44110", "ARPÈGE OUEST"), internal_solution]

      expect(described_class.for("CERTDC", referential:)).to eq([internal_solution])
    end

    # Le référentiel ne connaît pas l'éditeur, ou ne le dit plus actif : hub-api le refuserait.
    it "leaves out an editor of the correspondence missing from the referential, logged" do
      create(:editor_data_stream, editor_siret: "44321098400052", editor_insee_code: "5829C", data_stream_code: "CERTDC")

      proposed = nil
      events = capture_semantic_logger_events do
        proposed = described_class.for("CERTDC", referential: [internal_solution])
      end

      expect(proposed).to eq([internal_solution])
      expect(events).to include(be_a_semantic_logger_event(level: :warn,
        message_includes: "absents du référentiel",
        payload: {data_stream_code: "CERTDC", editors: ["44321098400052-5829C"]}))
    end

    # Prérequis de livraison : sans elle, hub-api refuserait de la désigner.
    it "leaves out the internal solution missing from the referential, logged" do
      proposed = nil
      events = capture_semantic_logger_events do
        proposed = described_class.for("CERTDC", referential: [editor("35142130000036", "44109", "ARPÈGE")])
      end

      expect(proposed).to eq([])
      expect(events).to include(be_a_semantic_logger_event(level: :error, message_includes: "Solution interne"))
    end

    it "orders the names without regard to accents or case" do
      %w[11111111111111 22222222222222 33333333333333].each do |siret|
        create(:editor_data_stream, editor_siret: siret, editor_insee_code: "00001", data_stream_code: "CERTDC")
      end
      referential = [editor("11111111111111", "00001", "zèbre"), editor("22222222222222", "00001", "Éole"),
        editor("33333333333333", "00001", "alpha"), internal_solution]

      expect(described_class.for("CERTDC", referential:).map(&:name)).to eq(["alpha", "Éole", "zèbre", "Solution interne"])
    end
  end
end
