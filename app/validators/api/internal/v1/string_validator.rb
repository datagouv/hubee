# frozen_string_literal: true

module API
  module Internal
    module V1
      # Une valeur reçue qui n'est pas une chaîne a son motif, jamais sa représentation : un form qui lit le
      # JSON brut la refuse au lieu de la convertir. `null` passe : c'est aux règles du champ de le juger.
      class StringValidator < ActiveModel::EachValidator
        def validate_each(record, attribute, value)
          record.errors.add(attribute, :not_a_string) unless value.nil? || value.is_a?(String)
        end
      end
    end
  end
end
