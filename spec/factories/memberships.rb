FactoryBot.define do
  factory :membership do
    agent
    organization_link

    # Un membre naît habilité (Membership#member_habilitated) : sur un flux à lui seul, pour qu'aucune
    # spec n'en voie un qu'elle n'a pas posé par hasard.
    data_stream_codes { [generate(:data_stream_code)] }

    # Un administrateur local peut naître sans habilitation : il voit alors tous les flux.
    trait :local_administrator do
      role { "local_administrator" }
      data_stream_codes { [] }
    end
  end
end
