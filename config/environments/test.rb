# The test environment is used exclusively to run your application's
# test suite. You never need to work with it otherwise. Remember that
# your test database is "scratch space" for the test suite and is wiped
# and recreated between test runs. Don't rely on the data there!

Rails.application.configure do
  # Configure 'rails notes' to inspect Cucumber files
  config.annotations.register_directories("features")
  config.annotations.register_extensions("feature") { |tag| /#\s*(#{tag}):?\s*(.*)$/ }

  # Settings specified here will take precedence over those in config/application.rb.

  # While tests run files are not watched, reloading is not necessary.
  config.enable_reloading = false

  # Les réglages d'un abonnement, coupés par défaut (config/application.rb).
  config.x.portail_subscription_settings = true

  # Eager loading loads your entire application. When running a single test locally,
  # this is usually not necessary, and can slow down your test suite. However, it's
  # recommended that you enable it in continuous integration systems to ensure eager
  # loading is working properly before deploying your code.
  config.eager_load = ENV["CI"].present?

  # Configure public file server for tests with cache-control for performance.
  config.public_file_server.headers = {"cache-control" => "public, max-age=3600"}

  # Show full error reports.
  config.consider_all_requests_local = true
  config.cache_store = :null_store

  # `rate_limit` compte dans le magasin des contrôleurs, capturé au chargement de la
  # classe : avec :null_store il ne compterait jamais et la limite serait intestable.
  # Vidé entre chaque exemple par rails_helper, sinon le compteur cumulerait.
  config.action_controller.cache_store = :memory_store

  # Render exception templates for rescuable exceptions and raise for other exceptions.
  config.action_dispatch.show_exceptions = :rescuable

  # Disable request forgery protection in test environment.
  config.action_controller.allow_forgery_protection = false

  # Store uploaded files on the local file system in a temporary directory.
  config.active_storage.service = :test

  # Tell Action Mailer not to deliver emails to the real world.
  # The :test delivery method accumulates sent emails in the
  # ActionMailer::Base.deliveries array.
  config.action_mailer.delivery_method = :test
  config.action_mailer.default_options = {from: "ne-pas-repondre@example.com"}

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = {host: "example.com"}

  # Print deprecation notices to the stderr.
  config.active_support.deprecation = :stderr

  # Raises error for missing translations.
  # config.i18n.raise_on_missing_translations = true

  # Annotate rendered view with file names.
  # config.action_view.annotate_rendered_view_with_filenames = true

  # Raise error when a before_action's only/except options reference missing actions.
  config.action_controller.raise_on_missing_callback_actions = true

  # Logs au format logfmt (format conseillé par le CSIRT), écrits dans log/test.log :
  # on exerce la vraie sérialisation logfmt sans polluer la sortie RSpec.
  config.rails_semantic_logger.appenders do |appenders|
    appenders.add(file_name: Rails.root.join("log/test.log").to_s, formatter: LogfmtFormatter.new,
      filter: config.x.log_filter)
  end

  # Une clé manquante rend « translation missing » dans la page au lieu d'échouer : un
  # écran de refus sans ses traductions passerait la CI. Ici, il casse le spec.
  config.i18n.raise_on_missing_translations = true
end
