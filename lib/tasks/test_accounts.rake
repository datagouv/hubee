# frozen_string_literal: true

namespace :test_accounts do
  desc "Enrôler les comptes de test d'une boîte personnelle sur Rochefourchat (ex. : bin/rails \"test_accounts:personal[prenom.nom@numerique.gouv.fr]\")"
  task :personal, [:email] => :environment do |_task, args|
    # Même garde que les comptes déployés de `db:seed` : la recette tourne en production.
    unless Rails.env.local? || ENV["SEED_TEST_ACCOUNTS"] == "true"
      abort "❌ Comptes de test refusés hors développement, test, review app et recette (SEED_TEST_ACCOUNTS)"
    end

    require Rails.root.join("db/seeds/test_accounts")

    memberships = Seeds::TestAccounts.enrol!(Seeds::TestAccounts.personal_accounts(args[:email]))
    puts Seeds::TestAccounts.report(memberships)

    puts "✅ #{memberships.size} comptes de test enrôlés"
  end
end
