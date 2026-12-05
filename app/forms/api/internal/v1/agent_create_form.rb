# frozen_string_literal: true

module API
  module Internal
    module V1
      # La demande d'enregistrement d'un agent : identité et un seul rattachement.
      class AgentCreateForm
        include ActiveModel::Model
        include ActiveModel::Attributes
        include ActiveModel::Attributes::Normalization
        include FieldValidity

        MEMBERSHIP_ATTRIBUTES = %i[siret insee_code role job_title phone_number mobile_phone_number data_stream_codes].freeze

        attribute :email, :string
        attribute :first_name, :string
        attribute :last_name, :string
        attribute :civility, :string
        attribute :siret, :string
        attribute :insee_code, :string
        attribute :role, :string
        attribute :job_title, :string
        attribute :phone_number, :string
        attribute :mobile_phone_number, :string
        attribute :data_stream_codes
        # Sans type : toute valeur reçue est gardée telle quelle pour être refusée, jamais convertie.
        attribute :send_invitation, default: false
        attribute :source_info

        # Les normalisations des modèles : la valeur vérifiée est celle qui sera écrite et cherchée.
        normalizes :email, with: ->(email) { Agent.normalize_value_for(:email, email) }
        # Une chaîne vide vaut absence : un appelant peut relayer ainsi un champ non renseigné.
        normalizes :civility, with: ->(civility) { civility.presence }
        normalizes :phone_number, :mobile_phone_number, with: ->(number) { Membership.normalize_value_for(:phone_number, number) }
        normalizes :data_stream_codes, with: ->(codes) { MembershipRulesValidator.normalize_data_stream_codes(codes) }

        validates :email, presence: true, format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true}
        validates :first_name, :last_name, :siret, :insee_code, presence: true
        validates :civility, inclusion: {in: Agent.civilities.keys}, allow_nil: true
        validate :send_invitation_boolean
        validate :source_info_well_formed
        validate :data_stream_codes_present
        validates_with MembershipRulesValidator

        # Le nom que le référentiel donne à l'organisation, posé par sa vérification (Shared::CheckOrganizations).
        attr_accessor :organization_name

        def initialize(membership: {}, **identity)
          super(**identity, **membership)
        end

        # Ces deux setters notent que leur clé a été transmise. `new` ne les appelle que pour une clé reçue
        # (le contrôleur ne la passe que si le JSON la contient), jamais pour la valeur par défaut.
        # Une clé absente et une clé à `null` valent toutes deux nil : seul ce drapeau les sépare.

        # Absente, la liste est refusée (`missing`) : la croire vide donnerait tous les flux à un
        # administrateur local. À `null`, ce n'est pas une liste (`not_a_list`).
        def data_stream_codes=(codes)
          @data_stream_codes_given = true
          super
        end

        # Absente, la source n'est pas tracée ; à `null`, elle est refusée.
        def source_info=(info)
          @source_info_given = true
          super
        end

        # Les entrées que vérifient les étapes partagées avec la modification : le form lui-même, seul
        # rattachement demandé, quand ce qu'elles examinent est valide.
        def organization_entries = valid_on?(:siret, :insee_code) ? [self] : []

        def data_stream_entries = valid_on?(:data_stream_codes) ? [self] : []

        def data_stream_codes_to_verify = data_stream_codes

        def data_stream_codes_given? = @data_stream_codes_given

        # Ce que l'écriture partagée (Hubee::Shared::RegisterAgent) lit de la demande.
        def registration
          Hubee::AgentRegistration.new(
            email:, first_name:, last_name:, civility:, siret:, insee_code:, role:, data_stream_codes:,
            job_title:, phone_number:, mobile_phone_number:, send_invitation:, source_info:
          )
        end

        # Les motifs reprennent l'imbrication du payload, enveloppe `agent` en moins.
        def error_details
          details = errors.to_hash
          membership = details.extract!(*MEMBERSHIP_ATTRIBUTES)
          membership.empty? ? details : details.merge(membership:)
        end

        private

        # Pas d'`inclusion` : Rails y admet une liste dont chaque élément est dans l'ensemble, [true] compris.
        def send_invitation_boolean
          errors.add(:send_invitation, :inclusion, value: send_invitation) unless [true, false].include?(send_invitation)
        end

        def source_info_well_formed
          errors.add(:source_info, :invalid) if @source_info_given && !well_formed_source_info?
        end

        def well_formed_source_info?
          source_info.is_a?(Hash) && source_info.all? { |key, value| admitted_source_info?(key, value) }
        end

        def admitted_source_info?(key, value)
          case key
          when "import" then [true, false].include?(value)
          when "job_id", "report_id" then value.nil? || value.is_a?(Integer)
          else false
          end
        end

        # Toujours exigée à l'enregistrement : la croire vide donnerait tous les flux à un administrateur local.
        def data_stream_codes_present
          errors.add(:data_stream_codes, :missing) unless data_stream_codes_given?
        end
      end
    end
  end
end
