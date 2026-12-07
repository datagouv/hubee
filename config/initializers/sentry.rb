if ENV["SENTRY_DSN"].present?
  Sentry.init do |config|
    config.dsn = ENV["SENTRY_DSN"]
    config.breadcrumbs_logger = [:active_support_logger, :http_logger]
    config.send_default_pii = false
    # Après `send_default_pii`, dont l'affectation réinitialise `data_collection`. Sans lui, aucun
    # paramètre d'URL ne part : on ne reproduit pas une erreur de la liste des télédossiers. Une liste
    # blanche plutôt qu'une liste noire : le même réglage filtre les `params` des breadcrumbs, corps des
    # formulaires compris, et un paramètre ajouté demain part masqué. Ancrée : Sentry compare par
    # sous-chaîne, et « du » laisserait passer « duration ». Pas `numero` : il mène au dossier d'un usager.
    config.data_collection.url_query_params = Sentry::DataCollection::KeyValueCollection.new(
      mode: :allow_list, terms: %w[statut tri ordre page flux du au].map { /\A#{it}\z/ }
    )
    # Désactivé par défaut dans sentry-rails : sans lui, ce que le code signale par
    # `Rails.error.report` ne partirait nulle part.
    config.rails.register_error_subscriber = true
    # Activé par défaut depuis sentry-rails 7 : enverrait chaque requête HTTP et
    # chaque requête SQL vers Sentry Logs, en plus de nos logs logfmt.
    config.rails.structured_logging.enabled = false
  end
end
