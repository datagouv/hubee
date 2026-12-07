# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de `memberships` avec l'`id` d'un rattachement de l'agent : sa modification partielle.
      # Seules les clés reçues changent ; l'organisation ne se modifie pas.
      class MembershipUpdate < DesiredMembership
        attr_reader :membership

        validates_with StringValidator, attributes: STRING_ATTRIBUTES
        validate :active_boolean
        validate :organization_unchanged
        validates_with MembershipRulesValidator
        validate :all_data_streams_consistent

        def initialize(membership, attributes)
          super(attributes)
          @membership = membership
        end

        def siret = membership.organization_link.siret

        def insee_code = membership.organization_link.insee_code

        # Propre à la modification : un rattachement se crée actif.
        def active = given?("active") ? @attributes["active"] : membership.active

        def final_state = {**super, active:}

        def self.state_of(membership) = {**super, active: membership.active}

        # Ce que la modification change, avant et après ; vide pour un rattachement renvoyé à l'identique.
        def changes
          before = self.class.state_of(membership)
          final_state.filter_map { |key, value| [key, [before[key], value]] if before[key] != value }.to_h
        end

        # Seuls les codes que l'appel ajoute : ceux déjà détenus ont été vérifiés à leur attribution, et un
        # abonnement qui a pris fin ne doit pas bloquer la correction d'un autre champ.
        def data_stream_codes_to_verify = data_stream_codes - membership.data_stream_codes

        private

        def current(attribute) = membership.public_send(attribute)

        def already_unrestricted? = membership.local_administrator? && membership.data_stream_codes.empty?

        # Pas d'`inclusion` : Rails y admet une liste dont chaque élément est dans l'ensemble, [true] compris.
        def active_boolean
          value = @attributes["active"]
          errors.add(:active, :inclusion, value:) if given?("active") && ![true, false].include?(value)
        end

        # Présente, la clé doit valoir celle du rattachement : ignorée, une demande d'en changer passerait
        # pour faite. Égale, elle passe : un appelant peut renvoyer l'élément tel qu'il l'a lu.
        def organization_unchanged
          link = membership.organization_link
          errors.add(:siret, :immutable) if given?("siret") && @attributes["siret"] != link.siret
          errors.add(:insee_code, :immutable) if given?("insee_code") && @attributes["insee_code"] != link.insee_code
        end
      end
    end
  end
end
