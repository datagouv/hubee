# frozen_string_literal: true

module Portail
  module Memberships
    class Index
      include Interactor::Organizer

      organize Shared::ResolveDataStreams
    end
  end
end
