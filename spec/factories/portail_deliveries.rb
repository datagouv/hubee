# frozen_string_literal: true

# Les modèles du portail. Les factories de la gem (`build_v2_*`) ne servent qu'à la frontière.
FactoryBot.define do
  factory :portail_applicant, class: "Portail::Delivery::Applicant" do
    skip_create
    initialize_with { new(**attributes) }

    first_name { "George" }
    last_name { "DUBOIS" }
  end

  # Par défaut l'organisation de l'agent des request specs : ce que l'amont sert doit lui
  # appartenir. `membership:` prend l'organisation d'un rattachement donné.
  factory :portail_organization, class: "Portail::Organization" do
    skip_create
    initialize_with { new(**attributes) }

    transient { membership { nil } }

    siret { membership ? membership.organization_link.siret : ProConnectTestHelper::TEST_SIRET }
    insee_code { membership ? membership.organization_link.insee_code : ProConnectTestHelper::TEST_INSEE_CODE }

    trait :of_another_organisation do
      siret { "13002526500013" }
      insee_code { "75056" }
    end
  end

  factory :portail_pagination, class: "Portail::Pagination" do
    skip_create
    initialize_with { new(**attributes) }

    current_page { 1 }
    total_pages { 1 }
    total { 1 }
  end

  factory :portail_delivery_summary, class: "Portail::Delivery::Summary" do
    skip_create
    initialize_with { new(**attributes) }

    transient { membership { nil } }

    id { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }
    number { "DGS-CERTDC-0000000000001-01" }
    state { "acknowledged" }
    data_stream_code { "CERTDC" }
    recipient { build(:portail_organization, membership: membership) }
    transmitted_at { 2.hours.ago }
    updated_at { 1.hour.ago }

    trait :of_another_organisation do
      recipient { build(:portail_organization, :of_another_organisation) }
    end
  end

  factory :portail_attachment, class: "Portail::Delivery::Attachment" do
    skip_create
    initialize_with { new(**attributes) }

    id { "a1111111-1111-1111-1111-111111111111" }
    filename { "certificat.pdf" }
    content_type { "application/pdf" }
    byte_size { 1024 }
    kind { "VA_CertificatdeDeces" }
    state { "received" }
  end

  factory :portail_event, class: "Portail::Delivery::Event" do
    skip_create
    initialize_with { new(**attributes) }

    id { "e1111111-1111-1111-1111-111111111111" }
    event_type { "delivery.state_changed" }
    created_at { 1.hour.ago }
    author { "George DUBOIS" }
    content { "Dossier pris en charge" }
    si_comment { nil }
    metadata { {from_state: "transmitted", to_state: "acknowledged"} }
    attachments { [] }
  end

  factory :portail_delivery, class: "Portail::Delivery" do
    skip_create
    initialize_with { new(**attributes) }

    transient { membership { nil } }

    id { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }
    number { "DGS-CERTDC-0000000000001-01" }
    state { "acknowledged" }
    data_stream_code { "CERTDC" }
    recipient { build(:portail_organization, membership: membership) }
    transmitted_at { 2.hours.ago }
    updated_at { 1.hour.ago }
    applicant { build(:portail_applicant) }
    attachments { [build(:portail_attachment)] }
    events { [build(:portail_event)] }

    trait :of_another_organisation do
      recipient { build(:portail_organization, :of_another_organisation) }
    end

    # Sans lui, la pièce reçue par défaut retient toute décision.
    trait :retrieved do
      events {
        [
          build(:portail_event),
          build(:portail_event, id: "e2222222-2222-2222-2222-222222222222", event_type: "attachment.downloaded",
            content: "certificat.pdf", metadata: {})
        ]
      }
    end
  end

  factory :portail_delivery_list, class: "Portail::Delivery::List" do
    skip_create
    initialize_with { new(**attributes) }

    deliveries { [] }
    page { build(:portail_delivery_page) }
  end

  factory :portail_delivery_page, class: "Portail::Delivery::Page" do
    skip_create
    initialize_with { new(**attributes) }

    pagination { build(:portail_pagination) }
    # Les états de l'amont, dans son ordre.
    counts_by_state {
      %w[transmitted acknowledged in_progress awaiting_attachments done refused closed integration_error]
        .index_with(0)
    }
  end
end

FactoryBot.define do
  # Un abonnement de la structure de l'agent, en lecture via le portail : le cas qui fait
  # proposer son flux au filtre.
  factory :portail_subscription, class: "Portail::Subscription" do
    skip_create
    initialize_with { new(**attributes) }

    transient { membership { nil } }

    id { "550e8400-e29b-41d4-a716-446655440000" }
    subscriber { build(:portail_organization, membership: membership) }
    data_stream_code { "CERTDC" }
    # Sans intitulé par défaut : le cas nommé se pose explicitement, le repli sur le code est
    # le décor commun.
    data_stream_name { nil }
    read_package { true }
    create_package { false }
    read_package_from { nil }
    access_mode { "portal" }

    trait :of_another_organisation do
      subscriber { build(:portail_organization, :of_another_organisation) }
    end
  end
end

FactoryBot.define do
  factory :portail_subscription_list, class: "Portail::Subscription::List" do
    skip_create
    initialize_with { new(**attributes) }

    subscriptions { [build(:portail_subscription)] }
  end

  # Le détail d'un abonnement portail, sans délégation : la délégation se pose avec le mode API.
  factory :portail_subscription_detail, class: "Portail::Subscription::Detail" do
    skip_create
    initialize_with { new(**attributes) }

    transient { membership { nil } }

    subscription { build(:portail_subscription, membership: membership) }
    delivery_email_configuration { build(:portail_delivery_email_configuration) }
    delegation { nil }
  end

  factory :portail_delivery_email_configuration, class: "Portail::Subscription::DeliveryEmailConfiguration" do
    skip_create
    initialize_with { new(**attributes) }

    frequency { "per_delivery" }
    recipients { ["contact@commune.fr"] }
  end

  factory :portail_delegation, class: "Portail::Subscription::Delegation" do
    skip_create
    initialize_with { new(**attributes) }

    editor_siret { "13002526500013" }
    editor_insee_code { "75056" }
    editor_name { "Solution interne" }
  end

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

  # Le flux entier. Permissif par défaut : un décor restrictif doit se demander, pour qu'un spec
  # qui éprouve un refus le dise dans son propre texte.
  factory :portail_data_stream, class: "Portail::DataStream" do
    skip_create
    initialize_with { new(**attributes) }

    code { "CERTDC" }
    name { "Certificat de décès électronique" }
    # Les états de l'amont, dans son ordre.
    allowed_states {
      %w[transmitted acknowledged in_progress awaiting_attachments done refused closed integration_error]
    }
    v1 { build(:portail_data_stream_v1_rules) }

    trait :without_awaiting_attachments do
      allowed_states { %w[transmitted acknowledged in_progress done refused closed integration_error] }
    end
  end

  # Permissives, comme celles de la gem : un refus se construit exemple par exemple.
  factory :portail_data_stream_v1_rules, class: "Portail::DataStream::V1Rules" do
    skip_create
    initialize_with { new(**attributes) }

    states_allowing_attachment { %w[transmitted acknowledged in_progress awaiting_attachments done refused] }
    attachment_content_types { ["application/pdf", "image/png"] }
    attachment_max_byte_size { 10_485_760 }
    allows_message_with_state_change { true }

    trait :without_attachments do
      states_allowing_attachment { [] }
    end

    trait :without_message do
      allows_message_with_state_change { false }
    end
  end
end
