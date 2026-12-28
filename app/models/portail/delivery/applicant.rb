# frozen_string_literal: true

module Portail
  class Delivery
    # Chaque champ est facultatif en amont.
    Applicant = Data.define(:first_name, :last_name, :email) do
      def full_name = [first_name, last_name].compact_blank.join(" ")
    end
  end
end
