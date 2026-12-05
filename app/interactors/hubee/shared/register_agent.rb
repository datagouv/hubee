# frozen_string_literal: true

module Hubee
  module Shared
    # Une écriture sans sa trace n'a pas lieu : tout se fait dans une seule transaction.
    # Lit `context.form.registration` (Hubee::AgentRegistration) et `context.origin`, l'origine des
    # traces (Hash), posée par l'organizer appelant.
    class RegisterAgent
      include Interactor

      # L'agent a disparu entre l'insertion et sa relecture : un changement d'adresse ou une suppression
      # simultanés. Une 500 et non une 404, qui dirait la route inexistante : l'appelant peut rejouer,
      # et l'agent sera alors créé.
      class AgentVanished < StandardError; end

      def call
        ActiveRecord::Base.transaction do
          agent, created = find_or_create_agent
          membership = create_membership(agent)
          Event.create!(eventable: agent, event_type: "agent.created", metadata: agent_metadata) if created
          Event.create!(eventable: membership, event_type: "membership.created", metadata:)
          context.membership = membership
          context.agent_created = created
        end
      end

      private

      def registration = context.form.registration

      # Une seule requête, sans erreur si l'adresse existe : find_or_create_by! cherche puis insère, et
      # un appel simultané qui crée le même agent entre les deux le ferait échouer. L'identité d'un agent
      # connu n'est jamais modifiée.
      # Le verrou fait attendre un autre enregistrement du même agent jusqu'à la fin de cette transaction :
      # sa règle « un rattachement par SIRET », qu'aucun index ne peut tenir, voit alors celui créé ici.
      # `insert` ne passe pas par les validations d'Agent : c'est le form qui les porte.
      def find_or_create_agent
        inserted = Agent.insert(
          {email: registration.email, first_name: registration.first_name, last_name: registration.last_name,
           civility: registration.civility},
          unique_by: :email
        )
        agent = Agent.lock.find_by(email: registration.email) or raise AgentVanished, "agent relu introuvable après insertion"
        [agent, inserted.any?]
      end

      def create_membership(agent)
        membership = attach(agent, find_or_create_organization_link)
        registration.data_stream_codes.each { membership.data_stream_accesses.create!(data_stream_code: it) }
        membership
      end

      # Un appel simultané a pu rattacher l'agent depuis une vérification préalable : c'est un rejeu. Le verrou
      # le fait attendre, puis la validation d'unicité le voit. Le rescue de l'index est un filet si le
      # verrou disparaît un jour.
      def attach(agent, organization_link)
        Membership.create!(
          agent:, organization_link:, role: registration.role, job_title: registration.job_title,
          phone_number: registration.phone_number, mobile_phone_number: registration.mobile_phone_number
        )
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
        OrganizationLink.insert({siret: registration.siret, insee_code: registration.insee_code}, unique_by: %i[siret insee_code])
        OrganizationLink.find_by!(siret: registration.siret, insee_code: registration.insee_code)
      end

      def agent_metadata = metadata.merge(send_invitation: registration.send_invitation)

      # Ni nom ni téléphone : l'adresse suffit à désigner l'agent, même après sa suppression.
      def metadata
        {
          **context.origin,
          email: registration.email,
          siret: registration.siret,
          insee_code: registration.insee_code,
          role: registration.role,
          data_stream_codes: registration.data_stream_codes
        }.merge({source_info: registration.source_info}.compact)
      end
    end
  end
end
