# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::MembershipUpdate do
  # Le cas standard : un membre habilité sur un flux.
  let(:membership) { attach(role: "member", codes: ["CERTDC"]) }

  def attach(role:, codes:)
    create(:membership, role:).tap do |membership|
      codes.each { create(:data_stream_access, membership:, data_stream_code: it) }
    end
  end

  def errors_of(form)
    form.validate
    form.errors.details
  end

  describe "#valid?" do
    it "accepts an update without any key" do
      expect(described_class.new(membership)).to be_valid
    end

    it "accepts every field well formed" do
      form = described_class.new(
        membership, role: "local_administrator", job_title: "Officier d'état civil",
        phone_number: "01 23 45 67 89", mobile_phone_number: "+33612345678", data_stream_codes: ["DECES"]
      )

      expect(form).to be_valid
    end

    it "accepts the erasure of the job title and the phones" do
      expect(described_class.new(membership, job_title: nil, phone_number: nil, mobile_phone_number: "")).to be_valid
    end

    it "ignores a key outside the contract" do
      expect(described_class.new(membership, id: membership.id, membership: {"id" => "x"}, first_name: "Alice")).to be_valid
    end

    it "accepts the _destroy flag at false" do
      expect(described_class.new(membership, _destroy: false)).to be_valid
    end

    ["true", 1, nil, [true], {"value" => true}].each do |flag|
      it "refuses a _destroy flag that is not a JSON boolean (#{flag.inspect})" do
        expect(errors_of(described_class.new(membership, _destroy: flag))).to eq(_destroy: [{error: :inclusion, value: flag}])
      end
    end

    it "refuses a role that is blank" do
      expect(errors_of(described_class.new(membership, role: nil))).to eq(role: [{error: :blank}])
    end

    # Une liste dont chaque élément est dans l'ensemble passerait un contrôle d'inclusion.
    it "refuses a role that is a list" do
      expect(errors_of(described_class.new(membership, role: ["member"]))).to eq(role: [{error: :inclusion, value: '["member"]'}])
    end

    it "refuses a job title longer than 255 characters" do
      expect(errors_of(described_class.new(membership, job_title: "a" * 256))).to eq(job_title: [{error: :too_long, count: 255}])
    end

    [["Officier d'état civil"], {"title" => "Officier"}, 5, true].each do |job_title|
      it "refuses a job title that is not text (#{job_title.inspect})" do
        expect(errors_of(described_class.new(membership, job_title:))).to eq(job_title: [{error: :invalid}])
      end
    end

    it "refuses phones that are not E.164 once normalized" do
      expect(errors_of(described_class.new(membership, phone_number: "123", mobile_phone_number: ["+33612345678"]))).to eq(
        phone_number: [{error: :invalid, value: "123"}],
        mobile_phone_number: [{error: :invalid, value: '["+33612345678"]'}]
      )
    end

    it "has no reason on data_stream_codes when they are not received" do
      expect(errors_of(described_class.new(membership, role: "member"))).to eq({})
    end

    it "refuses a malformed list of codes" do
      expect([
        errors_of(described_class.new(membership, data_stream_codes: [nil])),
        errors_of(described_class.new(membership, data_stream_codes: "CERTDC")),
        errors_of(described_class.new(membership, data_stream_codes: Array.new(101) { "FLUX-#{it}" })),
        errors_of(described_class.new(membership, data_stream_codes: ["CERT DC"]))
      ]).to eq([
        {data_stream_codes: [{error: :not_a_list}]},
        {data_stream_codes: [{error: :not_a_list}]},
        {data_stream_codes: [{error: :too_many, count: 100}]},
        {data_stream_codes: [{error: :invalid_code, code: "CERT DC"}]}
      ])
    end

    # Le relais d'un élément tel que lu, organisation comprise, ne doit pas échouer.
    it "accepts the siret and the insee code of the membership" do
      link = membership.organization_link

      expect(described_class.new(membership, siret: link.siret, insee_code: link.insee_code)).to be_valid
    end

    # Changer d'organisation, c'est retirer le rattachement et en créer un : la demande n'est pas ignorée.
    it "refuses a siret or an insee code that differ from those of the membership" do
      expect(errors_of(described_class.new(membership, siret: "21750056000016", insee_code: nil)))
        .to eq(siret: [{error: :immutable}], insee_code: [{error: :immutable}])
    end

    context "with the rule of at least one code for a member, on the resulting state" do
      it "refuses to empty the list of a member" do
        expect(errors_of(described_class.new(membership, data_stream_codes: []))).to eq(data_stream_codes: [{error: :required_for_member}])
      end

      it "refuses to turn a local administrator without code into a member" do
        administrator = attach(role: "local_administrator", codes: [])

        expect(errors_of(described_class.new(administrator, role: "member"))).to eq(data_stream_codes: [{error: :required_for_member}])
      end

      it "accepts to turn a local administrator without code into a member with a code" do
        administrator = attach(role: "local_administrator", codes: [])

        expect(described_class.new(administrator, role: "member", data_stream_codes: ["CERTDC"])).to be_valid
      end

      # Le motif de forme suffit : une liste mal formée n'est pas jugée vide.
      it "gives only the shape reason for a malformed list on a member" do
        expect(errors_of(described_class.new(membership, data_stream_codes: nil))).to eq(data_stream_codes: [{error: :not_a_list}])
      end

      # Un rôle reçu invalide ne laisse pas d'état résultant à juger.
      it "gives only the role reason for an invalid role" do
        administrator = attach(role: "local_administrator", codes: [])

        expect(errors_of(described_class.new(administrator, role: "x"))).to eq(role: [{error: :inclusion, value: "x"}])
      end
    end

    # Décocher le dernier flux d'un administrateur local lui ouvrirait tous les flux : l'état résultant
    # « administrateur local sans code » doit être confirmé, sauf s'il est déjà l'état actuel.
    context "with the confirmation of the access to every data stream" do
      it "refuses to empty the list of a local administrator without the flag" do
        administrator = attach(role: "local_administrator", codes: ["CERTDC"])

        expect(errors_of(described_class.new(administrator, data_stream_codes: [])))
          .to eq(data_stream_codes: [{error: :grants_all_data_streams}])
      end

      it "refuses to promote a member to local administrator with an empty list without the flag" do
        expect(errors_of(described_class.new(membership, role: "local_administrator", data_stream_codes: [])))
          .to eq(data_stream_codes: [{error: :grants_all_data_streams}])
      end

      it "accepts to promote a member to local administrator with an empty list and the flag" do
        expect(described_class.new(membership, role: "local_administrator", data_stream_codes: [], all_data_streams: true)).to be_valid
      end

      it "accepts an update that keeps a local administrator without code, without the flag" do
        administrator = attach(role: "local_administrator", codes: [])

        expect(described_class.new(administrator, job_title: "Officier", data_stream_codes: [])).to be_valid
      end

      # Un rejeu de la demande confirmée ne doit pas échouer une fois l'état atteint.
      it "accepts the flag again on a local administrator already without code" do
        administrator = attach(role: "local_administrator", codes: [])

        expect(described_class.new(administrator, data_stream_codes: [], all_data_streams: true)).to be_valid
      end

      ["true", 1, nil, [true]].each do |flag|
        it "refuses a flag that is not a JSON boolean (#{flag.inspect})" do
          administrator = attach(role: "local_administrator", codes: ["CERTDC"])

          expect(errors_of(described_class.new(administrator, data_stream_codes: [], all_data_streams: flag)))
            .to eq(all_data_streams: [{error: :inclusion, value: flag}])
        end
      end

      it "refuses the flag on a resulting member" do
        expect(errors_of(described_class.new(membership, data_stream_codes: ["DECES"], all_data_streams: true)))
          .to eq(all_data_streams: [{error: :requires_empty_list}])
      end
    end
  end

  describe "#resulting_role and #resulting_data_stream_codes" do
    it "gives the received values over those of the membership" do
      form = described_class.new(membership, role: "local_administrator", data_stream_codes: ["DECES"])

      expect([form.resulting_role, form.resulting_data_stream_codes]).to eq(["local_administrator", ["DECES"]])
    end

    it "keeps those of the membership when they are not received" do
      administrator = attach(role: "local_administrator", codes: ["CERTDC"])
      form = described_class.new(administrator, job_title: "Officier")

      expect([form.resulting_role, form.resulting_data_stream_codes]).to eq(["local_administrator", ["CERTDC"]])
    end
  end

  describe "#organization_key" do
    it "gives the organization of the membership, whatever is received" do
      link = membership.organization_link

      expect(described_class.new(membership, siret: "21750056000016").organization_key).to eq([link.siret, link.insee_code])
    end
  end

  describe "#data_stream_codes_to_verify" do
    # Les codes déjà accordés ne sont pas revérifiés.
    it "gives the received codes the membership does not already hold" do
      form = described_class.new(membership, data_stream_codes: ["CERTDC", "NOUVEAU"]).tap(&:validate)

      expect(form.data_stream_codes_to_verify).to eq(["NOUVEAU"])
    end

    it "is empty without codes, and for codes that have a reason" do
      expect([
        described_class.new(membership, role: "local_administrator").tap(&:validate).data_stream_codes_to_verify,
        described_class.new(membership, data_stream_codes: ["NOUVEAU", "PAS UN CODE"]).tap(&:validate).data_stream_codes_to_verify
      ]).to all(eq([]))
    end
  end

  describe "#changes" do
    it "is empty for an update without any key" do
      expect(described_class.new(membership).changes).to eq({})
    end

    it "compares the codes as sets and gives them sorted" do
      form = described_class.new(membership, data_stream_codes: ["NOUVEAU", "CERTDC"])

      expect(form.changes).to eq(data_stream_codes: [["CERTDC"], ["CERTDC", "NOUVEAU"]])
    end

    it "sees no change for the same codes in another order, with a duplicate" do
      habilitated = attach(role: "member", codes: ["DECES", "CERTDC"])

      expect(described_class.new(habilitated, data_stream_codes: ["CERTDC", "DECES", "CERTDC"]).changes).to eq({})
    end

    # Le drapeau et l'organisation, admise égale, ne sont pas des changements.
    it "gives the before and after of each received field that differs" do
      membership.update!(job_title: "Agent", phone_number: "+33123456789")
      form = described_class.new(
        membership, role: "local_administrator", job_title: "Officier", phone_number: "01 23 45 67 89",
        mobile_phone_number: "06 12 34 56 78", data_stream_codes: [], all_data_streams: true,
        siret: membership.organization_link.siret
      )

      expect(form.changes).to eq(
        role: ["member", "local_administrator"],
        job_title: ["Agent", "Officier"],
        mobile_phone_number: [nil, "+33612345678"],
        data_stream_codes: [["CERTDC"], []]
      )
    end

    it "reads a blank job title and a null as erasures" do
      membership.update!(job_title: "Agent", mobile_phone_number: "+33612345678")

      expect(described_class.new(membership, job_title: "", mobile_phone_number: nil).changes)
        .to eq(job_title: ["Agent", nil], mobile_phone_number: ["+33612345678", nil])
    end
  end

  describe "#valid_on?" do
    it "is true for a field without reason and false for one with" do
      form = described_class.new(membership, role: "x").tap(&:validate)

      expect([form.valid_on?(:data_stream_codes), form.valid_on?(:role)]).to eq([true, false])
    end
  end

  describe "#errors" do
    it "words the reasons by field" do
      form = described_class.new(membership, role: "", data_stream_codes: [nil]).tap(&:validate)

      expect(form.errors.to_hash).to eq(role: ["doit être rempli(e)"], data_stream_codes: ["doit être une liste de codes"])
    end

    it "words the refusal of a change of organization" do
      form = described_class.new(membership, siret: "21750056000016", insee_code: "75056").tap(&:validate)
      message = "ne se modifie pas : retirez le rattachement par _destroy et ajoutez-en un nouveau dans la même liste"

      expect(form.errors.to_hash).to eq(siret: [message], insee_code: [message])
    end

    it "words the confirmation of the access to every data stream, the flags and an unknown added code" do
      unconfirmed = described_class.new(membership, role: "local_administrator", data_stream_codes: []).tap(&:validate)
      malformed = described_class.new(membership, _destroy: "true", all_data_streams: "true").tap(&:validate)
      refused = described_class.new(membership, data_stream_codes: ["NOUVEAU"]).tap(&:validate)
      refused.errors.add(:data_stream_codes, :unknown_data_stream, code: "NOUVEAU")

      expect(unconfirmed.errors.to_hash).to eq(
        data_stream_codes: ["donnerait accès à tous les flux de l'organisation : envoyez all_data_streams à true pour le confirmer"]
      )
      expect(malformed.errors.to_hash).to eq(
        _destroy: ["doit être le booléen JSON true ou false"], all_data_streams: ["doit être le booléen JSON true ou false"]
      )
      expect(refused.errors.to_hash).to eq(data_stream_codes: ["contient un code de flux inconnu du référentiel : « NOUVEAU »"])
    end
  end
end
