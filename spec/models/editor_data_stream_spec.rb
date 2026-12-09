# frozen_string_literal: true

require "rails_helper"

RSpec.describe EditorDataStream, type: :model do
  it "pairs an editor, designated by its SIRET and INSEE code, with a data stream" do
    expect(build(:editor_data_stream)).to be_valid
  end

  it "refuses a SIRET that is not 14 digits" do
    expect(%w[3514213000003 351421300000367 3514213000003A].map { build(:editor_data_stream, editor_siret: it) })
      .to all(be_invalid)
  end

  # La jointure avec le référentiel de hub-api décide si l'éditeur est proposé.
  it "keeps an atypical INSEE code as it is" do
    expect(build(:editor_data_stream, editor_insee_code: "5829C")).to be_valid
    expect(build(:editor_data_stream, editor_insee_code: "")).to be_invalid
  end

  it "refuses a data stream code carrying a space" do
    expect(build(:editor_data_stream, data_stream_code: "CERT DC")).to be_invalid
    expect(build(:editor_data_stream, data_stream_code: "")).to be_invalid
  end

  it "pairs an editor with a data stream once" do
    create(:editor_data_stream)

    expect(build(:editor_data_stream)).to be_invalid
    expect(build(:editor_data_stream, data_stream_code: "EtatCivil")).to be_valid
    expect(build(:editor_data_stream, editor_insee_code: "44110")).to be_valid
    expect { build(:editor_data_stream).save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
