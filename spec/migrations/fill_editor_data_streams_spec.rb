# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261209100100_fill_editor_data_streams")

RSpec.describe FillEditorDataStreams do
  around do |example|
    verbose = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = false
    example.run
  ensure
    ActiveRecord::Migration.verbose = verbose
  end

  it "fills the correspondence from the data file" do
    described_class.new.migrate(:up)

    # Le contenu du fichier se juge dans la spec de Seeds::EditorDataStreams : ici, que tout y passe.
    expect(EditorDataStream.count).to eq(Seeds::EditorDataStreams.rows.size)
    expect(EditorDataStream.find_by(editor_siret: "35142130000036", data_stream_code: "depotDossierPACS"))
      .to have_attributes(editor_insee_code: "44109")
  end

  it "reverts by removing the pairs of the data file only" do
    described_class.new.migrate(:up)
    kept = create(:editor_data_stream, editor_siret: "12345678900011", editor_insee_code: "75056")

    described_class.new.migrate(:down)

    expect(EditorDataStream.all).to contain_exactly(kept)
  end
end
