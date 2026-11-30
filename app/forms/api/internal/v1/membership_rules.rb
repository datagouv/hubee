# frozen_string_literal: true

module API
  module Internal
    module V1
      # Les règles d'un rattachement, écrites une seule fois pour l'enregistrement (AgentCreateForm) et la
      # modification (DesiredMembership, une création ou une modification d'un élément de `memberships`).
      # Une règle ajoutée ici vaut pour les deux.
      #
      # Chaque form garde sa lecture de l'entrée : paramètres convertis pour l'enregistrement, JSON brut
      # pour la modification. Il expose ensuite les mêmes lecteurs, sur l'état à écrire : `siret`, `role`,
      # `data_stream_codes`, `job_title`, `phone_number`, `mobile_phone_number`, ainsi que
      # `data_stream_codes_given?` et `valid_on?`. Ce qui tient au contrat d'une seule route (une liste de
      # codes obligatoire, `all_data_streams`, l'organisation immuable) reste dans son form.
      module MembershipRules
        # 51 codes en production au 26/10/2026 : la borne arrête un appel abusif, même interne.
        MAX_DATA_STREAM_CODES = 100
        JOB_TITLE_MAX_LENGTH = 255

        # Seul un doublon exact est retiré : un code est opaque, sa casse n'est jamais changée. Ce qui n'est
        # pas une liste de chaînes est gardé tel quel, pour son motif.
        def self.normalize_data_stream_codes(codes)
          return codes unless codes_list?(codes)

          codes.map { DataStreamAccess.normalize_value_for(:data_stream_code, it) }.uniq
        end

        def self.codes_list?(codes) = codes.is_a?(Array) && codes.all?(String)

        private

        # Dans cet ordre : une règle qui dépend d'un champ ne se juge que s'il n'a pas déjà son motif.
        def membership_rules_respected
          siret_formatted
          role_admitted
          data_stream_codes_formatted if data_stream_codes_given?
          job_title_bounded
          phone_numbers_formatted
          member_habilitated
        end

        def siret_formatted
          return unless siret.present? && valid_on?(:siret)

          errors.add(:siret, :invalid, value: siret) unless siret.match?(OrganizationLink::SIRET_FORMAT)
        end

        # La base donne « member » par défaut : seul ce contrôle empêche un rôle oublié d'en devenir un.
        def role_admitted
          return unless valid_on?(:role)

          if role.blank?
            errors.add(:role, :blank)
          elsif !Membership.roles.key?(role)
            errors.add(:role, :inclusion, value: role)
          end
        end

        # Au-delà de la borne, les codes ne sont pas examinés un à un : la réponse ne les renvoie pas.
        def data_stream_codes_formatted
          codes = data_stream_codes
          if !MembershipRules.codes_list?(codes)
            errors.add(:data_stream_codes, :not_a_list)
          elsif codes.size > MAX_DATA_STREAM_CODES
            errors.add(:data_stream_codes, :too_many, count: MAX_DATA_STREAM_CODES)
          else
            codes.grep_v(DataStreamCode::FORMAT).each { errors.add(:data_stream_codes, :invalid_code, code: it) }
          end
        end

        def job_title_bounded
          return unless job_title.is_a?(String) && valid_on?(:job_title)

          errors.add(:job_title, :too_long, count: JOB_TITLE_MAX_LENGTH) if job_title.length > JOB_TITLE_MAX_LENGTH
        end

        # Ce que la normalisation n'a pas su mettre en forme est rejeté, pas effacé.
        def phone_numbers_formatted
          %i[phone_number mobile_phone_number].each do |attribute|
            value = public_send(attribute)
            next unless value.is_a?(String) && valid_on?(attribute)

            errors.add(attribute, :invalid, value:) unless value.match?(PhoneNumber::E164_FORMAT)
          end
        end

        # Un administrateur local sans habilitation a accès à tous les flux, un membre à aucun.
        def member_habilitated
          return unless role == "member" && valid_on?(:data_stream_codes, :role)

          errors.add(:data_stream_codes, :required_for_member) if data_stream_codes.empty?
        end
      end
    end
  end
end
