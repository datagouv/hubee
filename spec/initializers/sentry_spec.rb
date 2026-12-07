# frozen_string_literal: true

require "rails_helper"

# La configuration réelle, chargée avec un DSN factice : c'est elle qui décide de ce qui part chez Sentry.
RSpec.describe "sentry" do
  before do
    stub_const("ENV", ENV.to_h.merge("SENTRY_DSN" => "http://public@localhost/1"))
    load Rails.root.join("config/initializers/sentry.rb")
  end

  after { Sentry.close }

  describe "the URL query parameters, shared with the request parameters of the breadcrumbs" do
    subject(:collection) { Sentry.configuration.data_collection.url_query_params }

    it "keeps only the listing parameters and filters everything else, nested form fields included" do
      expect(collection.filter({
        "statut" => "transmitted", "tri" => "updated_at", "ordre" => "asc", "page" => "2",
        "flux" => ["CERTDC"], "du" => "2026-06-01", "au" => "2026-06-10",
        "numero" => "0001", "email" => "camille@example.gouv.fr",
        "module" => "x", "author" => "x", "duration" => "x",
        "membership" => {"email" => "camille@example.gouv.fr"}
      })).to eq({
        "statut" => "transmitted", "tri" => "updated_at", "ordre" => "asc", "page" => "2",
        "flux" => ["CERTDC"], "du" => "2026-06-01", "au" => "2026-06-10",
        "numero" => "[Filtered]", "email" => "[Filtered]",
        "module" => "[Filtered]", "author" => "[Filtered]", "duration" => "[Filtered]",
        "membership" => "[Filtered]"
      })
    end
  end
end
