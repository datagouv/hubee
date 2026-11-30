# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément avec `id` de la liste `memberships`, sans `_destroy: true` : la modification partielle
      # du rattachement qu'il désigne. Seules les clés reçues changent ; l'organisation ne se modifie pas.
      class MembershipUpdate
        include ActiveModel::Model
        include ActiveModel::Attributes
        include ActiveModel::Attributes::Normalization
        include MembershipFields

        ORGANIZATION_ATTRIBUTES = %i[siret insee_code].freeze

        attr_reader :membership

        # Une clé absente ne change rien, alors qu'une clé à `null` efface : seule la liste des clés reçues
        # les sépare, car les deux valent nil. Le rôle, lui, ne peut pas être vidé.
        validates :role, presence: true, inclusion: {in: Membership.roles.keys, allow_blank: true}, if: -> { given?(:role) }
        validate :organization_unchanged
        validate :all_data_streams_confirmed, :member_habilitated

        # Le rattachement en paramètre et non en attribut : une clé `membership` reçue ne peut pas le remplacer.
        def initialize(membership, attributes = {})
          @membership = membership
          accepted = attributes.slice(*ACCEPTED_KEYS)
          @given = accepted.keys
          super(**accepted)
        end

        # L'état que la demande laisse : les valeurs reçues, ou celles du rattachement. Celles-ci peuvent
        # changer d'ici l'écriture : la liste reconstruit l'élément sous le verrou.
        def resulting_role = given?(:role) ? role : membership.role

        def resulting_data_stream_codes = given?(:data_stream_codes) ? data_stream_codes : membership.data_stream_codes

        def organization_key = [membership.organization_link.siret, membership.organization_link.insee_code]

        # À lire sur un form validé. Les codes déjà accordés ne sont pas revérifiés : un code disparu du
        # référentiel ne doit pas bloquer la correction d'un autre champ.
        def data_stream_codes_to_verify
          return [] unless given?(:data_stream_codes) && valid_on?(:data_stream_codes)

          data_stream_codes - membership.data_stream_codes
        end

        # `{champ: [avant, après]}` des champs reçus qui diffèrent, à lire sur un form valide. Les codes se
        # comparent comme des ensembles et se rendent triés : leur ordre ne dit rien.
        def changes
          (@given & [*SCALAR_ATTRIBUTES, :data_stream_codes])
            .to_h { [it, [comparable(it, membership.public_send(it)), comparable(it, public_send(it))]] }
            .reject { |_, (before, after)| before == after }
        end

        private

        def given?(attribute) = @given.include?(attribute)

        def already_grants_all_data_streams? = grants_all_data_streams?(membership.role, membership.data_stream_codes)

        def comparable(field, value) = (field == :data_stream_codes) ? value&.sort : value

        # Présente, la clé doit valoir celle du rattachement : ignorée, une demande d'en changer passerait
        # pour faite. Égale, elle passe : un appelant peut renvoyer l'élément tel qu'il l'a lu.
        def organization_unchanged
          (@given & ORGANIZATION_ATTRIBUTES).each do |attribute|
            errors.add(attribute, :immutable) unless public_send(attribute) == membership.organization_link.public_send(attribute)
          end
        end
      end
    end
  end
end
