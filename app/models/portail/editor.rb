# frozen_string_literal: true

module Portail
  # Une organisation éditrice du référentiel de hub-api, qui peut consommer l'API à la place d'une structure.
  # Le couple SIRET et code INSEE l'identifie ; le nom peut manquer au référentiel.
  class Editor < Data.define(:siret, :insee_code, :name)
    # « Solution interne » : la structure se connecte elle-même. Au référentiel, un éditeur comme un autre,
    # sous ce couple factice.
    INTERNAL_SOLUTION_SIRET = "00000000000000"
    INTERNAL_SOLUTION_INSEE_CODE = "00000"

    # Ce que le formulaire de réglages envoie pour le désigner.
    def key = "#{siret}-#{insee_code}"
  end
end
