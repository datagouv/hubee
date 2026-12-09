# frozen_string_literal: true

# Lue par une migration pour les bases existantes, et par `db/seeds.rb` pour les bases neuves, que `db:prepare`
# crée sans jouer les migrations. Elle évolue par une nouvelle migration qui rappelle `apply!`.
module Seeds
  module EditorDataStreams
    DATA_FILE = Rails.root.join("db/seeds/editor_data_streams.yml")

    class << self
      def rows
        YAML.load_file(DATA_FILE).flat_map do |editor|
          editor.fetch("data_stream_codes").map do |data_stream_code|
            {editor_siret: editor.fetch("siret"), editor_insee_code: editor.fetch("insee_code"), data_stream_code:}
          end
        end
      end

      # Rejouable : une ligne déjà là est laissée telle quelle, rien n'est retiré.
      def apply!(model)
        model.insert_all(rows, unique_by: %i[editor_siret editor_insee_code data_stream_code])
      end
    end
  end
end
