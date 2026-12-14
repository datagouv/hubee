# frozen_string_literal: true

module Portail
  # Ce que la fenêtre d'attente d'un téléchargement dit de lui, décidé à l'affichage d'après sa
  # taille. Une fourchette, jamais un compte à rebours : l'estimation ne repose que sur un débit
  # moyen. Le contrôleur `download-wait` lit ces valeurs sur le lien cliqué.
  module DownloadWaitHelper
    # Par seconde. Mesures du 11/12 : le portail lit toute la pièce avant d'en envoyer le premier
    # octet, à ce débit, quelle que soit la taille. À revoir quand il relaiera au fil de l'eau.
    PREPARATION_RATE = 19.megabytes
    # Le moment où l'on commence à percevoir l'attente. Pas d'éclair pour autant : une fenêtre
    # ouverte reste au moins STARTED_DURATION, le temps de lire que le fichier part.
    OPEN_DELAY = 1.second
    STARTED_DURATION = 1.second
    # Au-delà, la fenêtre cesse d'attendre un signal qui peut ne jamais venir.
    FALLBACK_MINIMUM = 2.minutes
    FALLBACK_FACTOR = 3
    # Borne haute de chaque fourchette ; au-delà de la dernière, « plusieurs minutes ».
    RANGES = {under_a_minute: 1.minute, one_to_two_minutes: 2.minutes, two_to_five_minutes: 5.minutes}.freeze

    def download_wait_range(byte_size)
      return if byte_size.nil?

      key = download_wait_bounds(byte_size)&.first || :several_minutes
      t("portail.download_wait.ranges.#{key}")
    end

    def download_wait_fallback_ms(byte_size)
      fallback = byte_size.nil? ? FALLBACK_MINIMUM : [download_wait_estimate(byte_size) * FALLBACK_FACTOR, FALLBACK_MINIMUM].max
      fallback.in_milliseconds.to_i
    end

    # Passé la borne haute de sa fourchette, la fenêtre dit que c'est plus long que prévu.
    def download_wait_overdue_ms(byte_size)
      return if byte_size.nil?

      download_wait_bounds(byte_size)&.last&.in_milliseconds&.to_i
    end

    # Les attributs d'un lien actif : sans taille connue, ni fourchette ni borne.
    def download_wait_link_data(kind:, name:, byte_size:)
      {turbo: false, action: "click->download-wait#start", download_wait_target: "link",
       download_wait_kind_param: kind, download_wait_name_param: name,
       download_wait_range_param: download_wait_range(byte_size),
       download_wait_fallback_param: download_wait_fallback_ms(byte_size),
       download_wait_overdue_param: download_wait_overdue_ms(byte_size)}.compact
    end

    private

    def download_wait_estimate(byte_size) = (byte_size.to_f / PREPARATION_RATE).seconds

    def download_wait_bounds(byte_size)
      estimate = download_wait_estimate(byte_size)
      RANGES.find { |_key, bound| estimate < bound }
    end
  end
end
