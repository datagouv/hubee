FactoryBot.define do
  # Une adresse qu'aucun agent ne porte : un compteur à part de celui des agents, qui ferait sinon
  # coïncider par hasard l'adresse d'une session et celle d'un autre agent.
  sequence(:unknown_agent_email) { |n| "inconnu#{n}@example.gouv.fr" }

  factory :provider_session do
    membership
    # L'adresse que ProConnect a rendue : celle de l'agent du rattachement, ou, sans rattachement, une
    # adresse inconnue.
    email { membership&.agent&.email || generate(:unknown_agent_email) }
    sequence(:provider_id_token) { |n| "id-token-#{n}" }
    amr { ["mfa"] }
    acr { "eidas1-mfa" }

    # Une authentification que ProConnect a bien menée, mais que le portail a refusée :
    # ni rattachement, ni agent quand l'adresse ne correspond à personne.
    trait :denied do
      membership { nil }
      denial_reason { "organization_mismatch" }
    end
  end
end
