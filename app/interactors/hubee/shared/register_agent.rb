# frozen_string_literal: true

module Hubee
  module Shared
    # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction.
    # Lit `context.membership`, le rattachement construit par l'appelant et non enregistré (son agent et
    # son lien d'organisation nouveaux ou connus), `context.origin`, l'origine des traces (Hash), et les
    # clés de trace propres à l'appelant : `context.send_invitation`, `context.source_info` (facultative).
    # L'appelant a validé la demande : seuls les refus nés d'un appel simultané sont rendus, toute autre
    # invalidité lève.
    class RegisterAgent
      include Interactor

      # L'agent a disparu avant son verrou ou sa relecture : une suppression ou un changement d'adresse
      # simultanés. Une 500 et non une 404, qui dirait la route inexistante : l'appelant peut rejouer,
      # et l'agent sera alors créé.
      class AgentVanished < StandardError; end

      def call
        # `agent.created` porte toujours la demande : sans elle, la trace dirait `null`.
        raise ArgumentError, "l'appelant doit dire si l'invitation est demandée (send_invitation)" if context.send_invitation.nil?

        ActiveRecord::Base.transaction do
          agent_created = save_agent
          membership.organization_link = find_or_create_organization_link if organization_link.new_record?
          attach
          context.agent_created = agent_created
          Event.create!(eventable: agent, event_type: "agent.created", metadata: agent_metadata) if agent_created
          Event.create!(eventable: membership, event_type: "membership.created", metadata:)
        end
      end

      private

      def membership = context.membership

      def agent = membership.agent

      def organization_link = membership.organization_link

      # Le verrou fait attendre un autre enregistrement du même agent jusqu'à la fin de cette transaction :
      # sa règle « un rattachement par SIRET », qu'aucun index ne peut tenir, voit alors celui créé ici.
      # `lock!` relit l'agent et refuse un agent modifié : l'identité d'un agent connu n'est jamais écrite.
      def save_agent
        return create_agent if agent.new_record?

        lock_agent
        false
      end

      # `lock!` relit l'agent par son identifiant : l'adresse demandée est comparée à celle relue.
      def lock_agent
        email = agent.email
        agent.lock!
        raise AgentVanished, "agent relu sous une autre adresse à son verrouillage" if agent.email != email
      rescue ActiveRecord::RecordNotFound
        raise AgentVanished, "agent introuvable à son verrouillage"
      end

      # Deux ajouts simultanés du même nouvel agent : le second rattache l'agent du premier, relu par son
      # adresse. L'index le voit si le premier n'a pas commité à la validation, la validation sinon. Le
      # point de sauvegarde garde la transaction utilisable après l'échec de l'INSERT.
      def create_agent
        ActiveRecord::Base.transaction(requires_new: true) { agent.save! }
        true
      rescue ActiveRecord::RecordNotUnique
        attach_agent_created_meanwhile
      rescue ActiveRecord::RecordInvalid => e
        raise unless e.record.errors.of_kind?(:email, :taken)

        attach_agent_created_meanwhile
      end

      def attach_agent_created_meanwhile
        known = Agent.find_by(email: agent.email) or raise AgentVanished, "agent relu introuvable après le refus de son insertion"
        membership.agent = known
        save_agent
      end

      # Un appel simultané a pu rattacher l'agent depuis une vérification préalable : c'est un rejeu. Le verrou
      # le fait attendre, puis la validation d'unicité le voit. Le rescue de l'index est un filet si le
      # verrou disparaît un jour ; les codes, dédoublonnés par Membership#data_stream_codes=, n'y arrivent pas.
      def attach
        membership.save!
      rescue ActiveRecord::RecordInvalid => e
        if e.record.errors.of_kind?(:agent_id, :taken)
          context.fail!(refusals: [:already_attached])
        elsif e.record.errors.of_kind?(:organization_link, :siret_already_attached)
          context.fail!(refusals: [:siret_already_attached])
        else
          raise
        end
      rescue ActiveRecord::RecordNotUnique
        context.fail!(refusals: [:already_attached])
      end

      # Deux premiers agents d'une organisation enregistrés en parallèle créent le même lien.
      def find_or_create_organization_link
        identity = organization_link.slice(:siret, :insee_code)
        OrganizationLink.insert(identity, unique_by: %i[siret insee_code])
        OrganizationLink.find_by!(identity)
      end

      def agent_metadata = metadata.merge(send_invitation: context.send_invitation)

      # Ni nom ni téléphone : l'adresse suffit à désigner l'agent, même après sa suppression. Les codes dans
      # l'ordre de la demande, que garde le rattachement construit.
      def metadata
        {
          **context.origin,
          email: agent.email,
          siret: organization_link.siret,
          insee_code: organization_link.insee_code,
          role: membership.role,
          data_stream_codes: membership.data_stream_codes
        }.merge({source_info: context.source_info}.compact)
      end
    end
  end
end
