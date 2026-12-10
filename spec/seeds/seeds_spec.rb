# frozen_string_literal: true

require "rails_helper"

# `db:prepare` charge le schéma d'une base neuve sans jouer les migrations, puis ses seeds.
RSpec.describe "db/seeds.rb" do
  it "gives a new database the editor to data stream correspondence" do
    expect { load Rails.root.join("db/seeds.rb") }.to output.to_stdout

    expect(EditorDataStream.count).to eq(Seeds::EditorDataStreams.rows.size)
  end
end
