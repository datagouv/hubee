# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::AgentUpdateForm do
  let(:agent) { create(:agent, email: "alice.martin@ville.fr", civility: "ms") }

  def errors_of(form)
    form.validate
    form.errors.details
  end

  # Le cas standard : un membre habilité sur un flux.
  def attach(role: "member", codes: ["CERTDC"], **organization)
    create(:membership, agent:, role:, organization_link: create(:organization_link, **organization)).tap do |membership|
      codes.each { create(:data_stream_access, membership:, data_stream_code: it) }
    end
  end

  # Comme le controller : les rattachements préchargés avec leur organisation et leurs flux.
  def form_with(**attributes)
    described_class.new(agent: Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id), **attributes)
  end

  # Une création telle que reçue dans le JSON : un membre habilité sur un flux.
  def creation(overrides = {})
    {"siret" => "21750056000016", "insee_code" => "75056", "role" => "member", "data_stream_codes" => ["CERTDC"]}.merge(overrides)
  end

  describe "#changes" do
    it "is empty when no key is received" do
      form = described_class.new(agent:)

      expect(form.changes).to eq({})
      expect(form.email_changed?).to be(false)
    end

    it "gives the before and after of each received field" do
      form = described_class.new(agent:, email: "alice.dupont@ville.fr", civility: "mr")

      expect(form.changes).to eq(email: ["alice.martin@ville.fr", "alice.dupont@ville.fr"], civility: ["ms", "mr"])
      expect(form.email_changed?).to be(true)
    end

    it "leaves out a field that was not received" do
      form = described_class.new(agent:, civility: "mr")

      expect(form.changes).to eq(civility: ["ms", "mr"])
      expect(form.email_changed?).to be(false)
    end

    it "sees no change for the same address in another case" do
      form = described_class.new(agent:, email: " Alice.Martin@Ville.fr ")

      expect(form.changes).to eq({})
      expect(form.email_changed?).to be(false)
    end

    it "sees no change for the same civility" do
      expect(described_class.new(agent:, civility: "ms").changes).to eq({})
    end

    it "reads a blank civility as an erasure" do
      expect(described_class.new(agent:, civility: "").changes).to eq(civility: ["ms", nil])
    end

    it "reads a null civility as an erasure" do
      expect(described_class.new(agent:, civility: nil).changes).to eq(civility: ["ms", nil])
    end
  end

  describe "#valid?" do
    it "accepts an update without any key" do
      expect(described_class.new(agent:)).to be_valid
    end

    it "accepts a well-formed address and a civility of the closed list" do
      expect(described_class.new(agent:, email: "alice.dupont@ville.fr", civility: "mr")).to be_valid
    end

    it "refuses an address that is blank" do
      expect(errors_of(described_class.new(agent:, email: ""))).to eq(email: [{error: :blank}])
    end

    it "refuses an address that is null" do
      expect(errors_of(described_class.new(agent:, email: nil))).to eq(email: [{error: :blank}])
    end

    it "refuses a malformed address" do
      expect(errors_of(described_class.new(agent:, email: "pas-une-adresse"))).to eq(email: [{error: :invalid, value: "pas-une-adresse"}])
    end

    # La borne d'une adresse électronique (RFC 5321) : au-delà, aucune boîte ne la reçoit.
    it "accepts an address of 254 characters and refuses a longer one" do
      domain = "#{"b" * 63}.#{"c" * 63}.#{"d" * 58}.fr"
      longest = "#{"a" * 64}@#{domain}"

      expect(longest.length).to eq(254)
      expect(described_class.new(agent:, email: longest)).to be_valid
      expect(errors_of(described_class.new(agent:, email: "a#{longest}"))).to eq(email: [{error: :too_long, count: 254}])
    end

    it "refuses a civility outside the closed list" do
      expect(errors_of(described_class.new(agent:, civility: "x"))).to eq(civility: [{error: :inclusion, value: "x"}])
    end
  end

  describe "#valid_on?" do
    it "is true for a field without reason and false for one with" do
      form = described_class.new(agent:, email: "pas-une-adresse")
      form.validate

      expect(form.valid_on?(:civility)).to be(true)
      expect(form.valid_on?(:email)).to be(false)
    end
  end

  describe "#error_details" do
    it "gives the reasons by field" do
      form = described_class.new(agent:, email: "", civility: "x")
      form.validate

      expect(form.error_details).to eq(email: ["doit être rempli(e)"], civility: ["n'est pas inclus(e) dans la liste"])
    end
  end

  describe "#membership_changes" do
    it "is nil and judges no list rule when memberships is absent" do
      form = form_with(civility: "mr")

      expect(form.membership_changes).to be_nil
      # L'agent n'a aucun rattachement : la règle « au moins un » n'est pas jugée sans la clé.
      expect(form).to be_valid
      expect([form.organizations_to_verify, form.data_stream_codes_to_verify]).to eq([[], []])
    end

    it "is the list of the received elements, resolved on the memberships of the agent" do
      membership = attach

      form = form_with(memberships: [{"id" => membership.id, "role" => "local_administrator"}, creation("siret" => "21690123400019", "insee_code" => "69123")])

      expect(form.membership_changes).to be_a(API::Internal::V1::MembershipChanges)
      expect(form.membership_changes.updates.map(&:membership)).to eq([membership])
      expect(form.membership_changes.creations.map(&:organization_key)).to eq([["21690123400019", "69123"]])
    end

    it "keeps today's identity changes when memberships is received" do
      membership = attach

      form = form_with(email: "alice.dupont@ville.fr", memberships: [{"id" => membership.id, "job_title" => "Archiviste"}])

      expect(form.changes).to eq(email: ["alice.martin@ville.fr", "alice.dupont@ville.fr"])
      expect(form.email_changed?).to be(true)
    end
  end

  describe "#valid? with memberships" do
    # Comme Rails pour une association : le form ne tient pas si sa liste ne tient pas.
    it "is invalid when the list is, on an element or on the list itself" do
      membership = attach

      [[{"id" => membership.id, "role" => "x"}], [{"id" => membership.id, "_destroy" => true}], nil].each do |memberships|
        expect(errors_of(form_with(memberships:))).to eq(membership_changes: [{error: :invalid}])
      end
    end

    it "judges the identity and the memberships together" do
      membership = attach

      form = form_with(email: "pas-une-adresse", memberships: [{"id" => membership.id, "_destroy" => true}])

      expect(errors_of(form)).to eq(email: [{error: :invalid, value: "pas-une-adresse"}], membership_changes: [{error: :invalid}])
      expect(form.membership_changes.errors.details).to eq(base: [{error: :at_least_one}])
    end
  end

  describe "#organizations_to_verify and #data_stream_codes_to_verify" do
    it "gives those of the list, positioned like the request" do
      membership = attach

      form = form_with(memberships: [
        {"id" => membership.id, "data_stream_codes" => ["CERTDC", "DECES"]},
        creation("siret" => "21690123400019", "insee_code" => "69123", "data_stream_codes" => ["NAISSANCE"])
      ]).tap(&:validate)

      expect(form.organizations_to_verify).to eq([{siret: "21690123400019", insee_code: "69123", membership: 1}])
      expect(form.data_stream_codes_to_verify).to eq([{code: "DECES", membership: 0}, {code: "NAISSANCE", membership: 1}])
    end
  end

  describe "#error_details with memberships" do
    it "nests the reasons of the list as the contract does" do
      kept = attach(siret: "21750056000016", insee_code: "75056")
      other = attach

      form = form_with(email: "pas-une-adresse", memberships: [
        {"id" => other.id, "_destroy" => true},
        {"id" => kept.id, "role" => "x"},
        {"id" => SecureRandom.uuid},
        creation,
        42
      ])
      form.validate

      expect(form.error_details).to eq(
        email: ["n'est pas valide"],
        memberships: {
          "1" => {role: ["n'est pas inclus(e) dans la liste"]},
          "2" => {id: ["ne désigne aucun rattachement de cet agent"]},
          "3" => {siret: ["déjà présent dans la liste"]},
          "4" => {base: ["doit être un objet"]}
        }
      )
    end

    it "words the reasons of the list under base" do
      membership = attach

      form = form_with(memberships: [{"id" => membership.id, "_destroy" => true}]).tap(&:validate)

      expect(form.error_details).to eq(memberships: {"base" => ["doit contenir au moins un rattachement"]})
    end

    it "gives a refusal added to an element after the validation" do
      attach

      form = form_with(memberships: [creation("siret" => "21690123400019", "insee_code" => "69123")]).tap(&:validate)
      form.membership_changes.element(0).errors.add(:siret, :unknown_organization)

      expect(form.error_details).to eq(memberships: {"0" => {siret: ["ne désigne, avec ce code INSEE, aucune organisation du référentiel"]}})
    end

    it "is empty for a valid request" do
      membership = attach

      expect(form_with(civility: "mr", memberships: [{"id" => membership.id}]).tap(&:validate).error_details).to eq({})
    end
  end
end
