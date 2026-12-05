# frozen_string_literal: true

require "rails_helper"

RSpec.describe Hubee::Shared::RegisterAgent do
  describe ".call" do
    def origin = {request_id: "req-1", actor_agent_id: "a-1", actor_email: "admin@ville.fr"}

    # Le rattachement tel que l'appelant le construit : non enregistré, son lien d'organisation aussi.
    def built_membership(agent: Agent.new(email: "alice.martin@ville.fr"), insee_code: "75056", **attributes)
      Membership.new(
        agent:, organization_link: OrganizationLink.new(siret: "21750056000016", insee_code:),
        role: "member", data_stream_codes: ["CERTDC"], **attributes
      )
    end

    def register(membership, send_invitation: false, **context)
      described_class.call(membership:, origin:, send_invitation:, **context)
    end

    def granted(data_stream_codes: ["CERTDC"])
      {
        "request_id" => "req-1",
        "actor_agent_id" => "a-1",
        "actor_email" => "admin@ville.fr",
        "email" => "alice.martin@ville.fr",
        "siret" => "21750056000016",
        "insee_code" => "75056",
        "role" => "member",
        "data_stream_codes" => data_stream_codes
      }
    end

    def traces = Event.order(:created_at).pluck(:event_type, :eventable_type, :eventable_id, :metadata)

    it "writes a new agent, his organisation, his membership, his habilitations and their traces" do
      agent = Agent.new(email: "alice.martin@ville.fr", first_name: "Alice", last_name: "Martin", civility: "ms")
      membership = built_membership(
        agent:, job_title: "Officier d'état civil", phone_number: "+33123456789", mobile_phone_number: "+33612345678",
        data_stream_codes: ["CERTDC", "AEC"]
      )

      result = register(membership)

      expect(result).to be_success
      expect(result.agent_created).to be(true)
      expect(result.membership).to be_persisted
      expect(result.membership.agent).to have_attributes(
        persisted?: true, email: "alice.martin@ville.fr", first_name: "Alice", last_name: "Martin", civility: "ms",
        provider_sub: nil
      )
      expect(result.membership.organization_link).to have_attributes(persisted?: true, siret: "21750056000016", insee_code: "75056")
      expect(result.membership.reload).to have_attributes(
        role: "member", job_title: "Officier d'état civil", phone_number: "+33123456789", mobile_phone_number: "+33612345678"
      )
      expect(result.membership.data_stream_codes).to contain_exactly("CERTDC", "AEC")
      expect(traces).to eq([
        ["agent.created", "Agent", result.membership.agent_id,
          granted(data_stream_codes: ["CERTDC", "AEC"]).merge("send_invitation" => false)],
        ["membership.created", "Membership", result.membership.id, granted(data_stream_codes: ["CERTDC", "AEC"])]
      ])
    end

    # L'appelant a validé avant : une adresse invalide ici est un défaut, pas un refus à rendre.
    it "creates a new agent through its validations" do
      membership = built_membership(agent: Agent.new(email: "alice.martin.ville.fr"))

      expect { register(membership) }.to raise_error(ActiveRecord::RecordInvalid, /Email/)

      expect([Agent.count, OrganizationLink.count, Membership.count, Event.count]).to eq([0, 0, 0, 0])
    end

    it "registers an agent without identity" do
      result = register(built_membership)

      expect(result).to be_success
      expect(result.membership.agent).to have_attributes(
        persisted?: true, email: "alice.martin@ville.fr", first_name: nil, last_name: nil, civility: nil
      )
    end

    it "traces on the agent alone that the invitation was asked for" do
      register(built_membership, send_invitation: true)

      expect(Event.order(:created_at).map { [it.event_type, it.metadata["send_invitation"]] })
        .to eq([["agent.created", true], ["membership.created", nil]])
    end

    it "traces the source of the call on the agent and on his membership, in full" do
      source_info = {"import" => true, "job_id" => nil, "report_id" => 45}

      result = register(built_membership, source_info:)

      expect(traces).to eq([
        ["agent.created", "Agent", result.membership.agent_id,
          granted.merge("send_invitation" => false, "source_info" => source_info)],
        ["membership.created", "Membership", result.membership.id, granted.merge("source_info" => source_info)]
      ])
    end

    # Le verrou fait attendre tout autre écrivain du même agent : la règle « un rattachement par SIRET »,
    # qu'aucun index ne tient, voit alors ce rattachement. L'identité, rafraîchie par ProConnect à la
    # connexion, n'est pas corrigée.
    it "locks a known agent before attaching it" do
      agent = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia", last_name: "Martin-Durand")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "13002526500013"))
      known = Agent.find_by(email: "alice.martin@ville.fr")
      membership = built_membership(agent: known)
      expect(known).to receive(:lock!).ordered.and_call_original
      expect(membership).to receive(:save!).ordered.and_call_original

      result = nil
      expect { result = register(membership) }.not_to change(Agent, :count)

      expect(result).to be_success
      expect(result.agent_created).to be(false)
      expect(result.membership.agent).to eq(agent)
      expect(agent.reload).to have_attributes(first_name: "Alicia", last_name: "Martin-Durand", civility: nil)
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    # Deux ajouts simultanés du même nouvel agent : l'index unique arrête le second, qui rattache alors
    # l'agent du premier (la course réelle est éprouvée dans create_concurrency_spec).
    it "attaches the agent created meanwhile by a concurrent registration" do
      agent = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia")
      newcomer = Agent.new(email: "alice.martin@ville.fr", first_name: "Alice")
      expect(newcomer).to receive(:save!).once.and_raise(ActiveRecord::RecordNotUnique)

      result = register(built_membership(agent: newcomer))

      expect(result).to be_success
      expect(result.agent_created).to be(false)
      expect(result.membership.agent).to eq(agent)
      expect(agent.reload.first_name).to eq("Alicia")
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    # Le premier ajout a commité avant la validation du second : c'est elle qui le voit, pas l'index.
    it "attaches the agent registered meanwhile whose address the validation finds taken" do
      agent = create(:agent, email: "alice.martin@ville.fr")

      result = register(built_membership(agent: Agent.new(email: "alice.martin@ville.fr")))

      expect(result).to be_success
      expect(result.agent_created).to be(false)
      expect(result.membership.agent).to eq(agent)
      expect(Agent.count).to eq(1)
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    it "attaches the agent to an organisation the V2 already knows, without a second link" do
      link = create(:organization_link, siret: "21750056000016", insee_code: "75056")

      result = nil
      expect { result = register(built_membership) }.not_to change(OrganizationLink, :count)

      expect(result.membership.organization_link).to eq(link)
    end

    it "attaches the agent to the known organisation it is given" do
      link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
      membership = Membership.new(agent: Agent.new(email: "alice.martin@ville.fr"), organization_link: link,
        role: "member", data_stream_codes: ["CERTDC"])

      result = register(membership)

      expect(result).to be_success
      expect(result.membership.organization_link).to eq(link)
      expect(traces.last).to eq(["membership.created", "Membership", result.membership.id, granted])
    end

    it "registers a local administrator without habilitation" do
      result = register(built_membership(role: "local_administrator", data_stream_codes: []))

      expect(result.membership.reload).to have_attributes(role: "local_administrator", data_stream_codes: [])
    end

    # Un appel simultané a rattaché l'agent depuis les vérifications.
    it "refuses as already attached an agent attached since the checks, writing nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75056"))

      result = nil
      expect { result = register(built_membership(agent: Agent.find(agent.id))) }
        .not_to change { [Membership.count, DataStreamAccess.count, Event.count] }

      expect(result).to be_failure
      expect(result.refusals).to eq([:already_attached])
    end

    # Un appel simultané a rattaché l'agent à ce SIRET sous un autre code guichet.
    it "refuses as attached to the SIRET an agent attached since the checks under another insee code, writing nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75101"))

      result = nil
      expect { result = register(built_membership(agent: Agent.find(agent.id))) }
        .not_to change { [OrganizationLink.count, Membership.count, DataStreamAccess.count, Event.count] }

      expect(result).to be_failure
      expect(result.refusals).to eq([:siret_already_attached])
    end

    # Le rattachement refusé annule la création de l'agent : le contexte ne doit pas la dire.
    it "does not tell the agent created when his attachment is refused" do
      membership = built_membership
      expect(membership).to receive(:save!).and_raise(ActiveRecord::RecordNotUnique)

      result = register(membership)

      expect(result).to be_failure
      expect(result.refusals).to eq([:already_attached])
      expect(result.agent_created).to be_nil
      expect([Agent.count, Membership.count, Event.count]).to eq([0, 0, 0])
    end

    # `agent.created` porte toujours la demande d'invitation : un appelant qui l'oublie est un défaut.
    it "refuses to write without the invitation asked or declined" do
      expect { described_class.call(membership: built_membership, origin:) }
        .to raise_error(ArgumentError, "l'appelant doit dire si l'invitation est demandée (send_invitation)")

      expect([Agent.count, OrganizationLink.count, Membership.count, Event.count]).to eq([0, 0, 0, 0])
    end

    it "lets any other refusal of the membership raise, writing nothing" do
      expect { register(built_membership(job_title: "x" * 256)) }.to raise_error(ActiveRecord::RecordInvalid, /Fonction/)

      expect([Agent.count, OrganizationLink.count, Membership.count, Event.count]).to eq([0, 0, 0, 0])
    end

    it "lets an invalid habilitation of the membership raise, writing nothing" do
      expect { register(built_membership(data_stream_codes: ["pas un code"])) }
        .to raise_error(ActiveRecord::RecordInvalid)

      expect([Agent.count, Membership.count, DataStreamAccess.count, Event.count]).to eq([0, 0, 0, 0])
    end

    # Une suppression (ou un changement d'adresse) simultanée retire l'agent avant son verrou. Ce n'est pas
    # une ressource introuvable : l'appelant peut rejouer, et l'agent sera alors créé.
    it "raises an error that is not a not-found when a known agent vanishes before its lock" do
      known = create(:agent, email: "alice.martin@ville.fr")
      Agent.where(id: known.id).delete_all

      expect { register(built_membership(agent: known)) }
        .to raise_error(described_class::AgentVanished, "agent introuvable à son verrouillage")

      expect([OrganizationLink.count, Membership.count, Event.count]).to eq([0, 0, 0])
    end

    # Le verrou relit l'agent par son identifiant : sous une autre adresse, ce n'est plus l'agent demandé.
    it "raises an error that is not a not-found when a known agent changes address before its lock" do
      known = create(:agent, email: "alice.martin@ville.fr")
      Agent.where(id: known.id).update_all(email: "a.martin@ville.fr")

      expect { register(built_membership(agent: known)) }
        .to raise_error(described_class::AgentVanished, "agent relu sous une autre adresse à son verrouillage")

      expect([OrganizationLink.count, Membership.count, Event.count]).to eq([0, 0, 0])
    end

    it "raises an error that is not a not-found when the agent created meanwhile vanishes before its read" do
      newcomer = Agent.new(email: "alice.martin@ville.fr")
      expect(newcomer).to receive(:save!).once.and_raise(ActiveRecord::RecordNotUnique)

      expect { register(built_membership(agent: newcomer)) }
        .to raise_error(described_class::AgentVanished, "agent relu introuvable après le refus de son insertion")

      expect([Agent.count, OrganizationLink.count, Membership.count, Event.count]).to eq([0, 0, 0, 0])
    end

    it "writes nothing when a trace cannot be written" do
      expect(Event).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { register(built_membership) }.to raise_error(ActiveRecord::RecordInvalid)

      expect([Agent.count, OrganizationLink.count, Membership.count, DataStreamAccess.count, Event.count])
        .to eq([0, 0, 0, 0, 0])
    end
  end
end
