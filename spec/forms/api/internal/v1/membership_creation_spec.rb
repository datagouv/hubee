# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::MembershipCreation do
  # Le cas standard : un membre habilité sur un flux.
  def creation(**attributes)
    described_class.new(
      {"siret" => "21750056000016", "insee_code" => "75056", "role" => "member", "data_stream_codes" => ["CERTDC"],
       **attributes}
    )
  end

  def errors_of(element)
    element.validate
    element.errors.details
  end

  describe "#valid?" do
    it "accepts the creation of a member habilitated on a data stream" do
      expect(creation).to be_valid
    end

    it "requires the organisation, the role and the codes" do
      expect(errors_of(described_class.new({}))).to eq(
        siret: [{error: :blank}], insee_code: [{error: :blank}], role: [{error: :blank}],
        data_stream_codes: [{error: :missing}]
      )
    end

    it "refuses a malformed SIRET" do
      expect(errors_of(creation("siret" => "123"))).to eq(siret: [{error: :invalid, value: "123"}])
    end

    it "refuses a value that is not a string, without converting it" do
      expect(errors_of(creation("siret" => 21750056000016, "job_title" => {}, "phone_number" => 2))).to eq(
        siret: [{error: :not_a_string}], job_title: [{error: :not_a_string}], phone_number: [{error: :not_a_string}]
      )
    end

    it "refuses a role other than member and local administrator" do
      expect(errors_of(creation("role" => "admin"))).to eq(role: [{error: :inclusion, value: "admin"}])
    end

    {
      "a list that is not one" => {codes: "CERTDC", details: [{error: :not_a_list}]},
      "a list holding something else than strings" => {codes: [nil], details: [{error: :not_a_list}]},
      "a malformed code" => {codes: ["AVEC ESPACE"], details: [{error: :invalid_code, code: "AVEC ESPACE"}]},
      "too many codes" => {codes: Array.new(101) { "CODE#{it}" }, details: [{error: :too_many, count: 100}]}
    }.each do |case_name, data|
      it "refuses #{case_name}" do
        expect(errors_of(creation("data_stream_codes" => data[:codes]))).to eq(data_stream_codes: data[:details])
      end
    end

    it "refuses a member without any code" do
      expect(errors_of(creation("data_stream_codes" => []))).to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "requires all_data_streams to create a local administrator with access to every data stream" do
      unrestricted = {"role" => "local_administrator", "data_stream_codes" => []}

      expect(errors_of(creation(**unrestricted))).to eq(all_data_streams: [{error: :required}])
      expect(creation(**unrestricted, "all_data_streams" => true)).to be_valid
    end

    it "refuses an all_data_streams that is not a JSON boolean" do
      expect(errors_of(creation("all_data_streams" => "yes"))).to eq(all_data_streams: [{error: :inclusion, value: "yes"}])
    end

    it "refuses a job title too long and a phone number it cannot put in shape" do
      expect(errors_of(creation("job_title" => "a" * 256, "mobile_phone_number" => "abc"))).to eq(
        job_title: [{error: :too_long, count: 255}], mobile_phone_number: [{error: :invalid, value: "abc"}]
      )
    end
  end

  describe "#errors" do
    it "words the reasons of the rules shared with an update" do
      unrestricted = creation("role" => "local_administrator", "data_stream_codes" => []).tap(&:validate)

      expect(unrestricted.errors.to_hash).to eq(all_data_streams: [
        "doit être confirmé pour donner à cet administrateur local l'accès à tous les flux de l'organisation"
      ])
    end
  end

  describe "#final_state" do
    it "gives the membership to write, a blank job title and phone numbers put in shape" do
      element = creation("job_title" => " ", "phone_number" => "01 23 45 67 89", "data_stream_codes" => ["DECES", "CERTDC"])

      expect(element.final_state).to eq(
        role: "member", data_stream_codes: ["CERTDC", "DECES"], job_title: nil, phone_number: "+33123456789",
        mobile_phone_number: nil
      )
    end
  end

  describe "#data_stream_codes_to_verify" do
    it "gives every code" do
      expect(creation("data_stream_codes" => ["CERTDC", "DECES"]).data_stream_codes_to_verify).to eq(["CERTDC", "DECES"])
    end
  end
end
