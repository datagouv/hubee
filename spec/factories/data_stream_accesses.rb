FactoryBot.define do
  # Partagée avec la factory du rattachement : deux habilitations d'une spec ne partagent jamais un code
  # par hasard.
  sequence(:data_stream_code) { |n| "FLUX-#{n}" }

  factory :data_stream_access do
    membership
    data_stream_code { generate(:data_stream_code) }
  end
end
