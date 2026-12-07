# frozen_string_literal: true

module API
  module Internal
    module V1
      # La demande de modification d'un agent, lue dans le JSON brut. Le form l'affecte aux modèles (attributs
      # imbriqués), qui portent les règles, et relaie leurs motifs. Il ne juge que ce que Rails accepterait à
      # tort : la forme de la liste, `_destroy` et `active` (Rails lirait toute valeur comme un booléen), les
      # `id` (Rails lèverait, ou créerait sur un `id` nul), l'organisation et la confirmation de tous les flux.
      # Un élément refusé n'est pas affecté aux modèles.
      class AgentUpdateForm
        include ActiveModel::Validations

        # Arrête un appel abusif : une fiche compte une poignée de rattachements.
        MAX_MEMBERSHIPS = 10
        # Les formes d'un booléen dans un formulaire : `_destroy` et `active`.
        FORM_BOOLEANS = [true, false, "true", "false", "1", "0", 1, 0].freeze
        REMOVAL_VALUES = [true, "true", "1", 1].freeze
        MEMBERSHIP_ATTRIBUTES = %w[role data_stream_codes job_title phone_number mobile_phone_number].freeze
        # Une chaîne vide les efface : un formulaire envoie ainsi un champ non renseigné.
        OPTIONAL_ATTRIBUTES = %w[job_title phone_number mobile_phone_number].freeze
        # Un motif de Rails sur un élément : `memberships[<index des attributs>].<attribut>`.
        NESTED_ERROR = /\Amemberships\[(\d+)\]\.(.+)\z/

        attr_reader :agent, :payload

        # `agent` : rattachements, organisations et flux préchargés ; `payload` : le contenu de `agent`.
        def initialize(agent:, payload:)
          @agent = agent
          @payload = payload
          @elements = []
          @assigned = []
        end

        # Une seule fois : l'affectation à l'agent ne se rejoue pas.
        def valid?(_context = nil)
          return !rejected? if @judged

          @judged = true
          assign_identity
          assign_memberships if payload.key?("memberships")
          agent.validate
          relay_membership_errors
          judge_all_data_streams
          !rejected?
        end

        alias_method :validate, :valid?

        def rejected? = email_taken? || error_details.any?

        # Rendue en 409 par le refus `email_taken`, pas en motif.
        def email_taken? = agent.errors.of_kind?(:email, :taken)

        def new_memberships = @assigned.select { it.membership.new_record? }

        def requested_memberships = @assigned.reject(&:removal?).select { it.valid_on?(:data_stream_codes) }

        # Update::Write vérifie, sous verrou, qu'aucun code ne s'y est ajouté depuis.
        def codes_to_verify = requested_memberships.to_h { [it.position, it.data_stream_codes_to_verify] }

        def requested_membership_at(position) = @elements.find { it.position == position }

        # nil pour un rattachement que la demande ne cite pas.
        def requested_membership_of(membership) = @assigned.find { it.membership.equal?(membership) }

        # Imbriqués comme la requête : un élément par sa position, les motifs de la liste entière sous `base`.
        def error_details
          details = identity_errors
          list = list_errors
          list.empty? ? details : details.merge(memberships: list)
        end

        # La valeur reçue, que les messages citent.
        def read_attribute_for_validation(attribute) = payload[attribute.to_s]

        private

        # Prénom et nom ignorés : ProConnect les réécrit à chaque connexion.
        def assign_identity
          agent.email = payload["email"] if payload.key?("email")
          # Une chaîne vide vaut absence : un appelant peut relayer ainsi un champ non renseigné.
          agent.civility = payload["civility"].presence if payload.key?("civility")
        end

        # @assigned suit l'ordre des attributs : l'index d'un motif de Rails y désigne l'élément.
        def assign_memberships
          list = payload["memberships"]
          return errors.add(:memberships, :not_a_list) unless list.is_a?(Array)
          return errors.add(:memberships, :too_many, count: MAX_MEMBERSHIPS) if list.size > MAX_MEMBERSHIPS

          by_id = agent.memberships.index_by(&:id)
          cited = Set.new
          attributes = list.each_with_index.filter_map { |element, position| read_element(element, position, by_id, cited) }
          agent.memberships_attributes = attributes
          bind_created_memberships
        end

        def read_element(element, position, by_id, cited)
          requested = RequestedMembership.new(position:, element:)
          @elements << requested
          return refuse(requested, :base, :not_an_object) unless element.is_a?(Hash)

          destroy = element["_destroy"]
          return refuse(requested, :_destroy, :inclusion, value: destroy) if element.key?("_destroy") && !FORM_BOOLEANS.include?(destroy)

          removal = REMOVAL_VALUES.include?(destroy)
          attributes = element.key?("id") ? read_designation(requested, by_id, cited, removal) : read_creation(requested, removal)
          @assigned << requested if attributes
          attributes
        end

        # Un `id` n'est cherché que parmi les rattachements de cet agent : celui d'un autre agent reste inconnu,
        # sans rien révéler de lui. L'organisation renvoyée telle quelle est admise ; changée, elle est refusée
        # plutôt qu'ignorée, sans quoi la demande passerait pour faite.
        def read_designation(requested, by_id, cited, removal)
          element = requested.element
          id = element["id"]
          return refuse(requested, :id, :blank) if id.nil?
          return refuse(requested, :id, :unknown) unless id.is_a?(String) && by_id.key?(id)
          return refuse(requested, :id, :duplicated) unless cited.add?(id)
          active = element["active"]
          return refuse(requested, :active, :inclusion, value: active) if element.key?("active") && !FORM_BOOLEANS.include?(active)

          membership = by_id[id]
          link = membership.organization_link
          requested.errors.add(:siret, :immutable) if element.key?("siret") && element["siret"] != link.siret
          requested.errors.add(:insee_code, :immutable) if element.key?("insee_code") && element["insee_code"] != link.insee_code
          refuse_malformed_codes(requested) unless removal
          return if requested.errors.any?

          requested.membership = membership
          removal ? {"id" => id, "_destroy" => true} : {"id" => id, **membership_attributes(element), **element.slice("active")}
        end

        # Rôle et codes obligatoires : un rôle absent vaudrait `member` (défaut de la base), une liste absente
        # tous les flux pour un administrateur local.
        def read_creation(requested, removal)
          return refuse(requested, :id, :blank) if removal

          element = requested.element
          siret = element["siret"]
          if !siret.is_a?(String) || siret.blank?
            requested.errors.add(:siret, :blank)
          elsif !siret.match?(OrganizationLink::SIRET_FORMAT)
            requested.errors.add(:siret, :invalid, value: siret)
          end
          insee_code = element["insee_code"]
          requested.errors.add(:insee_code, :blank) unless insee_code.is_a?(String) && insee_code.present?
          requested.errors.add(:role, :blank) if element["role"].blank?
          element.key?("data_stream_codes") ? refuse_malformed_codes(requested) : requested.errors.add(:data_stream_codes, :missing)
          return if requested.errors.any?

          {"organization_link" => OrganizationLink.find_or_initialize_by(siret:, insee_code:), **membership_attributes(element)}
        end

        # `null` vaudrait une liste vide : tous les flux pour un administrateur local.
        def refuse_malformed_codes(requested)
          codes = requested.element.fetch("data_stream_codes", [])
          requested.errors.add(:data_stream_codes, :not_a_list) unless codes.is_a?(Array) && codes.all?(String)
        end

        def membership_attributes(element)
          element.slice(*MEMBERSHIP_ATTRIBUTES).to_h { |name, value| [name, (OPTIONAL_ATTRIBUTES.include?(name) && value == "") ? nil : value] }
        end

        # Rails construit les créations dans l'ordre des attributs, à la suite des rattachements chargés.
        def bind_created_memberships
          created = agent.memberships.target.select(&:new_record?)
          @assigned.select { it.membership.nil? }.zip(created).each { |requested, membership| requested.membership = membership }
        end

        def refuse(requested, attribute, type, **options)
          requested.errors.add(attribute, type, **options)
          nil
        end

        # Les motifs des habilitations doublent ceux de `data_stream_codes` : écartés.
        def relay_membership_errors
          agent.errors.each do |error|
            match = error.attribute.to_s.match(NESTED_ERROR)
            next unless match

            requested = @assigned.fetch(match[1].to_i)
            relay(requested, match[2], error)
          end
        end

        # Les deux motifs d'organisation du modèle vont sous `siret`, dans les mots du contrat.
        def relay(requested, attribute, error)
          case attribute
          when /\Adata_stream_accesses/ then nil
          when "agent_id" then requested.errors.add(:siret, :organization_already_attached)
          when "organization_link" then requested.errors.add(:siret, :siret_already_attached)
          else requested.errors.import(error.inner_error, attribute: attribute.to_sym)
          end
        end

        # L'accès à tous les flux se confirme : décocher le dernier flux d'un administrateur local lui ouvrirait
        # tout. Celui qui y a déjà accès n'a pas à le confirmer de nouveau.
        def judge_all_data_streams
          @assigned.reject(&:removal?).each do |requested|
            next unless requested.valid_on?(:role, :data_stream_codes)

            judge_all_data_streams_of(requested)
          end
        end

        def judge_all_data_streams_of(requested)
          membership = requested.membership
          element = requested.element
          value = element["all_data_streams"]
          unrestricted = membership.local_administrator? && membership.data_stream_codes.empty?

          if element.key?("all_data_streams") && ![true, false].include?(value)
            requested.errors.add(:all_data_streams, :inclusion, value:)
          elsif unrestricted && !already_unrestricted?(requested) && value != true
            requested.errors.add(:all_data_streams, :required)
          elsif value == true && !unrestricted
            requested.errors.add(:all_data_streams, :inconsistent)
          end
        end

        def already_unrestricted?(requested)
          membership = requested.membership
          membership.persisted? && membership.attribute_in_database(:role) == "local_administrator" &&
            requested.data_stream_codes_before.empty?
        end

        # L'adresse prise est exceptée : rendue en 409.
        def identity_errors
          details = errors.to_hash.except(:memberships)
          agent.errors.each do |error|
            attribute = error.attribute.to_s
            next if attribute.start_with?("memberships") || (attribute == "email" && error.type == :taken)

            (details[error.attribute] ||= []) << error.message
          end
          details
        end

        def list_errors
          base = errors[:memberships] + agent.errors[:memberships]
          list = base.empty? ? {} : {base:}
          @elements.each { list[it.position.to_s] = it.errors.to_hash if it.errors.any? }
          list
        end
      end
    end
  end
end
