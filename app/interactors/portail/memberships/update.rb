# frozen_string_literal: true

module Portail
  module Memberships
    class Update
      include Interactor::Organizer

      TRACED_FIELDS = %w[role job_title phone_number mobile_phone_number active].freeze

      # Ce que la trace compare, les flux triés : leur ordre ne dit rien.
      def self.traced_state(membership)
        membership.attributes.slice(*TRACED_FIELDS).merge("data_stream_codes" => membership.data_stream_codes.sort)
      end

      organize Update::ValidateMembership, Shared::ResolveOrigin, Update::Register
    end
  end
end
