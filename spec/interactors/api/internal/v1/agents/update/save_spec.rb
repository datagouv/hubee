# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update::Save do
  let(:api_client) { create(:oauth_application, name: "systeme-interne") }
  let!(:agent) { create(:agent, email: "alice.martin@ville.fr", civility: "ms") }
  # Le cas standard : un membre habilité sur un flux.
  let!(:membership) { attach(siret: "21750056000016", insee_code: "75056") }

  def attach(role: "member", codes: ["CERTDC"], **organization)
    create(:membership, agent:, role:, organization_link: create(:organization_link, **organization)).tap do |membership|
      codes.each { create(:data_stream_access, membership:, data_stream_code: it) }
    end
  end

  # Comme le controller : l'agent chargé avec ses rattachements, leur organisation et leurs flux.
  def validated_form(**attributes)
    loaded = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id)
    API::Internal::V1::AgentUpdateForm.new(agent: loaded, **attributes).tap(&:validate)
  end

  def creation(overrides = {})
    {"siret" => "21690123400019", "insee_code" => "69123", "role" => "member", "data_stream_codes" => ["DECES"]}.merge(overrides)
  end

  def save_form(form) = described_class.call(form:, api_client:, request_id: "req-1", declared_actor: "agent-42")

  def save(**attributes) = save_form(validated_form(**attributes))

  def actor = {"api_client" => "systeme-interne", "api_client_uid" => api_client.uid, "request_id" => "req-1", "declared_actor" => "agent-42"}

  def codes_of(membership) = DataStreamAccess.where(membership:).pluck(:data_stream_code)

  describe ".call" do
    it "writes the change and its trace in one transaction" do
      result = save(email: "alice.dupont@ville.fr", civility: "mr")

      expect(result).to be_success
      expect(agent.reload).to have_attributes(email: "alice.dupont@ville.fr", civility: "mr")
      expect(Event.sole).to have_attributes(
        event_type: "agent.updated",
        eventable: agent,
        metadata: {
          **actor,
          "email" => "alice.dupont@ville.fr",
          "changes" => {
            "email" => ["alice.martin@ville.fr", "alice.dupont@ville.fr"],
            "civility" => ["ms", "mr"]
          }
        }
      )
    end

    it "writes the identity, a removal, an update and a creation, each with its trace under the same request" do
      removed = attach(siret: "21130055300016", insee_code: "13055", codes: ["NAISSANCE", "AEC"])

      result = save(email: "alice.dupont@ville.fr", memberships: [
        {"id" => membership.id, "job_title" => "Officier", "data_stream_codes" => ["CERTDC", "AEC"]},
        {"id" => removed.id, "_destroy" => true},
        creation
      ])

      expect(result).to be_success
      expect(agent.reload.email).to eq("alice.dupont@ville.fr")
      expect(membership.reload.job_title).to eq("Officier")
      expect(codes_of(membership)).to contain_exactly("CERTDC", "AEC")
      expect(Membership.exists?(removed.id)).to be(false)
      created = agent.memberships.joins(:organization_link).find_by!(organization_links: {siret: "21690123400019", insee_code: "69123"})
      expect(created).to have_attributes(role: "member")
      expect(codes_of(created)).to eq(["DECES"])
      expect(Event.order(:created_at, :id).map { [it.event_type, it.eventable_id, it.metadata] }).to eq([
        [
          "agent.updated", agent.id,
          {**actor, "email" => "alice.dupont@ville.fr", "changes" => {"email" => ["alice.martin@ville.fr", "alice.dupont@ville.fr"]}}
        ],
        [
          "membership.deleted", removed.id,
          {
            **actor,
            "email" => "alice.dupont@ville.fr", "siret" => "21130055300016", "insee_code" => "13055",
            "role" => "member", "data_stream_codes" => ["AEC", "NAISSANCE"]
          }
        ],
        [
          "membership.updated", membership.id,
          {
            **actor,
            "email" => "alice.dupont@ville.fr", "siret" => "21750056000016", "insee_code" => "75056",
            "changes" => {"job_title" => [nil, "Officier"], "data_stream_codes" => [["CERTDC"], ["AEC", "CERTDC"]]}
          }
        ],
        [
          "membership.created", created.id,
          {
            **actor,
            "email" => "alice.dupont@ville.fr", "siret" => "21690123400019", "insee_code" => "69123",
            "role" => "member", "data_stream_codes" => ["DECES"]
          }
        ]
      ])
    end

    it "writes no agent trace when only the memberships change" do
      save(memberships: [{"id" => membership.id, "role" => "local_administrator"}])

      expect(Event.sole).to have_attributes(event_type: "membership.updated", metadata: hash_including("changes" => {"role" => ["member", "local_administrator"]}))
    end

    # Le lien d'organisation sert à d'autres agents : la création le reprend sans le doubler.
    it "attaches to an organisation link the V2 already knows" do
      link = create(:organization_link, siret: "21690123400019", insee_code: "69123")

      save(memberships: [creation])

      expect(agent.memberships.where(organization_link: link).count).to eq(1)
      expect(OrganizationLink.where(siret: "21690123400019").count).to eq(1)
    end

    # Le retrait libère l'organisation avant la création : changer de code guichet sous un même SIRET passe
    # en un seul appel, sans heurter la règle « un rattachement par SIRET ».
    it "removes before it creates" do
      result = save(memberships: [
        creation("siret" => "21750056000016", "insee_code" => "75100"),
        {"id" => membership.id, "_destroy" => true}
      ])

      expect(result).to be_success
      expect(agent.memberships.reload.map { it.organization_link.insee_code }).to eq(["75100"])
    end

    it "creates a local administrator with access to every data stream once confirmed" do
      save(memberships: [creation("role" => "local_administrator", "data_stream_codes" => [], "all_data_streams" => true)])

      created = agent.memberships.where.not(id: membership.id).sole
      expect(created).to have_attributes(role: "local_administrator")
      expect(codes_of(created)).to eq([])
    end

    # Le controller a lu l'agent ; un autre appel le modifie avant le verrou. L'avant et la trace sont ceux de
    # l'état verrouillé.
    it "computes the changes from the state read under the lock, not the one loaded before" do
      form = validated_form(civility: "ms", memberships: [{"id" => membership.id, "job_title" => "Officier"}])
      agent.update!(civility: "mr")
      membership.update!(job_title: "Agent")

      save_form(form)

      expect(agent.reload.civility).to eq("ms")
      expect(membership.reload.job_title).to eq("Officier")
      expect(Event.order(:created_at, :id).map { it.metadata["changes"] }).to eq([
        {"civility" => ["mr", "ms"]}, {"job_title" => ["Agent", "Officier"]}
      ])
    end

    # Point d'attention : la demande vise un rattachement qu'un autre appel retire entre le chargement et le
    # verrou. Rejugée sous le verrou, elle ne désigne plus rien.
    it "refuses, writing nothing, a request on a membership removed by a concurrent call before the lock" do
      other = attach(siret: "21130055300016", insee_code: "13055")
      form = validated_form(email: "alice.dupont@ville.fr", memberships: [{"id" => other.id, "job_title" => "Officier"}])
      expect(form.errors).to be_empty
      other.destroy!

      result = save_form(form)

      expect(result).to be_failure
      expect(form.error_details).to eq(memberships: {"0" => {id: ["ne désigne aucun rattachement de cet agent"]}})
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(Event.count).to eq(0)
    end

    # Sans code au début, l'administrateur local n'avait rien à confirmer ; un code accordé entre-temps
    # fait de la liste vide un accès à tous les flux, que la demande n'a pas confirmé.
    it "refuses, writing nothing, an unconfirmed empty list once a concurrent call has granted a code" do
      membership.update!(role: "local_administrator")
      DataStreamAccess.where(membership:).delete_all
      form = validated_form(email: "alice.dupont@ville.fr", memberships: [{"id" => membership.id, "data_stream_codes" => []}])
      expect(form.errors).to be_empty
      create(:data_stream_access, membership:, data_stream_code: "CERTDC")

      result = save_form(form)

      expect(result).to be_failure
      expect(form.membership_changes.element(0).errors.details).to eq(data_stream_codes: [{error: :grants_all_data_streams}])
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(codes_of(membership)).to eq(["CERTDC"])
      expect(Event.count).to eq(0)
    end

    it "writes nothing when a concurrent call has already made the change" do
      form = validated_form(civility: "mr", memberships: [{"id" => membership.id, "job_title" => "Officier"}])
      agent.update!(civility: "mr")
      membership.update!(job_title: "Officier")

      result = save_form(form)

      expect(result).to be_success
      expect(Event.count).to eq(0)
    end

    it "keeps a habilitation that stays in the list" do
      kept = membership.data_stream_accesses.sole

      save(memberships: [{"id" => membership.id, "data_stream_codes" => ["CERTDC", "DECES"]}])

      expect(membership.data_stream_accesses.pluck(:id, :data_stream_code)).to contain_exactly(
        [kept.id, "CERTDC"], [an_instance_of(String), "DECES"]
      )
    end

    it "traces the current address when only the civility changes" do
      save(civility: nil)

      expect(Event.sole.metadata).to include("email" => "alice.martin@ville.fr", "changes" => {"civility" => ["ms", nil]})
    end

    it "keeps the provider subject" do
      agent.update!(provider_sub: "sub-alice")

      save(email: "alice.dupont@ville.fr")

      expect(agent.reload.provider_sub).to eq("sub-alice")
    end

    it "writes nothing when nothing changes" do
      result = save(email: "Alice.Martin@Ville.fr", civility: "ms", memberships: [
        {"id" => membership.id, "role" => "member", "data_stream_codes" => ["CERTDC"], "siret" => "21750056000016"}
      ])

      expect(result).to be_success
      expect(Event.count).to eq(0)
    end

    it "writes nothing when a trace fails" do
      # La dernière trace échoue, après les écritures et la trace de l'identité. Comme Rails, l'erreur porte son
      # enregistrement : Save ne la prend pas pour un refus.
      expect(Event).to receive(:create!).twice.and_wrap_original do |original, **attributes|
        raise ActiveRecord::RecordInvalid.new(Event.new) if attributes[:event_type] == "membership.created"

        original.call(**attributes)
      end

      expect { save(email: "alice.dupont@ville.fr", memberships: [creation]) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(agent.memberships.count).to eq(1)
      expect(Event.count).to eq(0)
    end

    # La validation d'unicité d'Agent voit l'adresse avant l'index unique.
    it "refuses an email taken between the check and the write" do
      form = validated_form(email: "alice.dupont@ville.fr")
      create(:agent, email: "alice.dupont@ville.fr")

      result = save_form(form)

      expect(result).to be_failure
      expect(result.refusals).to eq([:email_taken])
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(Event.count).to eq(0)
    end

    it "refuses an email taken in a race on the unique index" do
      form = validated_form(email: "alice.dupont@ville.fr")
      expect(form.agent).to receive(:update!).and_raise(ActiveRecord::RecordNotUnique)

      result = save_form(form)

      expect(result).to be_failure
      expect(result.refusals).to eq([:email_taken])
      expect(Event.count).to eq(0)
    end

    # Point d'attention : sous le verrou de l'agent, aucun autre écrivain ne le rattache ; l'index unique reste
    # le filet d'un verrou disparu, et sa violation n'est pas une 500.
    it "refuses a creation that hits the unique index, at its position, writing nothing" do
      form = validated_form(email: "alice.dupont@ville.fr", memberships: [{"id" => membership.id, "job_title" => "Officier"}, creation])
      expect(Membership).to receive(:create!).and_raise(ActiveRecord::RecordNotUnique)

      result = save_form(form)

      expect(result).to be_failure
      expect(result.refusals).to eq([[:already_in_list, {membership: 1}]])
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(membership.reload.job_title).to be_nil
      expect(Event.count).to eq(0)
    end

    it "refuses a creation the membership validation finds already attached, at its position" do
      form = validated_form(memberships: [creation])
      taken = Membership.new.tap { it.errors.add(:organization_link, :siret_already_attached) }
      expect(Membership).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(taken))

      result = save_form(form)

      expect(result).to be_failure
      expect(result.refusals).to eq([[:already_in_list, {membership: 0}]])
      expect(Event.count).to eq(0)
    end

    it "lets any other invalid creation through as an error" do
      form = validated_form(memberships: [creation])
      expect(Membership).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(Membership.new))

      expect { save_form(form) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(agent.memberships.count).to eq(1)
    end
  end
end
