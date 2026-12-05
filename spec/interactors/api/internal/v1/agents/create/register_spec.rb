# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Create::Register do
  describe ".call" do
    def origin = {api_client: "systeme-interne", api_client_uid: "uid-1", request_id: "req-1"}

    # Le rattachement tel que BuildMembership le construit : non enregistré, son lien d'organisation connu.
    def built_membership(agent: Agent.new(email: "alice.martin@ville.fr"), **attributes)
      link = OrganizationLink.find_or_create_by!(siret: "21750056000016", insee_code: "75056")
      Membership.new(agent:, organization_link: link, role: "member", data_stream_codes: ["CERTDC"], **attributes)
    end

    def register(membership, send_invitation: false, source_info: nil)
      described_class.call(membership:, origin:, send_invitation:, source_info:)
    end

    def granted(data_stream_codes: ["CERTDC"])
      {
        "api_client" => "systeme-interne",
        "api_client_uid" => "uid-1",
        "request_id" => "req-1",
        "email" => "alice.martin@ville.fr",
        "siret" => "21750056000016",
        "insee_code" => "75056",
        "role" => "member",
        "data_stream_codes" => data_stream_codes
      }
    end

    def traces = Event.order(:created_at).pluck(:event_type, :eventable_type, :eventable_id, :metadata)

    def written = [Agent.count, Membership.count, DataStreamAccess.count, Event.count]

    it "writes a new agent, his membership, his habilitations and their traces" do
      agent = Agent.new(email: "alice.martin@ville.fr", first_name: "Alice", last_name: "Martin", civility: "ms")
      membership = built_membership(
        agent:, job_title: "Officier d'état civil", phone_number: "+33123456789", mobile_phone_number: "+33612345678",
        data_stream_codes: ["CERTDC", "AEC"]
      )

      result = register(membership)

      expect(result).to be_success
      expect(result.agent_created).to be(true)
      expect(result.membership.agent).to have_attributes(
        persisted?: true, email: "alice.martin@ville.fr", first_name: "Alice", last_name: "Martin", civility: "ms",
        provider_sub: nil
      )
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

    # L'identité, rafraîchie par ProConnect à la connexion, n'est pas corrigée.
    it "attaches a known agent, his identity untouched" do
      agent = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia", last_name: "Martin-Durand")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "13002526500013"))

      result = nil
      expect { result = register(built_membership(agent: Agent.find(agent.id))) }.not_to change(Agent, :count)

      expect(result).to be_success
      expect(result.agent_created).to be(false)
      expect(agent.reload).to have_attributes(first_name: "Alicia", last_name: "Martin-Durand", civility: nil)
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    # Un agent né entre-temps sous la même adresse est rattaché (Membership#save_with_agent!, course réelle
    # dans create_concurrency_spec) : ni trace de création, ni invitation demandée par la création.
    it "neither traces nor tells an agent created meanwhile by a concurrent registration" do
      agent = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia")

      result = register(built_membership(agent: Agent.new(email: "alice.martin@ville.fr", first_name: "Alice")))

      expect(result).to be_success
      expect(result.agent_created).to be(false)
      expect(agent.reload.first_name).to eq("Alicia")
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    it "registers a local administrator without habilitation" do
      result = register(built_membership(role: "local_administrator", data_stream_codes: []))

      expect(result.membership.reload).to have_attributes(role: "local_administrator", data_stream_codes: [])
    end

    # Un appel simultané a rattaché l'agent depuis les vérifications.
    it "refuses as already attached an agent attached since the checks, writing nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75056"))
      membership = built_membership(agent: Agent.find(agent.id))

      result = nil
      expect { result = register(membership) }.not_to change { written }

      expect(result).to be_failure
      expect(result.refusals).to eq([:already_attached])
    end

    # Un appel simultané a rattaché l'agent à ce SIRET sous un autre code guichet.
    it "refuses as attached to the SIRET an agent attached since the checks under another insee code, writing nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75101"))
      membership = built_membership(agent: Agent.find(agent.id))

      result = nil
      expect { result = register(membership) }.not_to change { written }

      expect(result).to be_failure
      expect(result.refusals).to eq([:siret_already_attached])
    end

    # Sans verrou, l'index unique du rattachement est le dernier filet. Le refus annule la création de
    # l'agent : le contexte ne doit pas la dire.
    it "refuses as already attached at the unique index, without telling the agent created" do
      membership = built_membership
      expect(membership).to receive(:save!).and_raise(ActiveRecord::RecordNotUnique)

      result = register(membership)

      expect(result).to be_failure
      expect(result.refusals).to eq([:already_attached])
      expect(result.agent_created).to be_nil
      expect(written).to eq([0, 0, 0, 0])
    end

    # L'appelant a validé avant : une autre invalidité est un défaut, pas un refus à rendre.
    it "lets any other refusal raise, writing nothing" do
      expect { register(built_membership(job_title: "x" * 256)) }.to raise_error(ActiveRecord::RecordInvalid, /Fonction/)
      expect { register(built_membership(agent: Agent.new(email: "alice.martin.ville.fr"))) }
        .to raise_error(ActiveRecord::RecordInvalid, /Email/)

      expect(written).to eq([0, 0, 0, 0])
    end

    it "writes nothing when a trace cannot be written" do
      expect(Event).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { register(built_membership) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(written).to eq([0, 0, 0, 0])
    end
  end
end
