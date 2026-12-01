source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
# Plancher de sécurité : 8.1.4.1 corrige 21 avis, dont GHSA-f3w6-w445-fwh9 (Active Storage, critique).
gem "rails", "~> 8.1.4", ">= 8.1.4.1"
# Traductions françaises des messages du framework — validations, dates, nombres.
# L'application tourne en fr (config.i18n.default_locale), mais Rails ne livre que
# l'anglais : sans cette gem, la moindre erreur de validation affiche
# « Translation missing » à l'agent.
gem "rails-i18n"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use postgresql as the database for Active Record
gem "pg", "~> 1.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"

# Frontend : DSFR (Design System de l'État) via gems — pas de npm (réduction surface supply chain)
gem "dsfr-assets"
gem "dsfr-form_builder"

# Vérification JWT/JWKS des jetons ProConnect (id_token et userinfo) — utilisée
# directement par TokenVerifier et Client, déclarée explicitement (tirée aussi par
# openid_connect).
gem "json-jwt"

# Authentification ProConnect (OIDC), via Portail::ProConnect::Client
gem "openid_connect"

# Serveur OAuth2 de l'API V2 (flux client_credentials seul)
gem "doorkeeper", "~> 5.9"

# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt"

# Authorization with Pundit [https://github.com/varvet/pundit]
gem "pundit"

# Pagination for API [https://github.com/ddnexus/pagy]
gem "pagy"

# State machine for model workflows [https://github.com/aasm/aasm]
gem "aasm"

# Business logic interactors [https://github.com/collectiveidea/interactor]
gem "interactor"

# Error monitoring [https://github.com/getsentry/sentry-ruby]
gem "sentry-ruby"
gem "sentry-rails"

# Client API Hubee V1 (gem privée)
# Groupe dédié (hors default) pour pouvoir l'exclure du bundle via BUNDLE_WITHOUT=hub_api_v1
# là où la source GitLab privée est injoignable — ex. CI GitHub Actions (analyse statique +
# sécurité). Conséquence : la gem n'est pas auto-requise par Bundler.require ; la requérir
# explicitement à l'endroit qui la consomme.
# HUB_API_V1_PATH=../hub-api-v1 substitue un checkout local au tag si nécessaire
# La 3.0.0 exige l'identité d'appelant (HUB_API_EDITOR_NAME, HUB_API_APPLICATION_NAME,
# HUB_API_SOFTWARE_VERSION) : KeyError au premier appel si l'une manque.
group :hub_api_v1 do
  if (path = ENV["HUB_API_V1_PATH"])
    gem "hub-api-v1", path: path, require: "hub_api_v1"
  else
    # ⚠️ PROVISOIRE (#960) : branche de la MR de la gem, en attendant sa fusion. Repasser sur
    # tag: "6.0.0" avant de fusionner cette PR.
    gem "hub-api-v1", git: "https://gitlab.hubee.numerique.gouv.fr/hubee/v2/hub-api-v1.git", branch: "feat/960-telechargement-par-blocs", require: "hub_api_v1"
  end
end

# Archive zip des pièces d'un télédossier.
gem "rubyzip", "~> 3.6", require: "zip"

# Logs structurés (format logfmt conseillé par le CSIRT), remplace le logger Rails
gem "rails_semantic_logger"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[windows jruby]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"

# Catch unsafe database migrations [https://github.com/ankane/strong_migrations]
# Chargée dans tous les environnements : l'entrypoint Docker joue db:prepare en
# production, les checks doivent donc protéger aussi les migrations prod — et
# l'initializer référence la constante à chaque boot, y compris en prod.
gem "strong_migrations"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Ruby style guide, linter, and formatter [https://github.com/standardrb/standard]
  gem "standard", require: false

  # RSpec for unit and request testing [https://rspec.info/]
  gem "rspec-rails"

  # Test data factories [https://github.com/thoughtbot/factory_bot_rails]
  gem "factory_bot_rails"

  # Fake data generation [https://github.com/faker-ruby/faker]
  gem "faker"

  gem "dotenv"
end

group :test do
  # Code coverage analysis [https://github.com/simplecov-ruby/simplecov]
  gem "simplecov", require: false

  # Cucumber for BDD E2E testing [https://cucumber.io/]
  gem "cucumber-rails", require: false
  gem "database_cleaner-active_record"

  # Pilote le Chrome headless des scénarios @javascript
  gem "selenium-webdriver"

  # Additional test helpers
  gem "shoulda-matchers"

  # Stub des appels HTTP ProConnect (discovery + JWKS) dans les specs d'infrastructure
  gem "webmock"
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"

  # Consulter les courriels envoyés en développement [https://github.com/fgrehm/letter_opener_web]
  gem "letter_opener_web"
end
