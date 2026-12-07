# frozen_string_literal: true

require "rails_helper"

# Ce que le form porte en propre : la lecture du JSON, ce que Rails ne sait pas exprimer, la confirmation
# de tous les flux et l'imbrication des motifs. Les règles des modèles sont jugées dans leurs specs.
RSpec.describe API::Internal::V1::AgentUpdateForm do
  # Le décor (habilitated_agent, attach_agent) vient de spec/support/agent_update_helpers.rb : un membre
  # habilité sur CERTDC, à Paris.
  def form(agent, payload) = agent_update_form(agent, payload)

  def creation(siret: "21130055300016", insee_code: "13055", role: "member", codes: ["CERTDC"])
    {"siret" => siret, "insee_code" => insee_code, "role" => role, "data_stream_codes" => codes}
  end

  describe "#valid?" do
    it "accepts a call that changes nothing" do
      agent = habilitated_agent

      expect(form(agent, {})).to be_valid
      expect(agent).not_to be_changed
    end

    it "assigns the address and the civility it is given, ignoring first and last names" do
      agent = habilitated_agent(civility: "mr")

      submitted = form(agent, {"email" => " A.Martin@Ville.fr ", "civility" => "", "first_name" => "Bob", "last_name" => 1})

      expect(submitted).to be_valid
      expect(agent).to have_attributes(email: "a.martin@ville.fr", civility: nil, first_name: "Camille", last_name: "Martin")
    end

    it "lets the model judge the address" do
      submitted = form(habilitated_agent, {"email" => "alice"})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(email: ["n'est pas valide"])
    end

    it "updates a membership with the values a form posts" do
      agent = habilitated_agent
      membership = agent.memberships.to_a.sole

      submitted = form(agent, {"memberships" => [{"id" => membership.id, "_destroy" => "0", "job_title" => 12,
                                                  "data_stream_codes" => ["", "CERTDC", "DECES"]}]})

      expect(submitted).to be_valid
      expect(membership).not_to be_marked_for_destruction
      expect(membership).to have_attributes(job_title: "12", data_stream_codes: ["CERTDC", "DECES"])
    end

    it "removes a membership on each true form of _destroy" do
      [true, "true", "1", 1].each do |value|
        agent = habilitated_agent(email: "agent-#{value.inspect.hash.abs}@ville.fr")
        attach_agent(agent, siret: "21130055300016", insee_code: "13055")
        leaving = agent.reload.memberships.to_a.first

        expect(form(agent, {"memberships" => [{"id" => leaving.id, "_destroy" => value}]})).to be_valid
        expect(leaving).to be_marked_for_destruction
      end
    end

    it "deactivates and reactivates a membership on each form of active" do
      {false => [false, "false", "0", 0], true => [true, "true", "1", 1]}.each do |state, values|
        values.each do |value|
          agent = habilitated_agent(email: "agent-#{value.inspect.hash.abs}@ville.fr")
          membership = agent.memberships.to_a.sole
          membership.update!(active: !state)

          expect(form(agent, {"memberships" => [{"id" => membership.id, "active" => value}]})).to be_valid
          expect(membership.active).to be(state)
        end
      end
    end

    # Rails ferait de "non" ou 2 une activation : un agent désactivé rouvrirait sa session sur une faute de
    # frappe. null ou "" laisseraient l'état inchangé sans le dire.
    it "refuses an active a form never sends, assigning nothing" do
      agent = habilitated_agent
      membership = agent.memberships.to_a.sole
      membership.update!(active: false)

      ["non", 2, [], nil, ""].each do |value|
        submitted = form(agent, {"memberships" => [{"id" => membership.id, "active" => value, "job_title" => "Juriste"}]})

        expect(submitted).not_to be_valid
        expect(submitted.error_details).to eq(memberships: {"0" => {active: ["doit valoir true ou false, ou \"1\" ou \"0\" comme dans un formulaire"]}})
        expect(membership).to have_attributes(job_title: nil, active: false)
      end
    end

    # Un rattachement naît actif : la clé n'est lue que sur une modification.
    it "ignores active on a creation" do
      agent = habilitated_agent

      submitted = form(agent, {"memberships" => [creation.merge("active" => false)]})

      expect(submitted).to be_valid
      expect(agent.memberships.target.find(&:new_record?).active).to be(true)
    end

    # Rails ferait de "non", 2 ou [] un retrait, irréversible, et de null ou "" une ligne sans effet.
    it "refuses a _destroy a form never sends, assigning nothing" do
      agent = habilitated_agent
      membership = agent.memberships.to_a.sole

      ["non", 2, [], nil, ""].each do |value|
        submitted = form(agent, {"memberships" => [{"id" => membership.id, "_destroy" => value, "job_title" => "Juriste"}]})

        expect(submitted).not_to be_valid
        expect(submitted.error_details).to eq(memberships: {"0" => {_destroy: ["doit valoir true ou false, ou \"1\" ou \"0\" comme dans un formulaire"]}})
        expect(membership).to have_attributes(job_title: nil, marked_for_destruction?: false)
      end
    end

    {
      "a null id" => {element: {"id" => nil}, details: {id: ["doit être rempli(e)"]}},
      "a removal without id" => {element: {"_destroy" => true}, details: {id: ["doit être rempli(e)"]}},
      "an id that is not a string" => {element: {"id" => 1}, details: {id: ["ne désigne aucun rattachement de cet agent"]}},
      "an id of no membership of this agent" => {element: {"id" => "0190a0a0-0000-7000-8000-000000000000"}, details: {id: ["ne désigne aucun rattachement de cet agent"]}},
      "an element that is not an object" => {element: "CERTDC", details: {base: ["doit être un objet"]}}
    }.each do |case_name, data|
      it "refuses #{case_name}" do
        submitted = form(habilitated_agent, {"memberships" => [data[:element]]})

        expect(submitted).not_to be_valid
        expect(submitted.error_details).to eq(memberships: {"0" => data[:details]})
      end
    end

    it "refuses the second citation of a membership" do
      agent = habilitated_agent
      membership = agent.memberships.to_a.sole

      submitted = form(agent, {"memberships" => [{"id" => membership.id}, {"id" => membership.id, "_destroy" => true}]})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {"1" => {id: ["désigne un rattachement déjà cité plus haut dans la liste"]}})
      expect(membership).not_to be_marked_for_destruction
    end

    it "admits the organisation of a membership sent back as is, and refuses to change it" do
      agent = habilitated_agent
      membership = agent.memberships.to_a.sole

      expect(form(agent, {"memberships" => [{"id" => membership.id, "siret" => "21750056000016", "insee_code" => "75056"}]})).to be_valid

      submitted = form(agent.reload, {"memberships" => [{"id" => membership.id, "siret" => "21130055300016", "insee_code" => "13055"}]})
      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {"0" => {
        siret: ["ne se modifie pas : retirez le rattachement et créez-en un autre"],
        insee_code: ["ne se modifie pas : retirez le rattachement et créez-en un autre"]
      }})
    end

    it "builds a membership on the organisation a creation designates" do
      agent = habilitated_agent
      known = OrganizationLink.create!(siret: "21130055300016", insee_code: "13055")

      submitted = form(agent, {"memberships" => [creation, creation(siret: "21330063500017", insee_code: "33063")]})

      expect(submitted).to be_valid
      expect(submitted.new_memberships.map { it.membership.organization_link }).to match([known, have_attributes(new_record?: true, siret: "21330063500017")])
      expect(OrganizationLink.count).to eq(2)
    end

    it "refuses an incomplete creation" do
      submitted = form(habilitated_agent, {"memberships" => [{"siret" => "123", "role" => ""}]})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {"0" => {
        siret: ["doit comporter 14 chiffres"],
        insee_code: ["doit être rempli(e)"],
        role: ["doit être rempli(e)"],
        data_stream_codes: ["doit être fournie : une liste de codes, vide pour un administrateur local qui a accès à tous les flux"]
      }})
    end

    it "keeps request positions after a rejected element" do
      agent = habilitated_agent

      submitted = form(agent, {"memberships" => [{"id" => "inconnu"}, creation(codes: [])]})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {
        "0" => {id: ["ne désigne aucun rattachement de cet agent"]},
        "1" => {data_stream_codes: ["doit compter au moins un flux pour un membre"]}
      })
    end

    it "refuses a list that is not one, or of more than 10 elements" do
      agent = habilitated_agent

      expect(form(agent, {"memberships" => {}}).tap(&:valid?).error_details).to eq(memberships: {base: ["doit être une liste de rattachements"]})
      expect(form(agent, {"memberships" => Array.new(11) { {} }}).tap(&:valid?).error_details)
        .to eq(memberships: {base: ["ne peut pas compter plus de 10 rattachements"]})
    end

    it "puts the rule of the last membership under the base of the list" do
      agent = habilitated_agent

      submitted = form(agent, {"memberships" => [{"id" => agent.memberships.to_a.sole.id, "_destroy" => true}]})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {base: ["doit compter au moins un rattachement : pour retirer tout accès, supprimez l'agent"]})
    end

    it "names the organisation of a SIRET conflict under siret, in the words of the contract" do
      agent = habilitated_agent

      submitted = form(agent, {"memberships" => [creation(siret: "21750056000016", insee_code: "75101"), creation(siret: "21750056000016", insee_code: "75056")]})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {
        "0" => {siret: ["désigne un SIRET auquel l'agent est déjà rattaché sous un autre code INSEE : retirez l'autre rattachement pour changer d'organisation"]},
        "1" => {siret: ["désigne une organisation à laquelle l'agent est déjà rattaché"]}
      })
    end

    # `null` vaudrait une liste vide : tous les flux pour un administrateur local. Rien n'est affecté.
    it "refuses codes that are not a list of strings, on a modification as on a creation" do
      agent = habilitated_agent
      id = agent.memberships.to_a.sole.id

      refused = [nil, "CERTDC", ["CERTDC", 1], {"a" => "CERTDC"}].flat_map do |codes|
        [{"id" => id, "data_stream_codes" => codes}, creation(role: "local_administrator", codes:)].map do |element|
          form(Agent.find(agent.id), {"memberships" => [element]}).tap(&:validate).error_details
        end
      end

      expect(refused).to all(eq(memberships: {"0" => {data_stream_codes: ["doit être une liste de codes"]}}))
      expect(agent.reload.memberships.sole.data_stream_codes).to eq(["CERTDC"])
    end

    it "gives a malformed code list with the other reasons of a creation" do
      submitted = form(habilitated_agent, {"memberships" => [creation(siret: "123", codes: nil)]})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {"0" => {
        siret: ["doit comporter 14 chiffres"],
        data_stream_codes: ["doit être une liste de codes"]
      }})
    end

    # Un formulaire envoie un champ non renseigné en chaîne vide : elle efface, et renvoyée telle quelle, ne change rien.
    it "clears an optional field given as null or empty, and changes nothing when it was already empty" do
      agent = habilitated_agent
      membership = agent.memberships.to_a.sole
      membership.update!(job_title: "DGS", phone_number: "+33123456789")

      cleared = form(Agent.find(agent.id), {"memberships" => [{"id" => membership.id, "job_title" => "", "phone_number" => nil}]})
      unchanged = form(habilitated_agent(email: "bob.durand@ville.fr"), {"memberships" => [
        {"id" => Membership.joins(:agent).find_by!(agents: {email: "bob.durand@ville.fr"}).id, "job_title" => "", "phone_number" => ""}
      ]})

      expect(cleared).to be_valid
      expect(cleared.agent.memberships.sole).to have_attributes(job_title: nil, phone_number: nil)
      expect(unchanged).to be_valid
      expect(unchanged.agent.memberships.sole.changed?).to be(false)
    end

    it "shows a malformed code once, in the words of the membership" do
      agent = habilitated_agent

      submitted = form(agent, {"memberships" => [{"id" => agent.memberships.to_a.sole.id, "data_stream_codes" => ["pas un code"]}]})

      expect(submitted).not_to be_valid
      expect(submitted.error_details).to eq(memberships: {"0" => {data_stream_codes: ["contient un code invalide : « pas un code »"]}})
      expect(submitted.requested_memberships).to eq([])
    end

    describe "confirmation of all data streams" do
      {
        "a member made a local administrator without data stream" => {element: {"role" => "local_administrator", "data_stream_codes" => []}, error: "doit être confirmé pour donner à cet administrateur local l'accès à tous les flux de l'organisation"},
        "a confirmation on a restricted membership" => {element: {"all_data_streams" => true}, error: "ne s'applique qu'à un administrateur local sans flux sélectionné"},
        "a confirmation that is not a boolean" => {element: {"role" => "local_administrator", "data_stream_codes" => [], "all_data_streams" => "true"}, error: "doit être le booléen JSON true ou false"}
      }.each do |case_name, data|
        it "refuses #{case_name}" do
          agent = habilitated_agent

          submitted = form(agent, {"memberships" => [{"id" => agent.memberships.to_a.sole.id, **data[:element]}]})

          expect(submitted).not_to be_valid
          expect(submitted.error_details).to eq(memberships: {"0" => {all_data_streams: [data[:error]]}})
        end
      end

      it "grants all data streams once confirmed" do
        agent = habilitated_agent

        expect(form(agent, {"memberships" => [{"id" => agent.memberships.to_a.sole.id, "role" => "local_administrator", "data_stream_codes" => [], "all_data_streams" => true}]})).to be_valid
      end

      it "asks it for a local administrator created without data stream" do
        submitted = form(habilitated_agent, {"memberships" => [creation(role: "local_administrator", codes: [])]})

        expect(submitted).not_to be_valid
        expect(submitted.error_details).to eq(memberships: {"0" => {all_data_streams: ["doit être confirmé pour donner à cet administrateur local l'accès à tous les flux de l'organisation"]}})
      end

      # Une fiche renvoyée telle quelle : l'accès à tous les flux est déjà accordé.
      it "does not ask it of a local administrator already granted all data streams" do
        agent = create(:agent)
        membership = attach_agent(agent, siret: "21750056000016", insee_code: "75056", role: "local_administrator", codes: [])

        expect(form(agent.reload, {"memberships" => [{"id" => membership.id, "role" => "local_administrator", "data_stream_codes" => []}]})).to be_valid
      end
    end
  end

  describe "#email_taken?" do
    it "tells an address carried by another agent, without rendering it as a motive" do
      create(:agent, email: "pris@ville.fr")

      submitted = form(habilitated_agent, {"email" => "pris@ville.fr"})

      expect(submitted).not_to be_valid
      expect(submitted.email_taken?).to be(true)
      expect(submitted.error_details).to eq({})
    end
  end

  describe "#requested_memberships" do
    it "gives the created and modified memberships, with only the codes they add to verify" do
      agent = habilitated_agent
      membership = agent.memberships.to_a.sole
      attach_agent(agent, siret: "21330063500017", insee_code: "33063")
      leaving = agent.reload.memberships.find { it.id != membership.id }

      submitted = form(agent, {"memberships" => [{"id" => membership.id, "data_stream_codes" => ["CERTDC", "DECES"]},
        {"id" => leaving.id, "_destroy" => true}, creation(codes: ["AEC"])]})

      expect(submitted).to be_valid
      expect(submitted.requested_memberships.map { [it.position, it.data_stream_codes_to_verify] }).to eq([[0, ["DECES"]], [2, ["AEC"]]])
      expect(submitted.codes_to_verify).to eq(0 => ["DECES"], 2 => ["AEC"])
      expect(submitted.new_memberships.map(&:position)).to eq([2])
      expect(submitted.new_memberships.sole).to have_attributes(siret: "21130055300016", insee_code: "13055")
    end
  end

  describe "#error_details" do
    it "renders a refusal placed on a requested membership under its position" do
      submitted = form(habilitated_agent, {"memberships" => [creation]})
      submitted.valid?

      submitted.new_memberships.sole.errors.add(:siret, :unknown_organization)

      expect(submitted.error_details).to eq(memberships: {"0" => {siret: ["ne désigne, avec ce code INSEE, aucune organisation du référentiel"]}})
    end
  end
end
