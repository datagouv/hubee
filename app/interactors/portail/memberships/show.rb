# frozen_string_literal: true

module Portail
  module Memberships
    class Show
      include Interactor::Organizer

      organize Shared::ResolveDataStreams
    end
  end
end
