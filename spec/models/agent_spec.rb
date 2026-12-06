# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent, type: :model do
  describe "validations" do
    subject { build(:agent) }

    it { is_expected.to validate_uniqueness_of(:provider_sub).ignoring_case_sensitivity }

    # Un agent enrôlé existe avant d'avoir ouvert sa première session.
    it { is_expected.to allow_value(nil).for(:provider_sub) }
    it { is_expected.to validate_presence_of(:email) }

    # ignoring_case_sensitivity : le matcher éprouve la casse en la permutant, or
    # `normalizes` la rabat en minuscules — la permutation entre donc en collision.
    it { is_expected.to validate_uniqueness_of(:email).ignoring_case_sensitivity }

    it "rejects an address without @" do
      agent = build(:agent, email: "alice.martin.ville.fr")

      expect(agent).not_to be_valid
      expect(agent.errors.details[:email]).to eq([{error: :invalid, value: "alice.martin.ville.fr"}])
    end

    # La borne d'une adresse (RFC 5321) : le format seul n'en pose aucune.
    it "rejects an address longer than 254 characters" do
      domain = "@ville.fr"

      longest = build(:agent, email: "#{"a" * (254 - domain.length)}#{domain}")
      too_long = build(:agent, email: "#{"a" * (255 - domain.length)}#{domain}")

      expect(longest).to be_valid
      expect(too_long).not_to be_valid
      expect(too_long.errors.details[:email]).to eq([{error: :too_long, count: 254}])
    end
  end

  describe "civility" do
    # Facultative : l'absence est un état légitime — l'import ne doit pas échouer sur un
    # stock V1 incomplet, et personne n'est forcé de se déclarer.
    it "accepts the closed list and nothing else, absence included" do
      expect(build(:agent, civility: "mr")).to be_valid
      expect(build(:agent, civility: "ms")).to be_valid
      expect(build(:agent, civility: nil)).to be_valid
      expect(build(:agent, civility: "docteur")).not_to be_valid
    end
  end

  describe "labels" do
    it "names the attribute and each of its values in French" do
      expect(described_class.human_attribute_name(:civility)).to eq("Civilité")
      expect(described_class.human_attribute_name("civilities.mr")).to eq("M.")
      expect(described_class.human_attribute_name("civilities.ms")).to eq("Mme")
    end
  end

  describe "associations" do
    subject { build(:agent) }

    it { is_expected.to have_many(:memberships) }
    it { is_expected.to have_many(:organization_links).through(:memberships) }
  end

  describe "memberships written through the agent" do
    it "refuses to remove the last membership" do
      agent = create(:membership).agent.reload
      membership = agent.memberships.sole

      agent.memberships_attributes = [{id: membership.id, _destroy: true}]

      expect(agent.save).to be(false)
      expect(agent.errors.details[:memberships]).to eq([{error: :at_least_one}])
      expect(agent.errors.messages[:memberships]).to eq(["doit compter au moins un rattachement : pour retirer tout accès, supprimez l'agent"])
      expect(Membership.exists?(membership.id)).to be(true)
    end

    it "removes a membership when another remains" do
      agent = create(:membership).agent
      leaving = create(:membership, agent:)

      agent.reload.memberships_attributes = [{id: leaving.id, _destroy: true}]

      expect(agent.save).to be(true)
      expect(agent.reload.memberships.size).to eq(1)
    end

    # Le retrait passe avant la création : le SIRET est libre quand le nouveau rattachement s'insère.
    it "moves the agent to another organisation of the same SIRET in one save" do
      agent = create(:membership).agent.reload
      membership = agent.memberships.sole
      other = create(:organization_link, siret: membership.organization_link.siret, insee_code: "999")

      agent.memberships_attributes = [{organization_link: other, data_stream_codes: ["CERTDC"]}, {id: membership.id, _destroy: true}]

      expect(agent.save).to be(true)
      expect(agent.reload.memberships.map(&:organization_link)).to eq([other])
    end

    # La position dans la requête, seul repère d'un rattachement à créer.
    it "indexes a membership error by its position in the attributes" do
      agent = create(:membership).agent.reload
      membership = agent.memberships.sole

      agent.memberships_attributes = [{id: membership.id, job_title: "Juriste"}, {organization_link: create(:organization_link), data_stream_codes: []}]

      expect(agent.save).to be(false)
      expect(agent.errors.details).to eq("memberships[1].data_stream_codes": [{error: :required_for_member}])
    end

    # L'agent né avec son rattachement contient déjà celui-ci dans son association.
    it "still saves a new agent with its membership once" do
      membership = build(:membership, email: "nouvel.agent@ville.fr")

      expect { membership.save_with_agent! }.to change(Membership, :count).by(1).and change(Agent, :count).by(1)
    end
  end
end
