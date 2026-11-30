# frozen_string_literal: true

module API
  module Internal
    module V1
      # La liste `memberships` d'une modification d'agent, reçue brute : un form par élément, à sa position
      # dans la requête, et les règles de la liste entière, jugées sur l'état final (les rattachements non
      # retirés, cités ou non, puis les créations). Un motif de la liste qui vise un élément va sur son form.
      class MembershipChanges
        include ActiveModel::Validations

        # La borne arrête un appel abusif, même interne : chaque création coûte une demande au référentiel.
        MAX_MEMBERSHIPS = 50

        attr_reader :elements

        validate :list_well_formed
        # Avant les règles de liste, qui lisent valid_on? des éléments : chacun est jugé d'abord.
        validate :judge_elements
        validate :organizations_distinct
        # Après les motifs que la liste donne à ses éléments : seuls les codes encore à vérifier comptent.
        validate :data_stream_codes_bounded
        validate :memberships_remaining
        # En dernier, comme Rails pour une association : la liste ne tient pas si un élément ne tient pas.
        validate :elements_valid

        def initialize(raw, memberships)
          @raw = raw
          resolve(memberships)
        end

        def creations = elements.grep(MembershipCreation)

        def updates = elements.grep(MembershipUpdate)

        def removals = elements.grep(MembershipRemoval)

        # Une position hors de la liste ne désigne aucun élément : la viser est un défaut de l'appelant.
        def element(position)
          raise ArgumentError, "aucun élément de rattachement à la position #{position}" unless position.between?(0, elements.size - 1)

          elements[position]
        end

        def position(element) = elements.index(element)

        # Les rattachements de l'agent, avec leur organisation et leurs flux. Relus sous le verrou, ils
        # résolvent à nouveau chaque élément : un `id` disparu entre-temps devient inconnu.
        def resolve(memberships)
          @elements = examinable? ? build_elements(memberships.index_by(&:id)) : []
          removed = removals.to_set { it.membership.id }
          @kept = memberships.reject { removed.include?(it.id) }
        end

        # À lire sur une liste validée : une organisation déjà en erreur a déjà son motif.
        def organizations_to_verify
          positioned(MembershipCreation).filter_map do |creation, position|
            next unless creation.valid_on?(:siret, :insee_code)

            siret, insee_code = creation.organization_key
            {siret:, insee_code:, membership: position}
          end
        end

        # À lire sur une liste validée. Au-delà de la borne, aucun code n'est demandé au référentiel.
        def data_stream_codes_to_verify = errors.of_kind?(:base, :too_many_data_stream_codes) ? [] : codes_to_verify

        # Les motifs d'un élément sont lus sur son form au moment du rendu : un refus a pu s'y ajouter.
        def error_details
          # Seul `base` est lu : le marqueur `elements: invalid` ne fait que résumer les éléments, ce n'est
          # pas un motif.
          details = errors.include?(:base) ? {"base" => errors.messages_for(:base)} : {}
          elements.each_with_index do |element, position|
            details[position.to_s] = element.errors.to_hash if element.errors.any?
          end
          details
        end

        private

        # Au-delà de la borne, comme pour une non-liste, aucun élément n'est examiné ni résolu.
        def examinable? = @raw.is_a?(Array) && @raw.size <= MAX_MEMBERSHIPS

        # Résolus ici et non à la validation : les étapes réseau et l'écriture relisent les mêmes forms.
        # Un `id` n'est cherché que parmi les rattachements de cet agent, jamais en base.
        def build_elements(by_id)
          cited = Set.new
          @raw.map do |element|
            next MembershipRejection.new(:base, :not_an_object) unless element.is_a?(Hash)

            build_element(element.symbolize_keys, by_id, cited)
          end
        end

        # Un même `id` inconnu cité deux fois est inconnu deux fois : l'inconnu passe avant le doublon.
        def build_element(attributes, by_id, cited)
          return MembershipCreation.new(attributes) unless attributes.key?(:id)

          id = attributes[:id]
          return MembershipRejection.new(:id, :invalid, id:) unless id.is_a?(String)
          return MembershipRejection.new(:id, :unknown, id:) unless by_id.key?(id)
          return MembershipRejection.new(:id, :duplicated, id:) unless cited.add?(id)
          return MembershipRemoval.new(by_id[id]) if attributes[:_destroy] == true

          MembershipUpdate.new(by_id[id], attributes)
        end

        def list_well_formed
          if !@raw.is_a?(Array)
            errors.add(:base, :not_a_list)
          elsif @raw.size > MAX_MEMBERSHIPS
            errors.add(:base, :too_many, count: MAX_MEMBERSHIPS)
          end
        end

        def judge_elements = elements.each(&:validate)

        # Les créations passent après les rattachements gardés, dans l'ordre de la requête : le motif va sur
        # celle qui reprend une organisation déjà présente. Un retrait libère la sienne, ce qui permet de
        # changer d'organisation en un seul appel.
        def organizations_distinct
          present = Hash.new { |hash, siret| hash[siret] = Set.new } # SIRET => ses codes guichet présents
          @kept.each { present[it.organization_link.siret] << it.organization_link.insee_code }
          creations.select { it.valid_on?(:siret, :insee_code) }.each do |creation|
            siret, insee_code = creation.organization_key
            if present[siret].include?(insee_code)
              creation.errors.add(:siret, :already_in_list)
            elsif present[siret].any?
              creation.errors.add(:insee_code, :siret_already_attached)
            end
            present[siret] << insee_code
          end
        end

        # Chaque code distinct coûte un appel au référentiel des flux, chaque élément n'étant borné que seul.
        def data_stream_codes_bounded
          return if codes_to_verify.uniq { it[:code] }.size <= DataStreamCodesList::MAX_DATA_STREAM_CODES

          errors.add(:base, :too_many_data_stream_codes, count: DataStreamCodesList::MAX_DATA_STREAM_CODES)
        end

        # Un élément que la liste a déjà refusé (organisation déjà présente) a son motif : ses codes ne
        # coûtent aucun appel, ni ne pèsent dans la borne.
        def codes_to_verify
          positioned(MembershipCreation, MembershipUpdate).flat_map do |element, position|
            next [] if listed_conflict?(element)

            element.data_stream_codes_to_verify.map { {code: it, membership: position} }
          end
        end

        # Les motifs que organizations_distinct donne à un élément.
        def listed_conflict?(element)
          element.errors.of_kind?(:siret, :already_in_list) || element.errors.of_kind?(:insee_code, :siret_already_attached)
        end

        # Comme à l'enregistrement, un agent garde au moins un rattachement : pour lui retirer tout accès, on
        # le supprime. Une création en erreur compte : la demande échoue déjà sur son motif.
        def memberships_remaining
          errors.add(:base, :at_least_one) if examinable? && @kept.empty? && creations.empty?
        end

        # Le motif ne fait que le dire : chaque élément porte les siens, rendus sous sa position.
        def elements_valid
          errors.add(:elements, :invalid) if elements.any? { it.errors.any? }
        end

        def positioned(*kinds) = elements.each_with_index.select { |element, _| kinds.any? { it === element } }
      end
    end
  end
end
