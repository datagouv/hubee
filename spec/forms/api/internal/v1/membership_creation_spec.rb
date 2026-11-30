# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::MembershipCreation do
  # La création standard : un membre habilité sur un flux.
  def creation(**attributes)
    described_class.new(siret: "21750056000016", insee_code: "75056", role: "member", data_stream_codes: ["CERTDC"], **attributes)
  end

  def errors_of(form)
    form.validate
    form.errors.details
  end

  describe "#valid?" do
    it "accepts a member habilitated on a data stream" do
      expect(creation).to be_valid
    end

    it "accepts the optional fields" do
      expect(creation(job_title: "Officier d'état civil", phone_number: "01 23 45 67 89", mobile_phone_number: "+33612345678")).to be_valid
    end

    it "ignores a key outside the contract" do
      expect(creation(first_name: "Alice", membership: {"id" => "x"})).to be_valid
    end

    it "requires the organization, the role and the data stream codes" do
      expect(errors_of(described_class.new)).to eq(
        siret: [{error: :blank}],
        insee_code: [{error: :blank}],
        role: [{error: :blank}],
        data_stream_codes: [{error: :missing}]
      )
    end

    it "refuses a SIRET that is not 14 digits" do
      expect(errors_of(creation(siret: "2175005600001"))).to eq(siret: [{error: :invalid, value: "2175005600001"}])
    end

    it "refuses a role outside the closed list" do
      expect(errors_of(creation(role: "x"))).to eq(role: [{error: :inclusion, value: "x"}])
    end

    it "refuses a null list of codes" do
      expect(errors_of(creation(data_stream_codes: nil))).to eq(data_stream_codes: [{error: :not_a_list}])
    end

    it "refuses a member with an empty list" do
      expect(errors_of(creation(data_stream_codes: []))).to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "accepts a local administrator habilitated on a data stream" do
      expect(creation(role: "local_administrator")).to be_valid
    end

    # Il n'y a pas d'état actuel qui vaudrait déjà confirmation : la création doit confirmer.
    it "refuses a local administrator with an empty list without the flag" do
      expect(errors_of(creation(role: "local_administrator", data_stream_codes: [])))
        .to eq(data_stream_codes: [{error: :grants_all_data_streams}])
    end

    it "accepts a local administrator with an empty list and the flag" do
      expect(creation(role: "local_administrator", data_stream_codes: [], all_data_streams: true)).to be_valid
    end

    it "refuses the flag on a member" do
      expect(errors_of(creation(all_data_streams: true))).to eq(all_data_streams: [{error: :requires_empty_list}])
    end

    it "refuses a job title and phones that are malformed" do
      expect(errors_of(creation(job_title: ["Officier"], phone_number: "123"))).to eq(
        job_title: [{error: :invalid}],
        phone_number: [{error: :invalid, value: "123"}]
      )
    end

    it "accepts the _destroy flag at false" do
      expect(creation(_destroy: false)).to be_valid
    end

    it "refuses a removal, which designates nothing without id" do
      expect(errors_of(creation(_destroy: true))).to eq(_destroy: [{error: :requires_existing}])
    end

    it "refuses a _destroy flag that is not a JSON boolean" do
      expect(errors_of(creation(_destroy: "true"))).to eq(_destroy: [{error: :inclusion, value: "true"}])
    end
  end

  describe "#organization_key" do
    it "gives the received organization" do
      expect(creation.organization_key).to eq(["21750056000016", "75056"])
    end
  end

  describe "#data_stream_codes_to_verify" do
    it "gives every received code of a validated creation" do
      expect(creation(data_stream_codes: ["CERTDC", "DECES"]).tap(&:validate).data_stream_codes_to_verify).to eq(["CERTDC", "DECES"])
    end

    it "is empty when the list is missing or has a reason" do
      expect([
        described_class.new(siret: "21750056000016").tap(&:validate).data_stream_codes_to_verify,
        creation(data_stream_codes: ["CERT DC"]).tap(&:validate).data_stream_codes_to_verify
      ]).to all(eq([]))
    end
  end

  describe "#errors" do
    it "words the reasons of a creation" do
      missing = described_class.new.tap(&:validate)
      malformed = creation(siret: "123", data_stream_codes: []).tap(&:validate)

      expect(missing.errors.to_hash).to eq(
        siret: ["doit être rempli(e)"],
        insee_code: ["doit être rempli(e)"],
        role: ["doit être rempli(e)"],
        data_stream_codes: ["doit être fournie : une liste de codes, vide pour un administrateur local qui a accès à tous les flux"]
      )
      expect(malformed.errors.to_hash).to eq(
        siret: ["doit comporter 14 chiffres"],
        data_stream_codes: ["doit compter au moins un code pour un membre"]
      )
    end

    it "words the confirmation of the access to every data stream and the misuse of the flag" do
      unconfirmed = creation(role: "local_administrator", data_stream_codes: []).tap(&:validate)
      misused = creation(all_data_streams: true).tap(&:validate)
      malformed = creation(all_data_streams: "true").tap(&:validate)

      expect(unconfirmed.errors.to_hash).to eq(
        data_stream_codes: ["donnerait accès à tous les flux de l'organisation : envoyez all_data_streams à true pour le confirmer"]
      )
      expect(misused.errors.to_hash).to eq(all_data_streams: ["ne s'emploie qu'avec une liste vide pour un administrateur local"])
      expect(malformed.errors.to_hash).to eq(all_data_streams: ["doit être le booléen JSON true ou false"])
    end

    it "words the refusals of the _destroy flag" do
      malformed = creation(_destroy: 1).tap(&:validate)
      removal = creation(_destroy: true).tap(&:validate)

      expect(malformed.errors.to_hash).to eq(_destroy: ["doit être le booléen JSON true ou false"])
      expect(removal.errors.to_hash).to eq(_destroy: ["ne s'emploie qu'avec l'id d'un rattachement à retirer"])
    end

    # Les motifs que la liste, le référentiel et l'écriture rangent sur l'élément.
    it "words the reasons given to the element after its validation" do
      form = creation.tap(&:validate)
      form.errors.add(:siret, :unknown_organization)
      form.errors.add(:siret, :already_in_list)
      form.errors.add(:insee_code, :siret_already_attached)
      form.errors.add(:data_stream_codes, :unknown_data_stream, code: "CERTDC")

      expect(form.errors.to_hash).to eq(
        siret: ["ne désigne, avec ce code INSEE, aucune organisation du référentiel", "déjà présent dans la liste"],
        insee_code: ["diffère de celui d'un autre rattachement de la liste au même SIRET"],
        data_stream_codes: ["contient un code de flux inconnu du référentiel : « CERTDC »"]
      )
    end
  end
end
