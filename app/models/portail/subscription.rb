# frozen_string_literal: true

module Portail
  # L'abonnement d'une organisation à un flux, dans le modèle V2 : des permissions et un mode
  # d'accès, pas de statut. Le flux y est référencé par son code, comme sur un télédossier, et son
  # nom voyage à plat : l'amont ne le sert qu'avec l'abonnement. Homonyme de ::Subscription, le
  # modèle ActiveRecord : dans `module Portail`, un `Subscription` nu résout vers cette constante-ci.
  # L'abonnée est celle que l'amont a servie, confrontée au rattachement par la policy.
  # read_package_from est la date d'effet de read_package : depuis quand l'organisation lit, ou à
  # partir de quand elle lira (activation planifiée) ; nil quand elle ne lit pas. Les réglages se
  # saisissent par Portail::SubscriptionSettingsForm.
  class Subscription < Data.define(:id, :subscriber, :data_stream_code, :data_stream_name, :read_package, :create_package,
    :read_package_from, :access_mode)
    PORTAL_ACCESS = "portal"
    API_ACCESS = "api"
    ACCESS_MODES = [PORTAL_ACCESS, API_ACCESS].freeze

    # Ce qui fait proposer un flux au filtre : l'organisation le reçoit, et par le portail.
    # L'amont ne sert pour l'heure que les dossiers de ces abonnements-là.
    def readable_via_portal? = read_package && portal_access?

    # Le canal dont le portail affiche les dossiers. Sans canal (des abonnements inactifs n'en ont pas),
    # ni portail ni API.
    def portal_access? = access_mode == PORTAL_ACCESS

    # Un abonnement tout juste créé : son canal, portail ou API, se choisit à l'activation.
    def channel_undecided? = access_mode.nil?

    # Le seul canal où un éditeur peut se connecter à la place de l'organisation.
    def api_access? = access_mode == API_ACCESS

    # Jamais activé : ni lecture, ni date, ni canal. Un abonnement qui a déjà eu un canal se réactive.
    def awaiting_activation? = !read_package && read_package_from.nil? && channel_undecided?

    # L'organisation lira à partir d'une date à venir : l'amont la sert, la lecture n'est pas ouverte.
    def scheduled_activation? = !read_package && read_package_from.present?

    # Le client OAuth ne sert qu'à un abonnement API qui lit ou lira : inactif, l'abonnement ne fait
    # rien arriver à son logiciel. Planifiée, l'activation a déjà créé le client, que l'amont sert :
    # l'organisation prépare son logiciel avant la date.
    def credentials_available? = api_access? && (read_package || scheduled_activation?)

    # Ce par quoi l'écran désigne le flux, comme data_stream_label : le code quand le nom manque.
    def data_stream_display_name = data_stream_name || data_stream_code
  end
end
