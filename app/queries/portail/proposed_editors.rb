# frozen_string_literal: true

module Portail
  # Les éditeurs qu'un administrateur local peut désigner pour une démarche : ceux du référentiel que la
  # correspondance rattache au flux, par nom, puis « Solution interne », proposée quelle que soit la démarche.
  class ProposedEditors
    class << self
      def for(data_stream_code, referential:)
        by_pair = referential.index_by { [it.siret, it.insee_code] }
        pairs = EditorDataStream.where(data_stream_code:).pluck(:editor_siret, :editor_insee_code)
        report_missing(data_stream_code, pairs.reject { by_pair.key?(it) })

        pairs.filter_map { by_pair[it] }.sort_by { I18n.transliterate(it.name.to_s).downcase } +
          [internal_solution(by_pair)].compact
      end

      private

      def report_missing(data_stream_code, pairs)
        return if pairs.empty?

        Rails.logger.warn("Éditeurs de la correspondance absents du référentiel",
          data_stream_code:, editors: pairs.map { it.join("-") })
      end

      def internal_solution(by_pair)
        by_pair.fetch([Editor::INTERNAL_SOLUTION_SIRET, Editor::INTERNAL_SOLUTION_INSEE_CODE]) do
          Rails.logger.error("Solution interne absente du référentiel des éditeurs")
          nil
        end
      end
    end
  end
end
