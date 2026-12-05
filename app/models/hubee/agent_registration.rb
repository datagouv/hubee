# frozen_string_literal: true

module Hubee
  # La demande d'enregistrement d'un agent, telle que l'écriture partagée la lit : chaque form la construit
  # (`#registration`). L'identité est facultative (nil pour un agent ajouté depuis le portail).
  AgentRegistration = Data.define(
    :email, :first_name, :last_name, :civility, :siret, :insee_code, :role, :data_stream_codes,
    :job_title, :phone_number, :mobile_phone_number, :send_invitation, :source_info
  )
end
