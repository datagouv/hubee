# frozen_string_literal: true

module API
  module Internal
    module V1
      # La demande d'enregistrement d'un agent : identité et un seul rattachement. Les règles du rattachement
      # sont celles du modèle : le form construit en mémoire le rattachement à créer et recopie ses motifs. Il
      # ne porte que ce que le modèle ne juge pas : l'identité (posée sur un agent nouveau seulement, mais
      # jugée pour tous), l'organisation, un rôle et une liste de codes obligatoires, et les champs propres
      # à la route (`send_invitation`, `source_info`).
      class AgentCreateForm
        include ActiveModel::Model
        include ActiveModel::Attributes
        include ActiveModel::Attributes::Normalization

        MEMBERSHIP_ATTRIBUTES = %i[siret insee_code role job_title phone_number mobile_phone_number data_stream_codes].freeze
        # Les motifs du rattachement que le form recopie. Ceux de l'agent et de l'organisation (déjà rattaché,
        # même SIRET) sont l'affaire de CheckMemberships, en 409.
        MEMBERSHIP_RULES = %i[role data_stream_codes job_title phone_number mobile_phone_number].freeze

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

        validates :email, presence: true, format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true},
          length: {maximum: Agent::EMAIL_MAX_LENGTH}
        # La base donne « member » par défaut : seul ce contrôle empêche un rôle oublié d'en devenir un.
        validates :first_name, :last_name, :siret, :insee_code, :role, presence: true
        validates :siret, format: {with: OrganizationLink::SIRET_FORMAT}, allow_blank: true
        validates :civility, inclusion: {in: Agent.civilities.keys}, allow_nil: true
        validate :send_invitation_boolean
        validate :source_info_well_formed
        validate :data_stream_codes_present
        validate :data_stream_codes_list
        validate :data_stream_codes_without_blank
        # En dernier : un champ qui a déjà son motif ne reçoit pas celui du modèle.
        validate :membership_rules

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

        # Le form est le seul rattachement demandé, et il est à créer : il se donne lui-même aux étapes partagées
        # avec la modification, quand ce qu'elles examinent est bien formé.
        def new_memberships = valid_on?(:siret, :insee_code) ? [self] : []

        def requested_memberships = valid_on?(:data_stream_codes) ? [self] : []

        def data_stream_codes_to_verify = membership.data_stream_codes

        def data_stream_codes_given? = @data_stream_codes_given

        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }

        # Le rattachement à créer, construit une fois, que Create::Register enregistre. L'identité n'est posée
        # que sur un agent nouveau : celle d'un agent connu, rafraîchie par ProConnect à la connexion, n'est
        # jamais corrigée par l'enregistrement. L'organisation, vérifiée ensuite au référentiel, n'est pas
        # encore écrite.
        def membership
          @membership ||= Membership.new(
            email:, organization_link: OrganizationLink.find_or_initialize_by(siret:, insee_code:),
            role:, job_title:, phone_number:, mobile_phone_number:
          ).tap do |built|
            built.data_stream_codes = data_stream_codes if data_stream_codes_given? && code_list?
            built.agent.assign_attributes(first_name:, last_name:, civility:) if built.agent.new_record?
          end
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

        def data_stream_codes_list
          errors.add(:data_stream_codes, :not_a_list) if data_stream_codes_given? && !code_list?
        end

        # Le modèle écarte un code vide, case cachée d'un formulaire. Sans confirmation de tous les flux à
        # l'enregistrement, `[""]` ferait d'un administrateur local un administrateur de tous les flux.
        def data_stream_codes_without_blank
          return unless code_list?

          data_stream_codes.select(&:blank?).uniq.each { errors.add(:data_stream_codes, :invalid_code, code: it.strip) }
        end

        # `null` vaudrait une liste vide : tous les flux pour un administrateur local. Le modèle lève sur
        # toute autre valeur qu'une liste de chaînes.
        def code_list? = data_stream_codes.is_a?(Array) && data_stream_codes.all?(String)

        # Recopiés sous les attributs du form, dans ses mots. Un motif du form sur le même champ prime ; un
        # code vide laisse passer ceux des autres codes, comme quand le form les jugeait tous.
        def membership_rules
          judged = MEMBERSHIP_RULES.select { valid_on?(it) }
          judged_codes = blank_codes_only? ? %i[invalid_code too_many] : []
          membership.validate
          membership.errors.each do |error|
            relayed = judged.include?(error.attribute) || (error.attribute == :data_stream_codes && judged_codes.include?(error.type))
            errors.add(error.attribute, error.type, **error.options) if relayed
          end
        end

        def blank_codes_only?
          reasons = errors.details[:data_stream_codes]
          reasons.any? && reasons.all? { it[:error] == :invalid_code }
        end
      end
    end
  end
end
