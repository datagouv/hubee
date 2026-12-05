# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Create::Register do
  describe ".call" do
    let(:api_client) { build_stubbed(:oauth_application, name: "systeme-interne", uid: "uid-1") }

    def form(**attributes)
      build(:api_internal_v1_agent_create_form,
        email: "alice.martin@ville.fr", siret: "21750056000016", insee_code: "75056", role: "member",
        data_stream_codes: ["CERTDC"], **attributes)
    end

    def register(form = self.form) = described_class.call(form:, api_client:, request_id: "req-1")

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

    def written = [Agent.count, Membership.count, DataStreamAccess.count, OrganizationLink.count, Event.count]

    it "writes a new agent with his identity, his organisation, his membership, his habilitations and their traces" do
      result = register(form(
        civility: "ms", job_title: "Officier d'état civil", phone_number: "+33123456789",
        mobile_phone_number: "+33612345678", data_stream_codes: ["CERTDC", "AEC"]
      ))

      expect(result).to be_success
      expect(result.agent_created).to be(true)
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

    it "traces the declared actor at the head of both traces" do
      result = described_class.call(form:, api_client:, request_id: "req-1", declared_actor: "admin:42")

      expect(traces.map(&:last)).to eq([
        granted.merge("declared_actor" => "admin:42", "send_invitation" => false),
        granted.merge("declared_actor" => "admin:42")
      ])
      expect(result).to be_success
    end

    it "traces on the agent alone that the invitation was asked for" do
      register(form(send_invitation: true))

      expect(Event.order(:created_at).map { [it.event_type, it.metadata["send_invitation"]] })
        .to eq([["agent.created", true], ["membership.created", nil]])
    end

    it "traces the source of the call on the agent and on his membership, in full" do
      source_info = {"import" => true, "job_id" => nil, "report_id" => 45}

      result = register(form(source_info:))

      expect(traces).to eq([
        ["agent.created", "Agent", result.membership.agent_id,
          granted.merge("send_invitation" => false, "source_info" => source_info)],
        ["membership.created", "Membership", result.membership.id, granted.merge("source_info" => source_info)]
      ])
    end

    # L'identité, rafraîchie par ProConnect à la connexion, n'est pas corrigée.
    it "attaches a known agent to a known organisation, his identity untouched" do
      agent = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia", last_name: "Martin-Durand")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "13002526500013"))
      link = create(:organization_link, siret: "21750056000016", insee_code: "75056")

      result = nil
      expect { result = register(form(civility: "ms")) }.not_to change { [Agent.count, OrganizationLink.count] }

      expect(result).to be_success
      expect(result.agent_created).to be(false)
      expect(result.membership.organization_link).to eq(link)
      expect(agent.reload).to have_attributes(first_name: "Alicia", last_name: "Martin-Durand", civility: nil)
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    # Un agent né entre-temps sous la même adresse est rattaché (Membership#save_with_agent!, course réelle
    # dans create_concurrency_spec) : ni trace de création, ni invitation demandée par la création.
    it "neither traces nor tells an agent created meanwhile by a concurrent registration" do
      new_agent = Agent.new(email: "alice.martin@ville.fr")
      expect(Agent).to receive(:find_or_initialize_by).and_return(new_agent)
      agent = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia")

      result = register

      expect(result).to be_success
      expect(result.agent_created).to be(false)
      expect(agent.reload.first_name).to eq("Alicia")
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    # Deux premiers agents d'une organisation enregistrés ensemble créent chacun le lien : le premier a
    # commité depuis la recherche du second, dont la validation voit le lien. Le cas de l'index (lien non
    # encore commité) se joue sur deux connexions, dans create_concurrency_spec.
    it "reads the link committed meanwhile by a concurrent registration, that the validation finds taken" do
      link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
      taken = OrganizationLink.new(siret: "21750056000016", insee_code: "75056").tap(&:validate)
      expect(OrganizationLink).to receive(:find_or_create_by!).and_raise(ActiveRecord::RecordInvalid.new(taken))

      result = register

      expect(result.membership.organization_link).to eq(link)
      expect(OrganizationLink.count).to eq(1)
    end

    it "registers a local administrator without habilitation" do
      result = register(form(role: "local_administrator", data_stream_codes: []))

      expect(result.membership.reload).to have_attributes(role: "local_administrator", data_stream_codes: [])
    end

    # Un appel simultané a rattaché l'agent depuis les vérifications.
    it "refuses as already attached an agent attached since the checks, writing nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75056"))

      result = nil
      expect { result = register }.not_to change { written }

      expect(result).to be_failure
      expect(result.refusals).to eq([:already_attached])
    end

    # Un appel simultané a rattaché l'agent à ce SIRET sous un autre code guichet. Le lien créé pour la
    # demande part avec le refus.
    it "refuses as attached to the SIRET an agent attached since the checks under another insee code, writing nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:membership, agent:, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75101"))

      result = nil
      expect { result = register }.not_to change { written }

      expect(result).to be_failure
      expect(result.refusals).to eq([:siret_already_attached])
    end

    # Sans verrou, l'index unique du rattachement est le dernier filet. Le refus annule la création de
    # l'agent et du lien : le contexte ne doit pas la dire.
    it "refuses as already attached at the unique index, without telling the agent created" do
      expect(Membership).to receive(:new).and_wrap_original do |original, **attributes|
        original.call(**attributes).tap { expect(it).to receive(:save!).and_raise(ActiveRecord::RecordNotUnique) }
      end

      result = register

      expect(result).to be_failure
      expect(result.refusals).to eq([:already_attached])
      expect(result.agent_created).to be_nil
      expect(written).to eq([0, 0, 0, 0, 0])
    end

    # L'appelant a validé avant : une autre invalidité est un défaut, pas un refus à rendre.
    it "lets any other refusal raise, writing nothing" do
      expect { register(form(job_title: "x" * 256)) }.to raise_error(ActiveRecord::RecordInvalid, /Fonction/)
      expect { register(form(email: "alice.martin.ville.fr")) }.to raise_error(ActiveRecord::RecordInvalid, /Email/)

      expect(written).to eq([0, 0, 0, 0, 0])
    end

    # Sa suppression au même instant : un 404 dirait que la route n'existe pas. L'appel est rejouable (l'agent
    # sera créé) : une erreur serveur. La suppression se joue ici dans la transaction de Register, et
    # s'annule avec elle : seul compte ce qui n'est pas écrit.
    it "raises an agent vanished error when the known agent is deleted before his lock, writing nothing" do
      known = create(:agent, email: "alice.martin@ville.fr")
      expect(Agent).to receive(:find_or_initialize_by).and_wrap_original do |original, **attributes|
        original.call(**attributes).tap { Agent.where(id: known.id).delete_all }
      end

      expect { register }.to raise_error(described_class::AgentVanished)

      expect(written.drop(1)).to eq([0, 0, 0, 0])
    end

    it "writes nothing when a trace cannot be written" do
      expect(Event).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { register }.to raise_error(ActiveRecord::RecordInvalid)

      expect(written).to eq([0, 0, 0, 0, 0])
    end
  end
end
