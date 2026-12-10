# frozen_string_literal: true

FactoryBot.define do
  factory :portail_editor, class: "Portail::Editor" do
    skip_create
    initialize_with { new(**attributes) }

    siret { "35142130000036" }
    insee_code { "44109" }
    name { "ARPÈGE" }

    trait :internal_solution do
      siret { Portail::Editor::INTERNAL_SOLUTION_SIRET }
      insee_code { Portail::Editor::INTERNAL_SOLUTION_INSEE_CODE }
      name { "Solution interne" }
    end
  end
end
