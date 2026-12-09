# frozen_string_literal: true

# La correspondance éditeur → démarches : les flux qu'un éditeur de logiciel sait servir. L'éditeur y est
# désigné par son couple SIRET et code INSEE ; son nom, comme son existence, se lisent au référentiel de hub-api.
class EditorDataStream < ApplicationRecord
  validates :editor_siret, format: {with: /\A\d{14}\z/}
  # Aucun format : un code atypique reste tel quel, la jointure avec le référentiel décide.
  validates :editor_insee_code, presence: true
  validates :data_stream_code, format: {with: DataStreamCode::FORMAT},
    uniqueness: {scope: %i[editor_siret editor_insee_code]}
end
