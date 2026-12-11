# frozen_string_literal: true

module Portail
  # Le bandeau d'information importante, réglé par l'exploitation : il paraît dès que NOTICE_TITLE
  # est renseigné et disparaît quand on l'efface, sans livraison de code.
  module NoticeHelper
    # Les trois bandeaux génériques du DSFR ; les autres (vigilance météo, attentat…) lui sont réservés.
    NOTICE_TYPES = %w[info warning alert].freeze

    def notice_title = ENV["NOTICE_TITLE"].presence

    def notice_description = ENV["NOTICE_DESCRIPTION"].presence

    # Une couleur inconnue retombe sur l'information : le message compte plus que sa teinte.
    def notice_type = ENV["NOTICE_TYPE"].presence_in(NOTICE_TYPES) || "info"
  end
end
