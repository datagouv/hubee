# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::MembershipUpdate do
  # Le cas standard : un membre habilité sur un flux.
  def habilitated_member(role: "member", codes: ["CERTDC"], **attributes)
    link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
    create(:membership, role:, organization_link: link, data_stream_codes: codes, **attributes).reload
  end

  def update(membership, attributes) = described_class.new(membership, {"id" => membership.id, **attributes})

  def errors_of(element)
    element.validate
    element.errors.details
  end

  describe "#valid?" do
    it "accepts a partial modification" do
      expect(update(habilitated_member, {"data_stream_codes" => ["CERTDC", "DECES"]})).to be_valid
    end

    it "admits the organisation of the membership when it is unchanged, and refuses another" do
      membership = habilitated_member

      same = update(membership, {"siret" => "21750056000016", "insee_code" => "75056"})
      other = update(membership, {"siret" => "21130055300016", "insee_code" => "13055"})

      expect(same).to be_valid
      expect(errors_of(other)).to eq(siret: [{error: :immutable}], insee_code: [{error: :immutable}])
    end

    it "refuses a value that is not a string, without converting it" do
      element = update(habilitated_member, {"role" => 1, "job_title" => {}, "phone_number" => 2})

      expect(errors_of(element)).to eq(
        role: [{error: :not_a_string}], job_title: [{error: :not_a_string}], phone_number: [{error: :not_a_string}]
      )
    end

    it "refuses an active that is not the JSON boolean true or false" do
      membership = habilitated_member

      expect(errors_of(update(membership, {"active" => "false"}))).to eq(active: [{error: :inclusion, value: "false"}])
      expect(update(membership, {"active" => false})).to be_valid
    end

    it "refuses a member left without any code" do
      expect(errors_of(update(habilitated_member, {"data_stream_codes" => []})))
        .to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "refuses an unrestricted local administrator made member without giving codes" do
      membership = habilitated_member(role: "local_administrator", codes: [])

      expect(errors_of(update(membership, {"role" => "member"}))).to eq(data_stream_codes: [{error: :required_for_member}])
    end

    it "requires all_data_streams to make a membership a local administrator with access to every data stream" do
      membership = habilitated_member
      promotion = {"role" => "local_administrator", "data_stream_codes" => []}

      expect(errors_of(update(membership, promotion))).to eq(all_data_streams: [{error: :required}])
      expect(update(membership, promotion.merge("all_data_streams" => true))).to be_valid
    end

    it "does not require all_data_streams from a local administrator who already has every data stream" do
      membership = habilitated_member(role: "local_administrator", codes: [])

      expect(update(membership, {"data_stream_codes" => [], "job_title" => "DGS"})).to be_valid
    end

    it "refuses all_data_streams on a membership that does not end with every data stream" do
      expect(errors_of(update(habilitated_member, {"all_data_streams" => true})))
        .to eq(all_data_streams: [{error: :inconsistent}])
    end
  end

  describe "#errors" do
    it "words the immutability of the organisation and an all_data_streams without object" do
      membership = habilitated_member
      element = update(membership, {"siret" => "21130055300016"}).tap(&:validate)
      restricted = update(membership, {"all_data_streams" => true}).tap(&:validate)

      expect(element.errors.to_hash).to eq(siret: ["ne se modifie pas : retirez le rattachement et créez-en un autre"])
      expect(restricted.errors.to_hash).to eq(all_data_streams: ["ne s'applique qu'à un administrateur local sans flux sélectionné"])
    end
  end

  describe "#final_state" do
    it "applies the keys given to the membership, keeping the others" do
      membership = habilitated_member(job_title: "Officier d'état civil")

      element = update(membership, {"role" => "local_administrator", "phone_number" => "01 23 45 67 89"})

      expect(element.final_state).to eq(
        role: "local_administrator", data_stream_codes: ["CERTDC"], job_title: "Officier d'état civil",
        phone_number: "+33123456789", mobile_phone_number: nil, active: true
      )
    end

    it "clears a field given as null or empty" do
      membership = habilitated_member(job_title: "Officier d'état civil", phone_number: "+33123456789")

      element = update(membership, {"job_title" => "", "phone_number" => nil})

      expect(element.final_state).to eq(
        role: "member", data_stream_codes: ["CERTDC"], job_title: nil, phone_number: nil, mobile_phone_number: nil,
        active: true
      )
    end
  end

  describe "#changes" do
    it "gives a deactivation, before and after" do
      expect(update(habilitated_member, {"active" => false}).changes).to eq(active: [true, false])
    end

    it "gives each changed field, before and after" do
      element = update(habilitated_member, {"data_stream_codes" => ["DECES", "CERTDC"], "role" => "member"})

      expect(element.changes).to eq(data_stream_codes: [["CERTDC"], ["CERTDC", "DECES"]])
    end

    it "is empty for a membership sent back unchanged" do
      membership = habilitated_member(codes: ["DECES", "CERTDC"])

      unchanged = update(membership, {"role" => "member", "data_stream_codes" => ["CERTDC", "DECES"], "job_title" => ""})

      expect(unchanged.changes).to eq({})
    end
  end

  describe "#data_stream_codes_to_verify" do
    it "gives only the codes the update adds" do
      element = update(habilitated_member, {"data_stream_codes" => ["CERTDC", "DECES"]})

      expect(element.data_stream_codes_to_verify).to eq(["DECES"])
    end
  end
end
