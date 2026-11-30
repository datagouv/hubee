# frozen_string_literal: true

module API
  module Internal
    module V1
      # La demande de modification d'un agent : son adresse, sa civilité et ses rattachements, appliqués
      # à l'état en base. Les règles de l'agent se jugent sur l'état final, comme s'il était déjà écrit :
      # un changement d'organisation (un retrait et une création sur le même SIRET) ne passe par aucun
      # état intermédiaire.
      #
      # Lu dans le JSON brut : une clé absente ne change rien, une valeur du mauvais type a son motif.
      # Le prénom et le nom sont ignorés, ProConnect les réécrit à chaque connexion.
      class AgentUpdateForm
        include ActiveModel::Validations

        # Une fiche d'admin-portal en compte une poignée : la borne arrête un appel abusif, même interne.
        MAX_MEMBERSHIPS = 10
        # La borne d'une adresse (RFC 5321) : le format seul n'en pose aucune.
        EMAIL_MAX_LENGTH = 254

        attr_reader :agent, :payload, :entries

        validate :email_well_formed, :civility_admitted, :memberships_well_formed

        def initialize(agent:, memberships:, payload:)
          @agent = agent
          @memberships = memberships
          @payload = payload
          @entries = build_entries
        end

        def email = given?("email") ? normalized_email : agent.email

        def civility = given?("civility") ? @payload["civility"].presence : agent.civility

        def email_changed? = identity_changes.key?(:email)

        # Ce que la demande change à l'identité, avant et après.
        def identity_changes
          {email: [agent.email, email], civility: [agent.civility, civility]}.reject { |_, (before, after)| before == after }
        end

        # Le form et chacun de ses éléments : un motif sur une ligne refuse toute la demande.
        def rejected? = errors.any? || entries.any? { it.errors.any? }

        def valid?(context = nil)
          super
          !rejected?
        end

        # La valeur reçue, que les messages citent : la liste des rattachements n'a pas de lecteur.
        def read_attribute_for_validation(attribute) = @payload[attribute.to_s]

        # Une vérification ne porte que sur des champs valides : les autres ont déjà leur motif.
        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }

        def creations = entries.grep(MembershipCreation)

        def updates = entries.grep(MembershipUpdate)

        def removals = entries.grep(MembershipRemoval)

        # Les entrées que vérifient les étapes partagées avec l'enregistrement : les organisations des
        # créations, les codes de tout élément qui en apporte.
        def organization_entries = creations.select { it.valid_on?(:siret, :insee_code) }

        # Au-delà de la borne, aucun code n'est demandé au référentiel.
        def data_stream_entries
          return [] if errors.of_kind?(:memberships, :too_many_data_stream_codes)

          codes_carriers
        end

        # Les motifs reprennent l'imbrication de la requête, enveloppe `agent` en moins. Un élément est
        # désigné par sa position, seul repère d'un rattachement à créer ; seuls ceux en erreur figurent.
        def error_details
          details = errors.to_hash.except(:memberships)
          list = errors[:memberships].empty? ? {} : {base: errors[:memberships]}
          entries.each_with_index { |entry, index| list[index.to_s] = entry.errors.to_hash if entry.errors.any? }
          list.empty? ? details : details.merge(memberships: list)
        end

        private

        def given?(key) = @payload.key?(key)

        def normalized_email
          value = @payload["email"]
          value.is_a?(String) ? Agent.normalize_value_for(:email, value) : value
        end

        def build_entries
          list = @payload["memberships"]
          return [] unless list.is_a?(Array) && list.size <= MAX_MEMBERSHIPS

          by_id = @memberships.index_by(&:id)
          cited = Set.new
          list.map { read_entry(it, by_id, cited) }
        end

        # Chaque élément est lu une fois, à la construction : ce qu'il demande décide des règles qui le
        # jugent. Un élément qu'on ne peut pas lire est rejeté avec son seul motif.
        def read_entry(element, by_id, cited)
          return MembershipRejection.new(element, :base, :not_an_object) unless element.is_a?(Hash)

          destroy = element["_destroy"]
          # Pas d'`inclusion` : Rails y admet une liste dont chaque élément est dans l'ensemble, [true] compris.
          if element.key?("_destroy") && ![true, false].include?(destroy)
            return MembershipRejection.new(element, :_destroy, :inclusion, value: destroy)
          end
          return read_designating_entry(element, by_id, cited) if element.key?("id")

          # Un retrait sans `id` ne désigne rien.
          (destroy == true) ? MembershipRejection.new(element, :id, :blank) : MembershipCreation.new(element)
        end

        # Un `id` nul ne désigne rien : ce n'est ni une création, qui se demande sans `id`, ni un retrait à
        # ignorer. Un `id` n'est cherché que parmi les rattachements de cet agent, jamais en base : celui d'un
        # autre agent est inconnu, sans rien révéler de lui. L'inconnu passe avant le doublon.
        def read_designating_entry(element, by_id, cited)
          id = element["id"]
          return MembershipRejection.new(element, :id, :blank) if id.nil?
          return MembershipRejection.new(element, :id, :not_a_string) unless id.is_a?(String)
          return MembershipRejection.new(element, :id, :unknown) unless by_id.key?(id)
          # Le motif va sur la seconde citation, la ligne à corriger.
          return MembershipRejection.new(element, :id, :duplicated) unless cited.add?(id)

          (element["_destroy"] == true) ? MembershipRemoval.new(by_id[id]) : MembershipUpdate.new(by_id[id], element)
        end

        # Les éléments qui apportent des codes bien formés : leurs codes ajoutés se vérifient.
        def codes_carriers = entries.grep(DesiredMembership).select { it.valid_on?(:data_stream_codes) }

        def email_well_formed
          return unless given?("email")

          value = email
          if !(value.nil? || value.is_a?(String))
            errors.add(:email, :not_a_string)
          elsif value.blank?
            errors.add(:email, :blank)
          elsif value.length > EMAIL_MAX_LENGTH
            errors.add(:email, :too_long, count: EMAIL_MAX_LENGTH)
          elsif !value.match?(URI::MailTo::EMAIL_REGEXP)
            errors.add(:email, :invalid, value:)
          end
        end

        def civility_admitted
          return unless given?("civility")

          value = @payload["civility"]
          if !(value.nil? || value.is_a?(String))
            errors.add(:civility, :not_a_string)
          elsif value.present? && !Agent.civilities.key?(value)
            errors.add(:civility, :inclusion, value:)
          end
        end

        def memberships_well_formed
          return unless given?("memberships")

          list = @payload["memberships"]
          return errors.add(:memberships, :not_a_list) unless list.is_a?(Array)
          return errors.add(:memberships, :too_many, count: MAX_MEMBERSHIPS) if list.size > MAX_MEMBERSHIPS

          entries.each(&:validate)
          judge_final_memberships
          bound_data_stream_codes
        end

        # L'état final : les rattachements qui restent, puis les créations. Un élément rejeté ne compte pas,
        # sa ligne est déjà refusée.
        def judge_final_memberships
          rows = final_memberships
          errors.add(:memberships, :at_least_one) if rows.empty?
          refuse_shared_sirets(rows)
        end

        # Au plus un rattachement par SIRET : sur deux, le motif va à la ligne citée le plus bas dans la
        # requête, jamais à un rattachement que la demande ne cite pas. Deux rattachements non cités qui se
        # le partagent (une donnée antérieure à la règle) ne désignent aucune ligne : le motif va à la liste.
        #
        # Le motif dit quoi corriger : la même organisation fait de la ligne un doublon à supprimer ; un
        # autre code INSEE demande de retirer l'ancien rattachement dans le même appel.
        def refuse_shared_sirets(rows)
          rows.group_by { it[:siret] }.each_value do |sharing|
            sharing.sort_by! { it[:position] }
            sharing.each_with_index.drop(1).each do |row, index|
              next refuse_sharing_row(row, sharing.first(index)) if row[:entry]

              errors.add(:memberships, :siret_already_attached) unless errors.added?(:memberships, :siret_already_attached)
            end
          end
        end

        def refuse_sharing_row(row, above)
          same_organization = above.any? { it[:insee_code] == row[:insee_code] }
          row[:entry].errors.add(:siret, same_organization ? :organization_already_attached : :siret_already_attached)
        end

        # Chaque code distinct à vérifier coûte une question à hub-api, chaque élément n'étant borné que seul.
        def bound_data_stream_codes
          codes = codes_carriers.flat_map(&:data_stream_codes_to_verify)
          return if codes.uniq.size <= MembershipRules::MAX_DATA_STREAM_CODES

          errors.add(:memberships, :too_many_data_stream_codes, count: MembershipRules::MAX_DATA_STREAM_CODES)
        end

        def final_memberships
          positioned = entries.each_with_index
          cited = positioned.filter_map { |entry, index| [entry.membership, [entry, index]] if entry.is_a?(MembershipUpdate) }.to_h

          kept = (@memberships - removals.map(&:membership)).map do |membership|
            entry, index = cited[membership]
            link = membership.organization_link
            {siret: link.siret, insee_code: link.insee_code, entry:, position: index || -1}
          end
          created = positioned.filter_map do |entry, index|
            next unless entry.is_a?(MembershipCreation) && entry.valid_on?(:siret)

            {siret: entry.siret, insee_code: entry.insee_code, entry:, position: index}
          end
          kept + created
        end
      end
    end
  end
end
