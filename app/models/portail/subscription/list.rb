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

      # Les flux abonnés, mais seulement par l'API : une habilitation sur l'un d'eux n'ouvre aucun télédossier
      # au portail. Un abonnement au portail ou sans canal encore choisi au même flux suffit à l'en sortir.
      def api_only_data_stream_codes = data_stream_codes - grantable_data_stream_codes

      # Les flux sur lesquels l'ajout d'un agent peut l'habiliter, chacun une fois : tout abonnement sauf par
      # l'API, dont le portail n'affiche pas les dossiers, quel que soit son état. Inactif, suspendu, refusé,
      # programmé ou sans canal encore choisi, il se prend à l'avance : l'habilitation ne donne rien avant
      # l'activation par le portail, et le formulaire le signale.
      def grantable_data_stream_codes = grantable_subscriptions.map(&:data_stream_code)

      # Ce que l'ajout d'un agent propose : un abonnement par flux, dans l'ordre de lecture. D'un flux en
      # doublon, celui en vigueur s'il y en a un, sinon celui au portail : c'est son état que le formulaire
      # montre.
      def grantable_subscriptions
        by_data_stream_name.reject(&:api_access?).group_by(&:data_stream_code).map do |_code, subscriptions|
          subscriptions.find(&:read_package) || subscriptions.find(&:portal_access?) || subscriptions.first
        end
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
