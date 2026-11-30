# frozen_string_literal: true

module API
  module Internal
    module V1
      # Les champs qu'un élément de la liste `memberships` reçoit, qu'il crée un rattachement ou le modifie,
      # et les règles qui les jugent. L'hôte inclut ActiveModel::Attributes et sa normalisation, et dit
      # l'état que la demande laisse : resulting_role, resulting_data_stream_codes, already_grants_all_data_streams?.
      # Chaque hôte déclare `validate :all_data_streams_confirmed, :member_habilitated` en dernier : ces
      # règles lisent valid_on? des règles propres à l'hôte (le rôle, `missing`), sans quoi les codes
      # peuvent valoir nil.
      module MembershipFields
        extend ActiveSupport::Concern
        # Avant les règles d'état, qui lisent valid_on?(:data_stream_codes) : la forme de la liste est jugée d'abord.
        include DataStreamCodesList

        SCALAR_ATTRIBUTES = %i[role job_title phone_number mobile_phone_number].freeze
        # Le drapeau confirme une demande sans être un champ du rattachement.
        ACCEPTED_KEYS = [:_destroy, *SCALAR_ATTRIBUTES, :data_stream_codes, :all_data_streams, :siret, :insee_code].freeze

        included do
          # Sans type : seul le booléen JSON est admis, jamais converti. Faux par défaut.
          attribute :_destroy, default: false
          # Typés en chaîne : une valeur qui n'en est pas une devient sa représentation, que l'inclusion et
          # le format refusent. Rails admettrait sinon dans `inclusion` une liste de rôles valides.
          attribute :role, :string
          attribute :phone_number, :string
          attribute :mobile_phone_number, :string
          # Comme pour l'enregistrement d'un agent : une valeur qui n'est pas une chaîne échoue au format
          # pour une création, et diffère de celle du rattachement pour une modification.
          attribute :siret, :string
          attribute :insee_code, :string
          # Sans type : une liste deviendrait une fonction valide par sa représentation. Toute valeur
          # reçue est gardée telle quelle pour être refusée, jamais convertie.
          attribute :job_title
          # Sans type, comme _destroy. Faux par défaut.
          attribute :all_data_streams, default: false

          # La normalisation de l'enregistrement : la valeur vérifiée est celle qui sera écrite. Une chaîne
          # vide vaut nil, et efface le numéro.
          normalizes :phone_number, :mobile_phone_number, with: ->(number) { Membership.normalize_value_for(:phone_number, number) }
          # Une chaîne vide vaut absence, comme pour la civilité : un formulaire HTML envoie « » pour un champ
          # laissé vide. Toute valeur qui n'est pas une chaîne reste telle quelle, pour être refusée.
          normalizes :job_title, with: ->(title) { title.is_a?(String) ? title.presence : title }

          validate :destroy_boolean
          validates :job_title, length: {maximum: 255}, if: -> { job_title.is_a?(String) }
          validate :job_title_text
          validates :phone_number, :mobile_phone_number, format: {with: PhoneNumber::E164_FORMAT}, allow_nil: true
          validate :all_data_streams_boolean
        end

        # Une vérification ne porte que sur des champs valides : les autres ont déjà leur motif.
        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }

        private

        # Pas d'`inclusion` : Rails y admet une liste dont chaque élément est dans l'ensemble, [true] compris.
        def destroy_boolean
          errors.add(:_destroy, :inclusion, value: _destroy) unless [true, false].include?(_destroy)
        end

        def job_title_text
          errors.add(:job_title, :invalid) unless job_title.nil? || job_title.is_a?(String)
        end

        # Pas d'`inclusion`, pour la même raison que _destroy.
        def all_data_streams_boolean
          errors.add(:all_data_streams, :inclusion, value: all_data_streams) unless [true, false].include?(all_data_streams)
        end

        # Une liste vide ouvre à un administrateur local tous les flux de son organisation : décocher son
        # dernier flux lui donnerait plus. Y parvenir exige donc `all_data_streams: true`, sauf s'il y est
        # déjà (un rejeu passe). Le drapeau n'a pas d'autre emploi. À déclarer avant member_habilitated,
        # qui ajoute son motif sur data_stream_codes : la confirmation ne lit que la forme de la liste.
        def all_data_streams_confirmed
          return unless valid_on?(:role, :data_stream_codes, :all_data_streams)

          if !grants_all_data_streams?(resulting_role, resulting_data_stream_codes)
            errors.add(:all_data_streams, :requires_empty_list) if all_data_streams
          elsif !all_data_streams && !already_grants_all_data_streams?
            errors.add(:data_stream_codes, :grants_all_data_streams)
          end
        end

        # Un administrateur local sans habilitation a accès à tous les flux, un membre à aucun. La règle
        # porte sur l'état qui résultera de la demande.
        def member_habilitated
          return unless resulting_role == "member" && valid_on?(:data_stream_codes)

          errors.add(:data_stream_codes, :required_for_member) if resulting_data_stream_codes.empty?
        end

        def grants_all_data_streams?(role, codes) = role == "local_administrator" && codes.empty?
      end
    end
  end
end
