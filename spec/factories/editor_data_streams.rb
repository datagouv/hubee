# frozen_string_literal: true

FactoryBot.define do
  factory :editor_data_stream do
    editor_siret { "35142130000036" }
    editor_insee_code { "44109" }
    data_stream_code { "CERTDC" }
  end
end
