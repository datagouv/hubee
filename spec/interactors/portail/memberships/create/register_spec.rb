# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Create::Register do
  describe ".call" do
    let(:organization_link) { create(:organization_link, siret: "21750056000016", insee_code: "75056") }

    def origin = {request_id: "req-1", actor_agent_id: "a-1", actor_email: "admin@ville.fr"}

    # Le rattachement tel que le contrôleur le construit, depuis l'organisation de l'administrateur.
    def addition(email: "alice.martin@ville.fr", role: "member", data_stream_codes: ["CERTDC"])
      organization_link.memberships.build(email:, role:, data_stream_codes:)
    end

    def register(membership) = described_class.call(membership:, origin:)

    def granted
      {
        "request_id" => "req-1", "actor_agent_id" => "a-1", "actor_email" => "admin@ville.fr",
        "email" => "alice.martin@ville.fr", "siret" => "21750056000016", "insee_code" => "75056",
        "role" => "member", "data_stream_codes" => ["CERTDC"]
      }
    end

    def traces = Event.order(:created_at).pluck(:event_type, :eventable_type, :eventable_id, :metadata)

    def written = [Agent.count, Membership.count, DataStreamAccess.count, Event.count]

    # Le portail invite toujours : la trace de l'agent le dit.
    it "writes a new agent, his membership and their traces, the invitation asked for" do
      result = register(addition)

      expect(result).to be_success
      expect(result.membership).to have_attributes(persisted?: true, organization_link:)
      expect(result.membership.agent).to have_attributes(persisted?: true, email: "alice.martin@ville.fr")
      expect(traces).to eq([
        ["agent.created", "Agent", result.membership.agent_id, granted.merge("send_invitation" => true)],
        ["membership.created", "Membership", result.membership.id, granted]
      ])
    end

    it "attaches a known agent with the trace of his membership alone" do
      create(:agent, email: "alice.martin@ville.fr")

      result = register(addition)

      expect(result).to be_success
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    # Un agent né entre-temps sous la même adresse est rattaché (Membership#save_with_agent!) : sans trace de
    # création, puisque l'ajout ne l'a pas créé.
    it "traces the membership alone when the agent was created meanwhile by a concurrent addition" do
      membership = addition
      create(:agent, email: "alice.martin@ville.fr")

      result = register(membership)

      expect(result).to be_success
      expect(traces).to eq([["membership.created", "Membership", result.membership.id, granted]])
    end

    # Un ajout simultané a rattaché l'agent depuis la validation du formulaire : l'erreur reste sur le
    # rattachement, que le formulaire ré-affiche.
    it "fails with the error on the membership for an agent attached since the validation, writing nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      membership = addition
      create(:membership, agent:, organization_link:, data_stream_codes: ["AEC"])

      result = nil
      expect { result = register(membership) }.not_to change { written }

      expect(result).to be_failure
      expect(membership.errors.details).to eq(agent_id: [{error: :taken, value: agent.id}])
    end

    it "fails with the error on the membership for an agent attached since the validation under another insee code" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      membership = addition
      same_siret = create(:organization_link, siret: "21750056000016", insee_code: "75101")
      create(:membership, agent:, organization_link: same_siret, data_stream_codes: ["AEC"])

      result = nil
      expect { result = register(membership) }.not_to change { written }

      expect(result).to be_failure
      expect(membership.errors.details).to eq(organization_link: [{error: :siret_already_attached}])
    end

    # Sans verrou, l'index unique du rattachement est le dernier filet : son refus prend le motif de la
    # validation, et la création de l'agent est annulée avec lui.
    it "fails as already attached at the unique index, writing nothing" do
      membership = addition
      expect(membership).to receive(:save!).and_raise(ActiveRecord::RecordNotUnique)

      result = register(membership)

      expect(result).to be_failure
      expect(membership.errors.details).to eq(agent_id: [{error: :taken}])
      expect(membership.errors.full_messages).to eq(["Agent est déjà rattaché à cette organisation"])
      expect(written).to eq([0, 0, 0, 0])
    end

    # ValidateMembership a jugé l'adresse avant : une autre invalidité de l'agent est un défaut.
    it "lets an invalid new agent raise, writing nothing" do
      expect { register(addition(email: "alice")) }.to raise_error(ActiveRecord::RecordInvalid, /Email/)

      expect(written).to eq([0, 0, 0, 0])
    end

    # Sa suppression au même instant : l'erreur « introuvable » du verrou se rendrait en page introuvable après
    # un envoi. L'ajout est rejouable : une erreur serveur.
    it "raises an agent vanished error when the known agent is deleted before his lock, writing nothing" do
      known = create(:agent, email: "alice.martin@ville.fr")
      membership = organization_link.memberships.build(agent: Agent.find(known.id), role: "member", data_stream_codes: ["CERTDC"])
      Agent.where(id: known.id).delete_all

      expect { register(membership) }.to raise_error(described_class::AgentVanished)

      expect(written).to eq([0, 0, 0, 0])
    end

    it "writes nothing when a trace cannot be written" do
      expect(Event).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { register(addition) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(written).to eq([0, 0, 0, 0])
    end
  end
end
