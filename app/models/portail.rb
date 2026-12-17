# frozen_string_literal: true

module Portail
  # Les flux dont la première activation n'exige, à la reconnexion ProConnect, que le second facteur,
  # et non l'identité vérifiée.
  SECOND_FACTOR_ACTIVATION_DATA_STREAMS = %w[CERTDC].freeze
end
