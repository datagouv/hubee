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

    it "refuses memberships that are not a list" do
      expect(validated(habilitated_agent, {"memberships" => {}}).errors.details).to eq(memberships: [{error: :not_a_list}])
    end

    it "refuses more memberships than the bound" do
      memberships = Array.new(11) { creation }

      expect(validated(habilitated_agent, {"memberships" => memberships}).errors.details)
        .to eq(memberships: [{error: :too_many, count: 10}])
    end

    # Chaque code distinct coûte une question à hub-api : chaque élément n'est borné que seul.
    it "refuses, under base, more distinct codes to verify than the bound, and verifies none" do
      agent = habilitated_agent
      codes = Array.new(101) { "CODE#{it}" }

      submitted = validated(agent, {"memberships" => [
        creation.merge("data_stream_codes" => codes.first(60)),
        creation(siret: "21690123100011", insee_code: "69123").merge("data_stream_codes" => codes.last(60))
      ]})

      expect(submitted.errors.details).to eq(memberships: [{error: :too_many_data_stream_codes, count: 100}])
      expect(submitted.data_stream_entries).to eq([])
    end

    it "counts once a code cited twice, and never a code already held" do
      agent = habilitated_agent
      codes = ["CERTDC", *Array.new(99) { "CODE#{it}" }]

      submitted = validated(agent, {"memberships" => [
        {"id" => agent.memberships.sole.id, "data_stream_codes" => codes},
        creation.merge("data_stream_codes" => codes.drop(1))
      ]})

      expect(submitted).to be_valid
    end

    it "refuses an element that is not an object, designating it by its position" do
      submitted = validated(habilitated_agent, {"memberships" => [creation, "x"]})

      expect(submitted).not_to be_valid
      expect(submitted.entries.second.errors.details).to eq(base: [{error: :not_an_object}])
    end

    it "refuses to remove the last membership" do
      agent = habilitated_agent

      submitted = validated(agent, {"memberships" => [{"id" => agent.memberships.sole.id, "_destroy" => true}]})

      expect(submitted).not_to be_valid
      expect(submitted.errors.details).to eq(memberships: [{error: :at_least_one}])
    end

    it "accepts a move to another organisation of the same SIRET, removing then creating in one call" do
      agent = habilitated_agent

      move = {"memberships" => [
        {"id" => agent.memberships.sole.id, "_destroy" => true},
        creation(siret: "21750056000016", insee_code: "75101")
      ]}

      expect(form(agent, move)).to be_valid
    end

    it "refuses a creation on an organisation the agent already holds, as a line to drop" do
      submitted = validated(habilitated_agent, {"memberships" => [creation(siret: "21750056000016", insee_code: "75056")]})

      expect(submitted).not_to be_valid
      expect(submitted.entries.sole.errors.details).to eq(siret: [{error: :organization_already_attached}])
    end

    it "refuses the second of two creations on the same organisation, as a line to drop" do
      submitted = validated(habilitated_agent, {"memberships" => [creation, creation]})

      expect(submitted.entries.first.errors).to be_empty
      expect(submitted.entries.second.errors.details).to eq(siret: [{error: :organization_already_attached}])
    end

    it "refuses a creation on a SIRET the agent already holds through a membership not cited" do
      submitted = validated(habilitated_agent, {"memberships" => [creation(siret: "21750056000016", insee_code: "75101")]})

      expect(submitted).not_to be_valid
      expect(submitted.entries.sole.errors.details).to eq(siret: [{error: :siret_already_attached}])
    end

    it "refuses the second of two creations on the same SIRET" do
      submitted = validated(habilitated_agent, {"memberships" => [creation, creation(insee_code: "13201")]})

      expect(submitted).not_to be_valid
      expect(submitted.entries.first.errors).to be_empty
      expect(submitted.entries.second.errors.details).to eq(siret: [{error: :siret_already_attached}])
    end

    # Une donnée antérieure à la règle : la fiche reste corrigeable, en retirant l'un des deux.
    it "refuses, under base, two memberships on the same SIRET that the request does not cite" do
      agent = habilitated_agent
      link = OrganizationLink.create!(siret: "21750056000016", insee_code: "75101")
      # `insert` contourne la validation du modèle, comme l'a fait la donnée ancienne.
      Membership.insert({agent_id: agent.id, organization_link_id: link.id, role: "local_administrator"})
      second = Membership.find_by!(organization_link: link)
      agent.reload

      submitted = validated(agent, {"memberships" => [creation]})
      fixed = form(agent, {"memberships" => [{"id" => second.id, "_destroy" => true}]})

      expect(submitted.errors.details).to eq(memberships: [{error: :siret_already_attached}])
      expect(fixed).to be_valid
    end

    it "refuses an id cited twice, on its second occurrence" do
      agent = habilitated_agent
      id = agent.memberships.sole.id

      submitted = validated(agent, {"memberships" => [{"id" => id, "job_title" => "DGS"}, {"id" => id, "_destroy" => true}]})

      expect(submitted).not_to be_valid
      expect(submitted.entries.first.errors).to be_empty
      expect(submitted.entries.second.errors.details).to eq(id: [{error: :duplicated}])
    end

    it "refuses an id of a membership that belongs to another agent" do
      stranger = attach_agent(create(:agent), siret: "21130055300016", insee_code: "13055")

      submitted = validated(habilitated_agent, {"memberships" => [{"id" => stranger.id, "job_title" => "DGS"}]})

      expect(submitted).not_to be_valid
      expect(submitted.entries.sole.errors.details).to eq(id: [{error: :unknown}])
    end
  end

  describe "#entries" do
    it "reads each element once as a creation, an update or a removal" do
      agent = habilitated_agent
      paris = agent.memberships.sole
      lyon = attach_agent(agent, siret: "21690123100011", insee_code: "69123")

      entries = form(agent.reload, {"memberships" => [
        creation, creation(siret: "21130055300016", insee_code: "13201").merge("_destroy" => false),
        {"id" => paris.id, "job_title" => "DGS", "_destroy" => false}, {"id" => lyon.id, "_destroy" => true}
      ]}).entries

      expect(entries.map(&:class)).to eq([
        API::Internal::V1::MembershipCreation, API::Internal::V1::MembershipCreation,
        API::Internal::V1::MembershipUpdate, API::Internal::V1::MembershipRemoval
      ])
      expect(entries.last(2).map(&:membership)).to eq([paris, lyon])
    end

    {
      "an element that is not an object" => {element: "x", details: {base: [{error: :not_an_object}]}},
      "a _destroy that is not a JSON boolean" => {
        element: {"id" => "0190a0a0-0000-7000-8000-000000000000", "_destroy" => "true"},
        details: {_destroy: [{error: :inclusion, value: "true"}]}
      },
      "a removal without id" => {element: {"_destroy" => true}, details: {id: [{error: :blank}]}},
      "a null id" => {element: {"id" => nil, "role" => 1}, details: {id: [{error: :blank}]}},
      "an id that is not a string" => {element: {"id" => 42}, details: {id: [{error: :not_a_string}]}},
      "an id that designates no membership of the agent" => {
        element: {"id" => "0190a0a0-0000-7000-8000-000000000000", "role" => 1}, details: {id: [{error: :unknown}]}
      }
    }.each do |case_name, data|
      it "rejects #{case_name} with its single reason, judging nothing else" do
        submitted = validated(habilitated_agent, {"memberships" => [data[:element]]})

        expect(submitted.entries.sole).to be_a(API::Internal::V1::MembershipRejection)
        expect(submitted.entries.sole.errors.details).to eq(data[:details])
      end
    end

    it "rejects an unknown id cited twice as unknown each time, not as duplicated" do
      unknown = {"id" => "0190a0a0-0000-7000-8000-000000000000"}

      submitted = validated(habilitated_agent, {"memberships" => [unknown, unknown]})

      expect(submitted.entries.map { it.errors.details }).to eq([{id: [{error: :unknown}]}] * 2)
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

  describe "#organization_entries" do
    it "gives the creations whose organisation is well designated" do
      agent = habilitated_agent

      submitted = validated(agent, {"memberships" => [
        {"id" => agent.memberships.sole.id, "job_title" => "DGS"}, creation, creation(siret: "123")
      ]})

      expect(submitted.organization_entries).to eq([submitted.entries.second])
    end
  end

  describe "#data_stream_entries" do
    it "gives the elements whose codes are well formed" do
      agent = habilitated_agent

      submitted = validated(agent, {"memberships" => [
        {"id" => agent.memberships.sole.id, "data_stream_codes" => ["DECES"]},
        creation.merge("data_stream_codes" => ["AVEC ESPACE"])
      ]})

      expect(submitted.data_stream_entries).to eq([submitted.entries.first])
    end
  end
end
