# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Update::ValidateMembership do
  describe ".call" do
    # CERTDC et AEC se proposent ; DEMO passe par l'API, et OUBLIE n'est plus abonné : l'ajout ne les
    # proposerait pas.
    def subscriptions
      build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "AEC"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "DEMO", access_mode: "api")
      ])
    end

    def update(membership, attributes: {}, data_stream_codes: nil, data_stream_scope: nil)
      described_class.call(membership:, attributes:, data_stream_codes:, data_stream_scope:, subscriptions:)
    end

    it "changes the contact details alone, the access untouched" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])

      result = update(membership, attributes: {job_title: "Juriste", phone_number: "01 42 76 20 00", mobile_phone_number: ""})

      expect(result).to be_success
      expect(membership).to have_attributes(job_title: "Juriste", phone_number: "+33142762000", mobile_phone_number: nil,
        role: "member", data_stream_codes: ["CERTDC"])
    end

    it "leaves empty a job title and phones absent in the database, the form sending them blank" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])

      result = update(membership, attributes: {job_title: "", phone_number: "", mobile_phone_number: ""})

      expect(result).to be_success
      expect(membership.changed).to be_empty
    end

    it "changes the role, the data streams and the access to the portal" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])

      result = update(membership, attributes: {role: "local_administrator", active: "false"},
        data_stream_codes: ["AEC"], data_stream_scope: "some")

      expect(result).to be_success
      expect(membership).to have_attributes(role: "local_administrator", active: false, data_stream_codes: ["AEC"])
    end

    it "remembers the traced state before the update" do
      membership = create(:membership, job_title: "Juriste", data_stream_codes: ["CERTDC", "AEC"])

      result = update(membership, attributes: {job_title: "Greffière"}, data_stream_codes: ["CERTDC"])

      expect(result.before).to eq("role" => "member", "job_title" => "Juriste", "phone_number" => nil,
        "mobile_phone_number" => nil, "active" => true, "data_stream_codes" => ["AEC", "CERTDC"])
    end

    it "removes the habilitations the form does not propose" do
      membership = create(:membership, data_stream_codes: ["CERTDC", "DEMO", "OUBLIE"])

      result = update(membership, data_stream_codes: ["AEC"])

      expect(result).to be_success
      expect(membership.data_stream_codes).to eq(["AEC"])
    end

    it "gives every data stream to a local administrator, the habilitations the form does not propose removed" do
      membership = create(:membership, data_stream_codes: ["CERTDC", "DEMO"])

      result = update(membership, attributes: {role: "local_administrator"}, data_stream_codes: [], data_stream_scope: "all")

      expect(result).to be_success
      expect(membership.data_stream_codes).to eq([])
    end

    it "stops a member left with only habilitations the form does not propose" do
      membership = create(:membership, data_stream_codes: ["DEMO", "OUBLIE"])

      result = update(membership, data_stream_codes: [])

      expect(result).to be_failure
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "stops a habilitation the form does not propose sent back as it was" do
      membership = create(:membership, data_stream_codes: ["CERTDC", "OUBLIE"])

      result = update(membership, data_stream_codes: ["CERTDC", "OUBLIE"])

      expect(result).to be_failure
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :not_subscribed, code: "OUBLIE"}])
    end

    it "stops a member left without any habilitation" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])

      result = update(membership, data_stream_codes: [])

      expect(result).to be_failure
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "stops a local administrator restricted to some data streams without any" do
      membership = create(:membership, :local_administrator)

      result = update(membership, data_stream_codes: [], data_stream_scope: "some")

      expect(result).to be_failure
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :required_when_restricted}])
    end

    # Quoi que le navigateur ait posté : seuls les flux proposés s'ajoutent.
    it "stops a data stream added outside the proposed ones" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])

      result = update(membership, data_stream_codes: ["CERTDC", "DEMO"])

      expect(result).to be_failure
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :not_subscribed, code: "DEMO"}])
    end

    it "stops an invalid phone and a tampered role" do
      membership = create(:membership, data_stream_codes: ["CERTDC"])

      result = update(membership, attributes: {phone_number: "12 34", role: "superadmin"})

      expect(result).to be_failure
      expect(membership.errors.attribute_names).to contain_exactly(:phone_number, :role)
    end
  end
end
