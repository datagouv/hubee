# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::AgentUpdateForm do
  # Le décor (habilitated_agent, attach_agent) vient de spec/support/agent_update_helpers.rb.
  def form(agent, payload) = agent_update_form(agent, payload)

  def validated(agent, payload) = form(agent, payload).tap(&:validate)

  def creation(siret: "21130055300016", insee_code: "13055")
    {"siret" => siret, "insee_code" => insee_code, "role" => "member", "data_stream_codes" => ["CERTDC"]}
  end

  describe "#valid?" do
    it "accepts a call that changes nothing" do
      expect(form(habilitated_agent, {})).to be_valid
    end

    it "accepts a new address and a civility, ignoring first and last names" do
      agent = habilitated_agent

      expect(form(agent, {"email" => "a.martin@ville.fr", "civility" => "ms", "first_name" => 1, "last_name" => nil}))
        .to be_valid
    end

    {
      "a null address" => {email: nil, details: [{error: :blank}]},
      "an address that is not a string" => {email: 42, details: [{error: :not_a_string}]},
      "a malformed address" => {email: "alice", details: [{error: :invalid, value: "alice"}]},
      "an address longer than 254 characters" => {email: "#{"a" * 246}@ville.fr", details: [{error: :too_long, count: 254}]}
    }.each do |case_name, data|
      it "refuses #{case_name}" do
        expect(validated(habilitated_agent, {"email" => data[:email]}).errors.details).to eq(email: data[:details])
      end
    end

    it "accepts an address of 254 characters" do
      expect(form(habilitated_agent, {"email" => "#{"a" * 245}@ville.fr"})).to be_valid
    end

    it "accepts a civility cleared by null or an empty string" do
      agent = habilitated_agent(civility: "ms")

      expect(form(agent, {"civility" => nil})).to be_valid
      expect(form(agent, {"civility" => ""})).to be_valid
    end

    it "refuses an unknown civility and one that is not a string" do
      agent = habilitated_agent

      expect(validated(agent, {"civility" => "dr"}).errors.details).to eq(civility: [{error: :inclusion, value: "dr"}])
      expect(validated(agent, {"civility" => 1}).errors.details).to eq(civility: [{error: :not_a_string}])
    end

    it "refuses the request when its list refuses an element" do
      agent = habilitated_agent

      submitted = validated(agent, {"civility" => "ms", "memberships" => [{"id" => "0190a0a0-0000-7000-8000-000000000000"}]})

      expect(submitted).not_to be_valid
      expect(submitted.errors).to be_empty
      expect(submitted.membership_list.entries.sole.errors.details).to eq(id: [{error: :unknown}])
    end
  end

  describe "#identity_changes" do
    it "gives a new address and a new civility, before and after" do
      agent = habilitated_agent(civility: "ms")

      changes = form(agent, {"email" => " A.Martin@Ville.fr ", "civility" => "mr"}).identity_changes

      expect(changes).to eq(email: ["alice.martin@ville.fr", "a.martin@ville.fr"], civility: ["ms", "mr"])
    end

    it "sees no change in an address that differs only by case and spaces" do
      agent = habilitated_agent

      expect(form(agent, {"email" => " Alice.Martin@VILLE.fr", "civility" => nil}).identity_changes).to eq({})
    end

    it "gives a civility cleared" do
      agent = habilitated_agent(civility: "ms")

      expect(form(agent, {"civility" => ""}).identity_changes).to eq(civility: ["ms", nil])
    end
  end

  describe "#error_details" do
    it "nests the reasons as the request does, designating each element by its position" do
      agent = habilitated_agent

      submitted = validated(agent, {"email" => "alice", "memberships" => [
        {"id" => agent.memberships.sole.id, "_destroy" => true},
        creation.merge("role" => "chef"),
        creation(insee_code: "13201"),
        creation
      ]})

      expect(submitted.error_details).to eq(
        email: ["n'est pas valide"],
        memberships: {
          "1" => {role: ["n'est pas inclus(e) dans la liste"]},
          "2" => {siret: [
            "désigne un SIRET auquel l'agent est déjà rattaché sous un autre code INSEE : retirez l'autre " \
            "rattachement pour changer d'organisation"
          ]},
          "3" => {siret: ["désigne une organisation à laquelle l'agent est déjà rattaché"]}
        }
      )
    end

    it "puts the reasons of the whole list under base" do
      agent = habilitated_agent

      submitted = validated(agent, {"memberships" => [{"id" => agent.memberships.sole.id, "_destroy" => true}]})

      expect(submitted.error_details).to eq(
        memberships: {base: ["doit compter au moins un rattachement : pour retirer tout accès, supprimez l'agent"]}
      )
    end
  end
end
