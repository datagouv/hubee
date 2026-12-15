# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update::Write do
  let(:api_client) { create(:oauth_application, name: "admin-portal") }

  describe ".call" do
    def write(form)
      described_class.call(form: form.tap(&:validate), api_client:, request_id: "req-1", declared_actor: "admin:42")
    end

    def written
      [Agent.count, OrganizationLink.count, Membership.count, DataStreamAccess.count, Event.count]
    end

    def traced(**fields)
      {"api_client" => "admin-portal", "api_client_uid" => api_client.uid, "request_id" => "req-1",
       "declared_actor" => "admin:42", **fields.deep_stringify_keys}
    end

    it "writes identity, removals, modifications and creations with one trace per changed object" do
      agent = habilitated_agent(civility: "ms")
      paris = agent.memberships.sole
      lyon = attach_agent(agent, siret: "21690123100011", insee_code: "69123")
      form = agent_update_form(agent.reload, {"email" => "a.martin@ville.fr", "civility" => "mr", "memberships" => [
        {"id" => lyon.id, "_destroy" => true},
        {"id" => paris.id, "role" => "local_administrator", "job_title" => "DGS"},
        {"siret" => "21130055300016", "insee_code" => "13055", "role" => "member", "data_stream_codes" => ["DECES", "CERTDC"],
         "job_title" => "Officier d'état civil", "phone_number" => "+33123456789"}
      ]})

      result = write(form)

      expect(result).to be_success
      marseille = Membership.joins(:organization_link).find_by!(organization_links: {siret: "21130055300016"})
      expect(result.agent.reload).to have_attributes(email: "a.martin@ville.fr", civility: "mr")
      expect(result.agent.memberships).to contain_exactly(paris, marseille)
      expect(paris.reload).to have_attributes(role: "local_administrator", job_title: "DGS", data_stream_codes: ["CERTDC"])
      expect(marseille).to have_attributes(role: "member", data_stream_codes: contain_exactly("CERTDC", "DECES"))
      expect(Membership.exists?(lyon.id)).to be(false)
      expect(Event.order(:created_at).pluck(:event_type, :eventable_type, :eventable_id, :metadata)).to eq([
        ["agent.updated", "Agent", agent.id, traced(
          email: "a.martin@ville.fr",
          before: {email: "alice.martin@ville.fr", civility: "ms"}, after: {email: "a.martin@ville.fr", civility: "mr"}
        )],
        # Création et retrait : l'état à plat, comme la trace de l'enregistrement, ni fonction ni téléphone.
        ["membership.deleted", "Membership", lyon.id, traced(
          email: "a.martin@ville.fr", siret: "21690123100011", insee_code: "69123", role: "member", data_stream_codes: ["CERTDC"]
        )],
        ["membership.updated", "Membership", paris.id, traced(
          email: "a.martin@ville.fr", siret: "21750056000016", insee_code: "75056",
          before: {role: "member", job_title: nil}, after: {role: "local_administrator", job_title: "DGS"}
        )],
        ["membership.created", "Membership", marseille.id, traced(
          email: "a.martin@ville.fr", siret: "21130055300016", insee_code: "13055", role: "member",
          data_stream_codes: ["DECES", "CERTDC"]
        )]
      ])
    end

    it "replaces the habilitations of a membership, adding and removing codes" do
      agent = habilitated_agent
      membership = agent.memberships.sole

      result = write(agent_update_form(agent, {"memberships" => [{"id" => membership.id, "data_stream_codes" => ["DECES", "AEC"]}]}))

      expect(result).to be_success
      expect(membership.reload.data_stream_codes).to contain_exactly("DECES", "AEC")
      expect(Event.sole.metadata).to include(
        "before" => {"data_stream_codes" => ["CERTDC"]}, "after" => {"data_stream_codes" => ["AEC", "DECES"]}
      )
    end

    # Un membre a toujours une habilitation : les codes ajoutés doivent précéder le rôle, sans quoi la
    # validation du rattachement refuserait une demande valide.
    it "makes a local administrator without habilitation a habilitated member" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      membership = attach_agent(agent, siret: "21750056000016", insee_code: "75056", role: "local_administrator", codes: [])

      result = write(agent_update_form(agent.reload, {"memberships" => [
        {"id" => membership.id, "role" => "member", "data_stream_codes" => ["CERTDC"]}
      ]}))

      expect(result).to be_success
      expect(membership.reload).to have_attributes(role: "member", data_stream_codes: ["CERTDC"])
      expect(Event.sole.metadata).to include(
        "before" => {"role" => "local_administrator", "data_stream_codes" => []},
        "after" => {"role" => "member", "data_stream_codes" => ["CERTDC"]}
      )
    end

    it "makes a habilitated member a local administrator without habilitation" do
      agent = habilitated_agent
      membership = agent.memberships.sole

      result = write(agent_update_form(agent, {"memberships" => [
        {"id" => membership.id, "role" => "local_administrator", "data_stream_codes" => [], "all_data_streams" => true}
      ]}))

      expect(result).to be_success
      expect(membership.reload).to have_attributes(role: "local_administrator", data_stream_codes: [])
    end

    # Fermées à la désactivation, pas à la requête suivante de l'agent : réactivé entre-temps, il les retrouverait.
    it "closes the sessions of a deactivated membership only" do
      agent = habilitated_agent
      paris = agent.memberships.sole
      lyon = attach_agent(agent, siret: "21690123100011", insee_code: "69123")
      paris_session = create(:provider_session, membership: paris)
      lyon_session = create(:provider_session, membership: lyon)
      other_session = create(:provider_session, membership: create(:membership, organization_link: paris.organization_link))

      result = write(agent_update_form(agent.reload, {"memberships" => [{"id" => paris.id, "active" => false}]}))

      expect(result).to be_success
      expect(paris.reload.active).to be(false)
      expect(ProviderSession.all).to contain_exactly(lyon_session, other_session)
      expect(ProviderSession.exists?(paris_session.id)).to be(false)
    end

    {
      "stays active" => {"job_title" => "DGS"},
      "was already deactivated" => {"active" => false}
    }.each do |case_name, change|
      it "keeps the sessions of a membership that #{case_name}" do
        agent = habilitated_agent
        membership = agent.memberships.sole
        membership.update!(active: false) if change.key?("active")
        session = create(:provider_session, membership:)

        result = write(agent_update_form(agent.reload, {"memberships" => [{"id" => membership.id, **change}]}))

        expect(result).to be_success
        expect(ProviderSession.all).to contain_exactly(session)
      end
    end

    # Une seule transaction : la trace qui échoue rouvre les sessions avec le rattachement.
    it "keeps the sessions when the trace of the deactivation fails" do
      agent = habilitated_agent
      membership = agent.memberships.sole
      session = create(:provider_session, membership:)
      expect(Event).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { write(agent_update_form(agent, {"memberships" => [{"id" => membership.id, "active" => false}]})) }
        .to raise_error(ActiveRecord::RecordInvalid)

      expect(membership.reload.active).to be(true)
      expect(ProviderSession.all).to contain_exactly(session)
    end

    it "writes nothing and leaves no trace for a call without effect" do
      agent = habilitated_agent(civility: "ms")
      membership = agent.memberships.sole
      form = agent_update_form(agent, {"email" => "Alice.Martin@ville.fr", "civility" => "ms", "memberships" => [
        {"id" => membership.id, "role" => "member", "data_stream_codes" => ["CERTDC"], "siret" => "21750056000016"}
      ]})

      result = nil
      expect { result = write(form) }.not_to change { [written, agent.reload.updated_at, membership.reload.updated_at] }

      expect(result).to be_success
      expect(result.agent).to eq(agent)
    end

    it "moves an agent to another branch of the same SIRET by removing then creating in one call" do
      agent = habilitated_agent
      paris = agent.memberships.sole
      form = agent_update_form(agent, {"memberships" => [
        {"id" => paris.id, "_destroy" => true},
        {"siret" => "21750056000016", "insee_code" => "75101", "role" => "member", "data_stream_codes" => ["CERTDC"]}
      ]})

      result = write(form)

      expect(result).to be_success
      expect(result.agent.memberships.map(&:organization_link)).to contain_exactly(
        have_attributes(siret: "21750056000016", insee_code: "75101")
      )
      expect(Event.order(:created_at).pluck(:event_type)).to eq(%w[membership.deleted membership.created])
    end

    it "re-judges under lock and writes nothing when the membership it modifies was removed meanwhile" do
      agent = habilitated_agent
      lyon = attach_agent(agent, siret: "21690123100011", insee_code: "69123")
      form = agent_update_form(agent.reload, {"memberships" => [{"id" => lyon.id, "job_title" => "DGS"}]}).tap(&:validate)
      lyon.destroy!

      result = nil
      expect { result = write(form) }.not_to change { written }

      expect(result).to be_failure
      expect(result.form.error_details).to eq(memberships: {"0" => {id: ["ne désigne aucun rattachement de cet agent"]}})
    end

    it "refuses an address another agent took meanwhile, and writes nothing" do
      agent = habilitated_agent
      form = agent_update_form(agent, {"email" => "bob.durand@ville.fr", "memberships" => [
        {"id" => agent.memberships.sole.id, "job_title" => "DGS"}
      ]}).tap(&:validate)
      create(:agent, email: "bob.durand@ville.fr")

      result = nil
      expect { result = write(form) }.not_to change { [Membership.sole.job_title, Event.count] }

      expect(result).to be_failure
      expect(result.refusals).to eq([:email_taken])
    end

    # Un code renvoyé comme détenu, retiré par un autre appel depuis la validation, devient un ajout que
    # personne n'a confronté aux abonnements : la demande est refusée, à rejouer.
    it "refuses a code that became an addition meanwhile, and writes nothing" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      membership = attach_agent(agent, siret: "21750056000016", insee_code: "75056", codes: ["CERTDC", "DECES"])
      form = agent_update_form(agent.reload, {"memberships" => [
        {"id" => membership.id, "data_stream_codes" => ["CERTDC", "DECES"], "job_title" => "DGS"}
      ]}).tap(&:validate)
      DataStreamAccess.where(membership:, data_stream_code: "DECES").delete_all

      result = nil
      expect { result = write(form) }.not_to change { written }

      expect(result).to be_failure
      expect(result.refusals).to eq([[:changed_meanwhile, {on: result.form.requested_membership_at(0)}]])
      expect(membership.reload.job_title).to be_nil
    end

    # Sous le verrou de l'agent, aucun rattachement ne peut apparaître entre le rejugement et l'écriture :
    # une collision trahirait un invariant cassé, et doit remonter plutôt que passer pour une adresse prise.
    it "lets a membership collision raise, never answering that the address is taken" do
      agent = habilitated_agent
      form = agent_update_form(agent, {"email" => "a.martin@ville.fr", "memberships" => [
        {"siret" => "21130055300016", "insee_code" => "13055", "role" => "member", "data_stream_codes" => ["CERTDC"]}
      ]})
      collision = ActiveRecord::RecordNotUnique.new("index_memberships_on_agent_id_and_organization_link_id")
      expect_any_instance_of(Agent).to receive(:save!).and_raise(collision)

      expect { write(form) }.to raise_error(ActiveRecord::RecordNotUnique)
      expect(Agent.sole.email).to eq("alice.martin@ville.fr")
      expect(Event.count).to eq(0)
    end

    # Un autre agent a pris l'adresse sans avoir commité : seul l'index le voit.
    it "refuses an address the unique index finds taken" do
      agent = habilitated_agent
      form = agent_update_form(agent, {"email" => "bob.durand@ville.fr"})
      collision = ActiveRecord::RecordNotUnique.new("duplicate key value violates unique constraint \"index_agents_on_email\"")
      expect_any_instance_of(Agent).to receive(:save!).and_raise(collision)

      result = write(form)

      expect(result).to be_failure
      expect(result.refusals).to eq([:email_taken])
    end
  end
end
