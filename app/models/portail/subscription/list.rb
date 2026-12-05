# frozen_string_literal: true

module Portail
  class Subscription
    # Les abonnements d'une organisation, tels que la frontière les rend : la liste complète, et
    # ce que le portail en projette.
    class List < Data.define(:subscriptions)
      # Les flux que l'organisation reçoit par le portail, chacun une fois : ce que le filtre
      # propose quand aucune habilitation ne restreint le rattachement.
      def portal_data_stream_codes
        subscriptions.select(&:readable_via_portal?).map(&:data_stream_code).uniq
      end

      # L'intitulé de chaque flux nommé, par code, quel que soit le canal : un intitulé ne
      # confère aucun droit. Sans intitulé, pas d'entrée : le repli sur le code appartient à
      # l'écran.
      def data_stream_names
        subscriptions.select { |subscription| subscription.data_stream_name.present? }
          .to_h { |subscription| [subscription.data_stream_code, subscription.data_stream_name] }
      end

      # Les flux auxquels l'organisation est abonnée, chacun une fois, quels que soient le canal et
      # l'état : un abonnement inactif ou par l'API rend cohérente une habilitation sur son flux.
      def data_stream_codes = subscriptions.map(&:data_stream_code).uniq

      # Ce que l'ajout d'un agent propose, en paires [code, intitulé] : chaque flux abonné une fois, dans
      # l'ordre de lecture, le code tenant lieu de l'intitulé manquant. Mêmes flux que `data_stream_codes`,
      # que l'ajout relit à l'envoi.
      def grantable_data_streams
        by_data_stream_name
          .map { |subscription| [subscription.data_stream_code, subscription.data_stream_display_name] }
          .uniq(&:first)
      end

      # Pour une lecture humaine : sans accent ni casse, sinon « État civil » passerait après « Z ».
      def by_data_stream_name
        subscriptions.sort_by do |subscription|
          I18n.transliterate(subscription.data_stream_display_name).downcase
        end
      end
    end
  end
end
