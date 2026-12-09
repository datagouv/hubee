# frozen_string_literal: true

require Rails.root.join("db/seeds/editor_data_streams")

# Pour les bases existantes, production comprise : une base neuve reçoit la correspondance par les seeds.
class FillEditorDataStreams < ActiveRecord::Migration[8.1]
  # La table seule, pas le modèle : la migration ne doit pas dépendre de ce qu'il deviendra.
  class Row < ActiveRecord::Base
    self.table_name = "editor_data_streams"
  end

  def up
    Seeds::EditorDataStreams.apply!(Row)
  end

  def down
    Seeds::EditorDataStreams.rows.each { Row.where(it).delete_all }
  end
end
