# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::MembershipEntryForm do
  # Le cas standard : un membre habilité sur un flux.
  def habilitated_member(role: "member", codes: ["CERTDC"], **attributes)
    link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
    membership = create(:membership, role:, organization_link: link, **attributes)
    codes.each { membership.data_stream_accesses.create!(data_stream_code: it) }
    membership.reload
  end

  def creation(**attributes)
    {"siret" => "21750056000016", "insee_code" => "75056", "role" => "member", "data_stream_codes" => ["CERTDC"],
     **attributes}
  end

  def entry(attributes, membership: nil) = described_class.new(attributes:, membership:)

  def errors_of(entry)
    entry.validate
    entry.errors.details
  end

  describe "#valid?" do
    it "accepts the creation of a member habilitated on a data stream" do
      expect(entry(creation)).to be_valid
    end

    it "requires the organisation, the role and the codes of a creation" do
      expect(errors_of(entry({}))).to eq(
        siret: [{error: :blank}], insee_code: [{error: :blank}], role: [{error: :blank}],
        data_stream_codes: [{error: :missing}]
      )
    end

    it "refuses a malformed SIRET for a creation" do
      expect(errors_of(entry(creation("siret" => "123")))).to eq(siret: [{error: :invalid, value: "123"}])
    end

    it "accepts a partial modification of a membership" do
      membership = habilitated_member

      expect(entry({"id" => membership.id, "data_stream_codes" => ["CERTDC", "DECES"]}, membership:)).to be_valid
    end

    it "admits the organisation of a modified membership when it is unchanged, and refuses another" do
      membership = habilitated_member

      same = entry({"id" => membership.id, "siret" => "21750056000016", "insee_code" => "75056"}, membership:)
      other = entry({"id" => membership.id, "siret" => "21130055300016", "insee_code" => "13055"}, membership:)

      expect(same).to be_valid
      expect(errors_of(other)).to eq(siret: [{error: :immutable}], insee_code: [{error: :immutable}])
    end

    it "refuses an id that designates no membership of the agent" do
      expect(errors_of(entry({"id" => "0190a0a0-0000-7000-8000-000000000000"}))).to eq(id: [{error: :unknown}])
    end

    it "accepts a removal, whatever else it carries" do
      membership = habilitated_member

      expect(entry({"id" => membership.id, "_destroy" => true, "role" => "chef"}, membership:)).to be_valid
    end

    it "refuses a removal that designates no membership" do
      expect(errors_of(entry({"_destroy" => true}))).to eq(id: [{error: :blank}])
    end

    # Un `id` nul ne désigne rien : ni une création implicite, ni un retrait à ignorer.
    it "refuses a null id, for a removal as for any other element" do
      expect(errors_of(entry({"id" => nil, "_destroy" => true}))).to eq(id: [{error: :blank}])
      expect(errors_of(entry(creation("id" => nil)))).to eq(id: [{error: :blank}])
    end

    it "refuses a removal of a membership the agent does not have" do
      expect(errors_of(entry({"id" => "0190a0a0-0000-7000-8000-000000000000", "_destroy" => true})))
        .to eq(id: [{error: :unknown}])
    end

    it "refuses a _destroy that is not a JSON boolean" do
      membership = habilitated_member

      expect(errors_of(entry({"id" => membership.id, "_destroy" => "true"}, membership:)))
        .to eq(_destroy: [{error: :inclusion, value: "true"}])
    end

    it "refuses a value that is not a string, without converting it" do
      membership = habilitated_member

      modification = entry({"id" => membership.id, "role" => 1, "job_title" => {}, "phone_number" => 2}, membership:)

      expect(errors_of(modification)).to eq(
        role: [{error: :not_a_string}], job_title: [{error: :not_a_string}], phone_number: [{error: :not_a_string}]
      )
    end

    it "refuses an id that is not a string" do
      expect(errors_of(entry({"id" => 42}))).to eq(id: [{error: :not_a_string}])
    end

    it "refuses a role other than member and local administrator" do
      expect(errors_of(entry(creation("role" => "admin")))).to eq(role: [{error: :inclusion, value: "admin"}])
    end

    {
      "a list that is not one" => {codes: "CERTDC", details: [{error: :not_a_list}]},
      "a list holding something else than strings" => {codes: [nil], details: [{error: :not_a_list}]},
      "a malformed code" => {codes: ["AVEC ESPACE"], details: [{error: :invalid_code, code: "AVEC ESPACE"}]},
      "too many codes" => {codes: Array.new(101) { "CODE#{it}" }, details: [{error: :too_many, count: 100}]}
    }.each do |case_name, data|
      it "refuses #{case_name}" do
        expect(errors_of(entry(creation("data_stream_codes" => data[:codes])))).to eq(data_stream_codes: data[:details])
      end
    end

    it "refuses a member left without any code" do
      membership = habilitated_member

      expect(errors_of(entry({"id" => membership.id, "data_stream_codes" => []}, membership:)))
        .to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "refuses an unrestricted local administrator made member without giving codes" do
      membership = habilitated_member(role: "local_administrator", codes: [])

      expect(errors_of(entry({"id" => membership.id, "role" => "member"}, membership:)))
        .to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "requires all_data_streams to make a membership a local administrator with access to every data stream" do
      membership = habilitated_member
      promotion = {"id" => membership.id, "role" => "local_administrator", "data_stream_codes" => []}

      expect(errors_of(entry(promotion, membership:))).to eq(all_data_streams: [{error: :required}])
      expect(entry(promotion.merge("all_data_streams" => true), membership:)).to be_valid
    end

    it "requires all_data_streams to create a local administrator with access to every data stream" do
      unrestricted = creation("role" => "local_administrator", "data_stream_codes" => [])

      expect(errors_of(entry(unrestricted))).to eq(all_data_streams: [{error: :required}])
      expect(entry(unrestricted.merge("all_data_streams" => true))).to be_valid
    end

    it "does not require all_data_streams from a local administrator who already has every data stream" do
      membership = habilitated_member(role: "local_administrator", codes: [])

      expect(entry({"id" => membership.id, "data_stream_codes" => [], "job_title" => "DGS"}, membership:)).to be_valid
    end

    it "refuses all_data_streams on a membership that does not end with every data stream" do
      membership = habilitated_member

      expect(errors_of(entry({"id" => membership.id, "all_data_streams" => true}, membership:)))
        .to eq(all_data_streams: [{error: :inconsistent}])
    end

    it "refuses an all_data_streams that is not a JSON boolean" do
      expect(errors_of(entry(creation("all_data_streams" => "yes"))))
        .to eq(all_data_streams: [{error: :inclusion, value: "yes"}])
    end

    it "refuses a job title too long and a phone number it cannot put in shape" do
      expect(errors_of(entry(creation("job_title" => "a" * 256, "mobile_phone_number" => "abc")))).to eq(
        job_title: [{error: :too_long, count: 255}], mobile_phone_number: [{error: :invalid, value: "abc"}]
      )
    end

    it "refuses an element that is not an object" do
      expect(errors_of(entry("x"))).to eq(base: [{error: :not_an_object}])
    end
  end

  describe "#errors" do
    it "words the reasons on keys that are not attributes of a membership" do
      membership = habilitated_member

      submitted = entry({"id" => membership.id, "_destroy" => 1}, membership:).tap(&:validate)
      unrestricted = entry(creation("role" => "local_administrator", "data_stream_codes" => [])).tap(&:validate)

      expect(submitted.errors.to_hash).to eq(_destroy: ["doit être le booléen JSON true ou false"])
      restricted = entry({"id" => membership.id, "all_data_streams" => true}, membership:).tap(&:validate)
      expect(unrestricted.errors.to_hash).to eq(all_data_streams: [
        "doit être confirmé pour donner à cet administrateur local l'accès à tous les flux de l'organisation"
      ])
      expect(restricted.errors.to_hash).to eq(all_data_streams: ["ne s'applique qu'à un administrateur local sans flux sélectionné"])
    end
  end

  describe "#final_state" do
    it "applies the keys given to the membership, keeping the others" do
      membership = habilitated_member(job_title: "Officier d'état civil")

      modification = entry(
        {"id" => membership.id, "role" => "local_administrator", "phone_number" => "01 23 45 67 89"}, membership:
      )

      expect(modification.final_state).to eq(
        role: "local_administrator", data_stream_codes: ["CERTDC"], job_title: "Officier d'état civil",
        phone_number: "+33123456789", mobile_phone_number: nil
      )
    end

    it "clears a field given as null or empty" do
      membership = habilitated_member(job_title: "Officier d'état civil", phone_number: "+33123456789")

      modification = entry({"id" => membership.id, "job_title" => "", "phone_number" => nil}, membership:)

      expect(modification.final_state).to eq(
        role: "member", data_stream_codes: ["CERTDC"], job_title: nil, phone_number: nil, mobile_phone_number: nil
      )
    end
  end

  describe "#changes" do
    it "gives each changed field, before and after" do
      membership = habilitated_member

      modification = entry({"id" => membership.id, "data_stream_codes" => ["DECES", "CERTDC"], "role" => "member"}, membership:)

      expect(modification.changes).to eq(data_stream_codes: [["CERTDC"], ["CERTDC", "DECES"]])
    end

    it "is empty for a membership sent back unchanged" do
      membership = habilitated_member(codes: ["DECES", "CERTDC"])

      unchanged = entry(
        {"id" => membership.id, "role" => "member", "data_stream_codes" => ["CERTDC", "DECES"], "job_title" => ""},
        membership:
      )

      expect(unchanged.changes).to eq({})
    end
  end

  describe "#data_stream_codes_to_verify" do
    it "gives every code of a creation" do
      expect(entry(creation("data_stream_codes" => ["CERTDC", "DECES"])).data_stream_codes_to_verify)
        .to eq(["CERTDC", "DECES"])
    end

    it "gives only the codes a modification adds" do
      membership = habilitated_member

      modification = entry({"id" => membership.id, "data_stream_codes" => ["CERTDC", "DECES"]}, membership:)

      expect(modification.data_stream_codes_to_verify).to eq(["DECES"])
    end

    it "gives nothing for a removal" do
      membership = habilitated_member

      expect(entry({"id" => membership.id, "_destroy" => true}, membership:).data_stream_codes_to_verify).to eq([])
    end
  end
end
