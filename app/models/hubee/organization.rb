# frozen_string_literal: true

module Hubee
  # Une organisation telle que le référentiel la sert : on n'en lit que le nom.
  # Homonyme de ::Organization, le modèle ActiveRecord : dans `module Hubee`, un `Organization`
  # nu résout vers cette constante-ci.
  Organization = Data.define(:name)
end
