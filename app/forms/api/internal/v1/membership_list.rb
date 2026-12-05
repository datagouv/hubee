# frozen_string_literal: true

module API
  module Internal
    module V1
      # La liste `memberships` d'une modification d'agent : chaque élément lu une fois selon ce qu'il demande,
      # et les règles de la liste jugées sur l'état final, comme s'il était déjà écrit. Un changement
      # d'organisation (un retrait et une création sur le même SIRET) ne passe ainsi par aucun état
      # intermédiaire.
      #
      # Sans la clé `memberships`, la liste ne demande rien et n'est pas jugée : les rattachements de l'agent
      # ne changent pas, et une donnée antérieure aux règles ne bloque pas la correction de l'identité.
      class MembershipList
        include ActiveModel::Validations

        # Une fiche d'admin-portal en compte une poignée : la borne arrête un appel abusif, même interne.
        MAX_ELEMENTS = 10

        attr_reader :entries

        validate :well_formed, if: :given?
        validate :judge, if: :readable?

        # `payload` : l'agent reçu, dont la liste ne lit que la clé `memberships`.
        def initialize(payload, memberships)
          @given = payload.key?("memberships")
          @raw = payload["memberships"]
          @memberships = memberships
          @entries = readable? ? read_entries : []
        end

        # Tous les rattachements à créer (des MembershipCreation), qu'écrit Update::Write ; `new_memberships` n'en
        # garde que ceux à vérifier.
        def creations = entries.grep(MembershipCreation)

        def updates = entries.grep(MembershipUpdate)

        def removals = entries.grep(MembershipRemoval)

        # La liste et chacun de ses éléments : un motif sur une ligne refuse toute la demande.
        def rejected? = errors.any? || entries.any? { it.errors.any? }

        def valid?(context = nil)
          super
          !rejected?
        end

        # Les rattachements à créer (des MembershipCreation) dont l'organisation est bien désignée :
        # CheckOrganizations la vérifie.
        def new_memberships = creations.select { it.valid_on?(:siret, :insee_code) }

        # Les rattachements demandés, créés ou modifiés (des DesiredMembership), dont la liste de codes est bien
        # formée : CheckSubscriptions confronte leurs codes ajoutés aux abonnements. Au-delà de la borne de codes,
        # aucun n'est vérifié.
        def requested_memberships
          errors.of_kind?(:base, :too_many_data_stream_codes) ? [] : requested_memberships_with_well_formed_codes
        end

        # Un élément est désigné par sa position, seul repère d'un rattachement à créer ; seuls ceux en erreur
        # figurent. Les motifs de la liste entière vont sous `base`.
        def error_details
          details = errors[:base].empty? ? {} : {base: errors[:base]}
          entries.each_with_index { |entry, index| details[index.to_s] = entry.errors.to_hash if entry.errors.any? }
          details
        end

        private

        def given? = @given

        def readable? = given? && @raw.is_a?(Array) && @raw.size <= MAX_ELEMENTS

        def read_entries
          by_id = @memberships.index_by(&:id)
          cited = Set.new
          @raw.map { read_entry(it, by_id, cited) }
        end

        # Ce qu'un élément demande décide des règles qui le jugent. Un élément qu'on ne peut pas lire est
        # rejeté avec son seul motif.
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

        # Les retraits et les éléments rejetés ne demandent aucun rattachement : ils n'ont pas de codes.
        def requested_memberships_with_well_formed_codes
          entries.grep(DesiredMembership).select { it.valid_on?(:data_stream_codes) }
        end

        def well_formed
          if !@raw.is_a?(Array)
            errors.add(:base, :not_a_list)
          elsif @raw.size > MAX_ELEMENTS
            errors.add(:base, :too_many, count: MAX_ELEMENTS)
          end
        end

        # Chaque élément d'abord : les règles de la liste lisent ce qui est valide sur chacun.
        def judge
          entries.each(&:validate)
          judge_final_memberships
          bound_data_stream_codes
        end

        # L'état final : les rattachements qui restent, puis les créations. Un élément rejeté ne compte pas,
        # sa ligne est déjà refusée.
        def judge_final_memberships
          rows = final_memberships
          errors.add(:base, :at_least_one) if rows.empty?
          refuse_shared_sirets(rows)
        end

        # Au plus un rattachement par SIRET : sur deux, le motif va à la ligne citée le plus bas dans la
        # requête, jamais à un rattachement que la demande ne cite pas. Deux rattachements non cités qui se
        # le partagent (une donnée antérieure à la règle) ne désignent aucune ligne : le motif va à la liste.
        #
        # Le motif dit quoi corriger : la même organisation fait de la ligne un doublon ; un autre code INSEE
        # demande de retirer l'autre rattachement dans le même appel.
        def refuse_shared_sirets(rows)
          rows.group_by { it[:siret] }.each_value do |sharing|
            sharing.sort_by! { it[:position] }
            sharing.each_with_index.drop(1).each do |row, index|
              next refuse_sharing_row(row, sharing.first(index)) if row[:entry]

              errors.add(:base, :siret_already_attached) unless errors.added?(:base, :siret_already_attached)
            end
          end
        end

        def refuse_sharing_row(row, above)
          same_organization = above.any? { it[:insee_code] == row[:insee_code] }
          row[:entry].errors.add(:siret, same_organization ? :organization_already_attached : :siret_already_attached)
        end

        # Chaque élément n'est borné que seul : la borne vaut aussi pour les codes distincts à vérifier sur toute
        # la liste, et arrête un appel abusif, même interne.
        def bound_data_stream_codes
          codes = requested_memberships_with_well_formed_codes.flat_map(&:data_stream_codes_to_verify)
          return if codes.uniq.size <= MembershipRulesValidator::MAX_DATA_STREAM_CODES

          errors.add(:base, :too_many_data_stream_codes, count: MembershipRulesValidator::MAX_DATA_STREAM_CODES)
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
