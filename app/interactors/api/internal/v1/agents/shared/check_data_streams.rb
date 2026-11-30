# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        module Shared
          class CheckDataStreams
            include Interactor

            def call
              return unless form.valid_on?(:data_stream_codes)

              ask_referential(form.data_stream_codes_to_verify)
            end

            private

            def form = context.form

            # Les entrées `{code:, …}` viennent du form : un même code peut figurer sur plusieurs éléments d'une
            # liste de rattachements. Il est demandé une fois, et son motif rangé sur chaque entrée, qui dit où.
            # Une panne arrête la vérification, les codes suivants restent à examiner au prochain appel.
            def ask_referential(entries)
              entries.group_by { it[:code] }.each do |code, carriers|
                HubAPI::DataStreams.verify(code:)
              rescue HubAPI::NotFound
                (context.refusals ||= []).concat(carriers.map { [:unknown_data_stream, it] })
              end
            rescue HubAPI::Unavailable => e
              Rails.logger.error("Référentiel des flux indisponible — #{e.message}")
              context.unavailable = true
            end
          end
        end
      end
    end
  end
end
