# frozen_string_literal: true

require "rails_helper"

RSpec.describe Membership, type: :model do
  describe "associations" do
    subject { build(:membership) }

    it { is_expected.to belong_to(:agent) }
    it { is_expected.to belong_to(:organization_link) }
    it { is_expected.to have_many(:data_stream_accesses) }
  end

  describe "validations" do
    subject { build(:membership) }

    # ignoring_case_sensitivity : le matcher fabrique « une autre valeur » en permutant la
    # casse de l'UUID, que PostgreSQL renormalise — il conclurait à tort que la validation
    # est trop stricte.
    it {
      is_expected.to validate_uniqueness_of(:agent_id)
        .scoped_to(:organization_link_id)
        .ignoring_case_sensitivity
    }
  end

  describe "one membership per SIRET" do
    let(:agent) { create(:agent) }
    let(:link) { create(:organization_link, siret: "99999999900001", insee_code: "001") }

    # Le verrou fait attendre tout autre rattachement simultané du même agent jusqu'à la fin de la
    # transaction : la règle, qu'aucun index ne tient, le voit alors (course réelle : create_concurrency_spec).
    it "locks a known agent before judging a new membership" do
      known = Agent.find(agent.id)
      membership = build(:membership, agent: known, organization_link: link)
      expect(known).to receive(:lock!).ordered.and_call_original
      expect(membership).to receive(:one_membership_per_siret).ordered.and_call_original

      expect(membership.save).to be(true)
    end

    # Un agent né dans la transaction n'est visible d'aucune autre : rien à attendre. Relu par le verrou,
    # il perdrait `previously_new_record?`, par quoi l'appelant sait qu'il est né.
    it "does not lock a new agent, saved with the membership or just before it, nor the agent of a saved membership" do
      newcomer = build(:agent)
      just_saved = build(:membership, email: "nouvel.agent@ville.fr")
      saved = create(:membership, agent: agent, organization_link: link)
      expect(newcomer).not_to receive(:lock!)
      expect(just_saved.agent).not_to receive(:lock!)
      expect(saved.agent).not_to receive(:lock!)

      expect(build(:membership, agent: newcomer).save).to be(true)
      expect(just_saved.save_with_agent!).to be(true)
      expect(saved.update(job_title: "Juriste")).to be(true)
    end

    # `previously_new_record?` survit au commit : l'objet qui a créé l'agent dans une transaction antérieure,
    # réutilisé pour le rattacher, désigne un agent que les autres voient. Le verrou est dû.
    it "locks an agent created by an earlier transaction, through the very object that created it" do
      created = Agent.create!(email: "alice.martin@ville.fr")
      membership = build(:membership, agent: created, organization_link: link)
      expect(created).to receive(:lock!).ordered.and_call_original
      expect(membership).to receive(:one_membership_per_siret).ordered.and_call_original

      expect(membership.save).to be(true)
    end

    # Une suppression simultanée : l'enregistrement échoue, rien n'est écrit.
    it "fails on a known agent deleted before its lock, writing nothing" do
      known = Agent.find(agent.id)
      Agent.where(id: known.id).delete_all

      expect { build(:membership, agent: known, organization_link: link).save }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect(Membership.count).to eq(0)
    end

    # ProConnect n'atteste que le SIRET : deux rattachements le partageant seraient
    # indépartageables à la connexion.
    it "refuses a second membership whose link shares the SIRET of an existing one" do
      create(:membership, agent: agent, organization_link: link)

      twin_link = create(:organization_link, siret: "99999999900001", insee_code: "002")
      second = build(:membership, agent: agent, organization_link: twin_link)

      expect(second).not_to be_valid
      expect(second.errors[:organization_link])
        .to eq(["désigne un SIRET auquel l'agent est déjà rattaché"])
    end

    # Même organisation : c'est la règle d'unicité qui le dit, une fois — pas un second motif.
    it "reports an agent already attached to the organisation once, under its own rule" do
      create(:membership, agent: agent, organization_link: link)

      again = build(:membership, agent: agent, organization_link: link, data_stream_codes: ["CERTDC"])

      expect(again).not_to be_valid
      expect(again.errors.details).to eq(agent_id: [{error: :taken, value: agent.id}])
      expect(again.errors.full_messages).to eq(["Agent est déjà rattaché à cette organisation"])
    end

    it "does not count a membership against itself" do
      membership = create(:membership, agent: agent, organization_link: link)

      membership.job_title = "Cheffe de bureau"

      expect(membership).to be_valid
    end

    it "accepts two agents attached to the two organizations of a shared SIRET" do
      create(:membership, agent: agent, organization_link: link)

      twin_link = create(:organization_link, siret: "99999999900001", insee_code: "002")
      neighbour = build(:membership, agent: create(:agent), organization_link: twin_link, data_stream_codes: ["CERTDC"])

      expect(neighbour).to be_valid
    end

    it "accepts one agent attached to two distinct SIRET" do
      create(:membership, agent: agent, organization_link: link)

      elsewhere = build(:membership, agent: agent, data_stream_codes: ["CERTDC"],
        organization_link: create(:organization_link, siret: "99999999900002"))

      expect(elsewhere).to be_valid
    end
  end

  describe "role" do
    # Le moindre privilège est le défaut : un rôle non accordé n'est pas administrateur.
    it "makes a membership a plain member until told otherwise" do
      expect(create(:membership)).to be_member
      expect(create(:membership, :local_administrator)).to be_local_administrator
    end

    it "refuses a role outside the closed list" do
      expect(build(:membership, role: "national_administrator")).not_to be_valid
    end
  end

  describe "phone_number" do
    it "stores what an agent types in its international form" do
      expect(create(:membership, phone_number: "01 42 76 20 00").phone_number)
        .to eq("+33142762000")
      expect(create(:membership, phone_number: "0692 12 34 56").phone_number)
        .to eq("+262692123456")
    end

    # Rejeter plutôt qu'effacer : un numéro perdu en silence ne serait signalé à personne.
    it "rejects a number it could not bring to international form" do
      membership = build(:membership, phone_number: "12345")

      expect(membership).not_to be_valid
      expect(membership.errors[:phone_number]).to be_present
    end

    it "accepts having no phone number at all" do
      expect(build(:membership, phone_number: nil, data_stream_codes: ["CERTDC"])).to be_valid
      expect(build(:membership, phone_number: "", data_stream_codes: ["CERTDC"])).to be_valid
    end
  end

  describe "mobile_phone_number" do
    it "stores what an agent types in its international form" do
      expect(create(:membership, mobile_phone_number: "06 12 34 56 78").mobile_phone_number)
        .to eq("+33612345678")
      expect(create(:membership, mobile_phone_number: "0692 12 34 56").mobile_phone_number)
        .to eq("+262692123456")
    end

    it "accepts and rejects exactly what the landline does" do
      inputs = {
        "international form" => {input: "+33 6 12 34 56 78", invalid: false},
        "international prefix" => {input: "0033612345678", invalid: false},
        "dotted national form" => {input: "06.12.34.56.78", invalid: false},
        "too short" => {input: "12345", invalid: true},
        "truncated international form" => {input: "+33 (0)6 12", invalid: true},
        "letters" => {input: "abc", invalid: true}
      }

      inputs.each do |name, row|
        landline = build(:membership, phone_number: row[:input], data_stream_codes: ["CERTDC"])
        mobile = build(:membership, mobile_phone_number: row[:input], data_stream_codes: ["CERTDC"])

        expect(mobile.valid?).to eq(!row[:invalid]), "mobile diverges on #{name}"
        expect(landline.valid?).to eq(!row[:invalid]), "landline diverges on #{name}"
        expect(mobile.errors[:mobile_phone_number]).to eq(landline.errors[:phone_number])
      end
    end

    it "accepts having no mobile phone number at all" do
      expect(build(:membership, mobile_phone_number: nil, data_stream_codes: ["CERTDC"])).to be_valid
      expect(build(:membership, mobile_phone_number: "", data_stream_codes: ["CERTDC"])).to be_valid
    end
  end

  it "masks both phone numbers wherever the record is logged" do
    membership = build(:membership, phone_number: "01 42 76 20 00", mobile_phone_number: "06 12 34 56 78")

    expect(membership.inspect).to include("phone_number: [FILTERED]", "mobile_phone_number: [FILTERED]")
    expect(membership.inspect).not_to include("+33142762000", "+33612345678")
  end

  describe "job_title" do
    it "bounds the job title" do
      expect(build(:membership, job_title: "a" * 255, data_stream_codes: ["CERTDC"])).to be_valid
      expect(build(:membership, job_title: "a" * 256, data_stream_codes: ["CERTDC"])).not_to be_valid
    end
  end

  describe "labels" do
    it "names the attributes and each role in French" do
      expect(described_class.human_attribute_name(:role)).to eq("Rôle")
      expect(described_class.human_attribute_name(:job_title)).to eq("Fonction")
      expect(described_class.human_attribute_name(:phone_number)).to eq("Téléphone")
      expect(described_class.human_attribute_name(:mobile_phone_number))
        .to eq("Téléphone mobile")
      expect(described_class.human_attribute_name("roles.member")).to eq("Agent")
      expect(described_class.human_attribute_name("roles.local_administrator"))
        .to eq("Administrateur local")
    end
  end

  describe "#data_stream_codes" do
    it "lists the codes of the habilitated data streams" do
      membership = create(:membership, data_stream_codes: ["CERTDC", "AEC"])

      expect(membership.reload.data_stream_codes).to contain_exactly("CERTDC", "AEC")
    end

    it "is empty for a local administrator without habilitation" do
      expect(create(:membership, :local_administrator).data_stream_codes).to eq([])
    end
  end

  describe "#email=" do
    it "attaches the known agent of the address, whatever its case and surrounding spaces" do
      known = create(:agent, email: "alice.martin@ville.fr")

      membership = build(:membership, agent: nil, email: "  Alice.Martin@Ville.fr ")

      expect(membership.agent).to eq(known)
    end

    it "builds a new agent of an unknown address, normalised" do
      membership = build(:membership, agent: nil, email: " Alice.Martin@Ville.fr")

      expect(membership.agent).to have_attributes(new_record?: true, email: "alice.martin@ville.fr", first_name: nil)
    end
  end

  # Un rattachement enregistré ne change ni de personne ni d'organisation : on en retire un, on en crée un
  # autre.
  describe "agent and organisation of a saved membership" do
    it "refuses to change the agent, by address or by record, leaving it untouched" do
      membership = create(:membership)
      agent = membership.agent

      expect { membership.email = "alice.martin@ville.fr" }.to raise_error(ActiveRecord::ReadonlyAttributeError, /agent_id/)
      expect { membership.agent = create(:agent) }.to raise_error(ActiveRecord::ReadonlyAttributeError, /agent_id/)

      expect(membership.reload.agent).to eq(agent)
    end

    it "refuses to move it to another organisation, leaving it untouched" do
      membership = create(:membership)
      organization_link = membership.organization_link

      expect { membership.organization_link = create(:organization_link) }
        .to raise_error(ActiveRecord::ReadonlyAttributeError, /organization_link_id/)

      expect(membership.reload.organization_link).to eq(organization_link)
    end
  end

  describe "#email" do
    it "reads the address of the agent" do
      expect(build(:membership, agent: build(:agent, email: "alice.martin@ville.fr")).email).to eq("alice.martin@ville.fr")
    end

    it "is nil without an agent" do
      expect(build(:membership, agent: nil).email).to be_nil
    end
  end

  # Un agent est unique par son adresse : deux ajouts simultanés de la même nouvelle adresse rattachent le
  # même agent (course réelle sur deux connexions : create_concurrency_spec).
  describe "#save_with_agent!" do
    let(:link) { create(:organization_link) }

    def addition(email: "alice.martin@ville.fr") = link.memberships.build(email:, data_stream_codes: ["CERTDC"])

    # L'agent relu après la collision est né d'une autre transaction : il est verrouillé comme tout agent connu.
    def expect_reread_agent_locked
      allow(Agent).to receive(:find_by!).and_wrap_original do |original, *args, **options|
        original.call(*args, **options).tap { |found| expect(found).to receive(:lock!).and_call_original }
      end
    end

    it "saves a new agent with the membership, that tells it was born" do
      membership = addition

      expect(membership.save_with_agent!).to be(true)

      expect(membership).to have_attributes(persisted?: true, organization_link: link)
      expect(membership.agent).to have_attributes(persisted?: true, previously_new_record?: true, email: "alice.martin@ville.fr")
    end

    it "attaches a known agent, unchanged" do
      known = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia")
      membership = addition

      expect(membership.save_with_agent!).to be(true)

      expect(membership.agent).to have_attributes(id: known.id, first_name: "Alicia", previously_new_record?: false)
    end

    # Le premier ajout n'a pas commité : l'index unique arrête l'INSERT, dans un point de sauvegarde qui garde
    # la transaction englobante utilisable (celle du test en est une).
    it "attaches the agent created meanwhile, that the unique index reveals" do
      membership = addition
      newcomer = membership.agent
      concurrent = Agent.create!(email: "alice.martin@ville.fr", first_name: "Alicia")
      expect(newcomer).to receive(:save!).once.and_wrap_original { |original| original.call(validate: false) }
      expect_reread_agent_locked

      expect(membership.save_with_agent!).to be(true)

      expect(membership.agent).to have_attributes(id: concurrent.id, first_name: "Alicia", previously_new_record?: false)
      expect([Agent.count, Membership.count]).to eq([1, 1])
    end

    # Le premier ajout a commité avant la validation du second : c'est elle qui le voit.
    it "attaches the agent created meanwhile, that the address validation finds taken" do
      membership = addition
      concurrent = create(:agent, email: "alice.martin@ville.fr")
      expect_reread_agent_locked

      expect(membership.save_with_agent!).to be(true)

      expect(membership.agent).to eq(concurrent)
      expect(membership.agent).not_to be_previously_new_record
      expect([Agent.count, Membership.count]).to eq([1, 1])
    end

    it "raises as save! would on any other invalidity, writing nothing" do
      expect { addition(email: "alice").save_with_agent! }.to raise_error(ActiveRecord::RecordInvalid, /Email/)
      expect { link.memberships.build(email: "alice.martin@ville.fr").save_with_agent! }
        .to raise_error(ActiveRecord::RecordInvalid, /Habilitations/)

      expect([Agent.count, Membership.count]).to eq([0, 0])
    end
  end

  describe "habilitation of a member" do
    it "refuses to create a member without habilitation" do
      membership = build(:membership, role: "member", data_stream_codes: [])

      expect(membership).not_to be_valid
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :required_for_member}])
      expect(membership.errors.full_messages).to eq(["Habilitations doit compter au moins un flux pour un membre"])
    end

    it "creates a member habilitated on a data stream" do
      expect(build(:membership, role: "member", data_stream_codes: ["CERTDC"])).to be_valid
    end

    # Il voit tous les flux.
    it "creates a local administrator without habilitation" do
      expect(build(:membership, :local_administrator, data_stream_codes: [])).to be_valid
    end

    # Aucun chemin n'y mène : un membre dont la base a perdu les habilitations ne s'enregistre plus.
    it "refuses a saved member left without habilitation" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])
      DataStreamAccess.where(membership:).delete_all

      expect(membership.reload).not_to be_valid
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "lets a local administrator be made member once habilitated" do
      membership = create(:membership, :local_administrator)
      membership.data_stream_accesses.create!(data_stream_code: "CERTDC")

      expect(membership.update(role: "member")).to be(true)
    end
  end

  describe "#data_stream_codes=" do
    it "builds the accesses of the given codes, in order and once each" do
      membership = build(:membership)

      membership.data_stream_codes = ["CERTDC", "AEC", "", nil, "CERTDC", " AEC "]

      expect(membership.data_stream_accesses.map(&:data_stream_code)).to eq(["CERTDC", "AEC"])
      expect(membership.data_stream_accesses).to all(be_new_record)
    end

    it "saves the accesses with a new membership" do
      membership = build(:membership, data_stream_codes: ["CERTDC", "AEC"])

      expect { membership.save! }.to change(DataStreamAccess, :count).by(2)

      expect(membership.reload.data_stream_codes).to contain_exactly("CERTDC", "AEC")
    end

    # Rails détacherait aussitôt les anciennes habilitations, ce que la clé non nulle refuse.
    it "refuses to replace the accesses of a saved membership, leaving them untouched" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])

      expect { membership.data_stream_codes = ["AEC"] }
        .to raise_error(ArgumentError, "les habilitations d'un rattachement enregistré ne se remplacent pas ici")

      expect(membership.reload.data_stream_codes).to eq(["CERTDC"])
    end

    it "does not save a new membership with an invalid code" do
      membership = build(:membership, data_stream_codes: ["CERTDC", "pas un code"])

      expect { membership.save }.not_to change { [Membership.count, DataStreamAccess.count] }

      expect(membership.errors.details[:data_stream_accesses]).to eq([{error: :invalid}])
    end
  end
end
