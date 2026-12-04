# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        module Shared
          # Chaque code de flux à accorder doit être connu de hub-api. Le form désigne les entrées à
          # vérifier (`data_stream_entries`) et chacune ses codes (`data_stream_codes_to_verify`). Un refus
          # nomme l'entrée qu'il vise (`on:`) ; le contrôleur range son motif.
          class CheckDataStreams
            include Interactor

            def call
              entries = context.form.data_stream_entries
              entries.flat_map(&:data_stream_codes_to_verify).uniq.each { ask_referential(it, entries) }
            rescue HubAPI::Unavailable => e
              # Une panne arrête la vérification : les codes suivants restent à examiner au prochain appel.
              Rails.logger.error("Référentiel des flux indisponible — #{e.message}")
              context.unavailable = true
            end

            private

            # Une seule question par code, même porté par plusieurs entrées : le refus vise chacune.
            def ask_referential(code, entries)
              HubAPI::DataStreams.verify(code:)
            rescue HubAPI::NotFound
              carriers = entries.select { it.data_stream_codes_to_verify.include?(code) }
              (context.refusals ||= []).concat(carriers.map { [:unknown_data_stream, {code:, on: it}] })
            end
          end
        end
      end
    end
  end
end
