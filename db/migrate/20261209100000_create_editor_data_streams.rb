# frozen_string_literal: true

class CreateEditorDataStreams < ActiveRecord::Migration[8.1]
  def change
    create_table :editor_data_streams, id: :uuid, default: -> { "uuidv7()" } do |t|
      t.string :editor_siret, null: false
      t.string :editor_insee_code, null: false
      t.string :data_stream_code, null: false
      t.timestamps
    end
    add_index :editor_data_streams, %i[editor_siret editor_insee_code data_stream_code], unique: true,
      name: "index_editor_data_streams_on_editor_and_data_stream"
  end
end
