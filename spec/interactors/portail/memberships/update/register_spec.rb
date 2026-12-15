# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Update::Register do
  describe ".call" do
    let(:organization_link) { create(:organization_link, siret: "21750056000016", insee_code: "75056") }
    let!(:actor) { create(:membership, :local_administrator, organization_link:) }

    def origin = {request_id: "req-1", actor_agent_id: actor.agent_id, actor_email: actor.email}

    def colleague(**attributes)
      create(:membership, agent: create(:agent, email: "alice.martin@ville.fr"), organization_link:, **attributes)
    end

    # L'état d'avant, puis la saisie : ce que ValidateMembership a laissé.
    def register(membership, attributes: {}, data_stream_codes: nil)
      before = Portail::Memberships::Update.traced_state(membership)
      membership.assign_attributes(attributes)
      membership.data_stream_codes = data_stream_codes if data_stream_codes
      described_class.call(membership:, before:, origin:)
    end

    def traces = Event.order(:created_at).pluck(:event_type, :eventable_type, :eventable_id, :metadata)

    def designation = {"email" => "alice.martin@ville.fr", "siret" => "21750056000016", "insee_code" => "75056"}

    it "writes the update with the before and after of the changed fields only, the data streams sorted" do
      membership = colleague(job_title: "Juriste", phone_number: "01 42 76 20 00", data_stream_codes: ["CERTDC"])

      result = register(membership, attributes: {job_title: "Greffière", phone_number: "01 42 76 20 00", active: false},
        data_stream_codes: ["RECENSEMENT", "AEC"])

      expect(result).to be_success
      expect(membership.reload).to have_attributes(job_title: "Greffière", active: false,
        data_stream_codes: contain_exactly("AEC", "RECENSEMENT"))
      expect(traces).to eq([["membership.updated", "Membership", membership.id, {
        "request_id" => "req-1", "actor_agent_id" => actor.agent_id, "actor_email" => actor.email, **designation,
        "before" => {"job_title" => "Juriste", "active" => true, "data_stream_codes" => ["CERTDC"]},
        "after" => {"job_title" => "Greffière", "active" => false, "data_stream_codes" => ["AEC", "RECENSEMENT"]}
      }]])
    end

    it "closes the sessions of a deactivated agent, and only his" do
      membership = colleague(data_stream_codes: ["CERTDC"])
      create_list(:provider_session, 2, membership:)
      kept = [create(:provider_session, membership: actor), create(:provider_session, :denied)]

      result = register(membership, attributes: {active: false})

      expect(result).to be_success
      expect(ProviderSession.all).to match_array(kept)
    end

    it "keeps the sessions of an agent who stays active" do
      membership = colleague(data_stream_codes: ["CERTDC"])
      session = create(:provider_session, membership:)

      expect(register(membership, attributes: {job_title: "Juriste", active: true})).to be_success
      expect(ProviderSession.sole).to eq(session)
    end

    # Un envoi simultané a écrit après la lecture de celui-ci, ajoutant le même flux et un autre : le dernier
    # envoi l'emporte, sans heurter l'unicité des habilitations.
    it "applies the data streams sent over those a simultaneous write has just changed" do
      membership = colleague(data_stream_codes: ["CERTDC", "RECENSEMENT"])
      before = Portail::Memberships::Update.traced_state(membership)
      membership.data_stream_codes = ["CERTDC", "AEC"]
      Membership.find(membership.id).update!(data_stream_codes: ["CERTDC", "AEC", "ETAT-CIVIL"])

      result = described_class.call(membership:, before:, origin:)

      expect(result).to be_success
      expect(DataStreamAccess.where(membership_id: membership.id).pluck(:data_stream_code))
        .to contain_exactly("AEC", "CERTDC")
      expect(traces.sole.last).to include("before" => {"data_stream_codes" => ["CERTDC", "RECENSEMENT"]},
        "after" => {"data_stream_codes" => ["AEC", "CERTDC"]})
    end

    it "writes no trace when nothing changes" do
      membership = colleague(job_title: "Juriste", data_stream_codes: ["CERTDC"])

      result = register(membership, attributes: {job_title: "Juriste"}, data_stream_codes: ["CERTDC"])

      expect(result).to be_success
      expect(traces).to be_empty
    end

    it "demotes a local administrator while another one remains" do
      membership = colleague(role: "local_administrator", data_stream_codes: [])

      result = register(membership, attributes: {role: "member"}, data_stream_codes: ["CERTDC"])

      expect(result).to be_success
      expect(membership.reload.role).to eq("member")
      expect(traces.sole.last).to include("before" => {"role" => "local_administrator", "data_stream_codes" => []},
        "after" => {"role" => "member", "data_stream_codes" => ["CERTDC"]})
    end

    # L'auteur a été rétrogradé ou désactivé depuis qu'il a ouvert la page : sans lui, l'agent visé était le
    # dernier administrateur local actif de la structure.
    {
      "demotion" => {role: "member", data_stream_codes: ["CERTDC"]},
      "deactivation" => {active: false}
    }.each do |change, attributes|
      it "refuses the #{change} of the last active local administrator, writing nothing" do
        membership = colleague(role: "local_administrator", data_stream_codes: [])
        actor.update!(active: false)

        result = register(membership, attributes: attributes.except(:data_stream_codes),
          data_stream_codes: attributes[:data_stream_codes])

        expect(result).to be_failure
        expect(result.error).to eq(:last_local_administrator)
        expect(membership.reload).to have_attributes(role: "local_administrator", active: true, data_stream_codes: [])
        expect(traces).to be_empty
      end
    end

    # Lu désactivé en début de requête, l'agent visé a été réactivé depuis, puis l'auteur rétrogradé : il est le
    # dernier administrateur local actif, et l'envoi le garde désactivé.
    it "refuses the demotion of the last active local administrator read deactivated before a simultaneous write" do
      membership = colleague(role: "local_administrator", data_stream_codes: [], active: false)
      Membership.find(membership.id).update!(active: true)
      actor.update!(active: false)

      result = register(membership, attributes: {role: "member", active: false}, data_stream_codes: ["CERTDC"])

      expect(result).to be_failure
      expect(result.error).to eq(:last_local_administrator)
      expect(membership.reload).to have_attributes(role: "local_administrator", active: true, data_stream_codes: [])
      expect(traces).to be_empty
    end

    # Une organisation sans administrateur local existe déjà : seul l'enregistrement qui retire le dernier est
    # refusé.
    it "updates a member of an organisation without any active local administrator" do
      actor.update!(active: false)
      membership = colleague(data_stream_codes: ["CERTDC"])

      expect(register(membership, attributes: {job_title: "Juriste"})).to be_success
      expect(membership.reload.job_title).to eq("Juriste")
    end

    it "does not count a local administrator of another organisation sharing the SIRET" do
      membership = colleague(role: "local_administrator", data_stream_codes: [])
      actor.update!(role: "member", data_stream_codes: ["CERTDC"])
      create(:membership, :local_administrator, organization_link: create(:organization_link, siret: "21750056000016"))

      expect(register(membership, attributes: {active: false})).to be_failure
    end
  end
end
