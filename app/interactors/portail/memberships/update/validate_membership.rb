# frozen_string_literal: true

module Portail
  module Memberships
    class Update
      # Tout se juge ici, et se montre en une fois ; l'écriture (Register) ne rencontre plus que le refus né
      # d'une modification simultanée.
      class ValidateMembership
        include Interactor

        def call
          context.before = Update.traced_state(membership)
          membership.assign_attributes(changed_attributes)
          assign_data_stream_codes if access_updated?
          membership.validate
          validate_data_stream_codes if access_updated?
          context.fail! if membership.errors.any?
        end

        private

        def membership = context.membership

        # Un champ laissé vide sur une valeur absente ne change rien : NULL en base, "" à l'envoi.
        def changed_attributes = context.attributes.reject { |name, value| value.blank? && membership[name].blank? }

        # Sans flux reçus, l'accès ne se modifie pas : son propre rattachement.
        def access_updated? = !context.data_stream_codes.nil?

        def validate_data_stream_codes
          unsubscribed_codes.each { membership.errors.add(:data_stream_codes, :not_subscribed, code: it) }
          membership.errors.add(:data_stream_codes, :required_when_restricted) if restricted_without_data_stream?
        end

        def codes_before = context.before.fetch("data_stream_codes")

        def grantable_codes = context.subscriptions.grantable_data_stream_codes

        # Le formulaire propose les flux de l'ajout. Les habilitations qu'il ne montre pas (abonnement retiré,
        # flux reçu par l'API) restent, sauf quand l'administrateur local passe à tous les flux, qui les couvre.
        def assign_data_stream_codes
          membership.data_stream_codes = every_data_stream? ? [] : context.data_stream_codes + (codes_before - grantable_codes)
        end

        def every_data_stream?
          membership.local_administrator? && context.data_stream_codes.compact_blank.empty? && context.data_stream_scope != "some"
        end

        # Quoi que le navigateur ait posté : ne s'ajoutent que les flux proposés.
        def unsubscribed_codes = membership.data_stream_codes - grantable_codes - codes_before

        def restricted_without_data_stream?
          context.data_stream_scope == "some" && membership.local_administrator? && membership.data_stream_codes.empty?
        end
      end
    end
  end
end
