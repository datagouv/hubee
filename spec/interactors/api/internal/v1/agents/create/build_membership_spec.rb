# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Create::BuildMembership do
  describe ".call" do
    it "builds the membership of a new agent with his identity, and hands over what the traces carry" do
      source_info = {"import" => true}
      form = build(:api_internal_v1_agent_create_form,
        email: "alice.martin@ville.fr", civility: "ms", send_invitation: true, source_info:,
        siret: "21750056000016", insee_code: "75056", role: "member", data_stream_codes: ["CERTDC", "AEC"],
        job_title: "Officier d'état civil", phone_number: "+33123456789", mobile_phone_number: "+33612345678")

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.membership).to have_attributes(
        new_record?: true, role: "member", job_title: "Officier d'état civil",
        phone_number: "+33123456789", mobile_phone_number: "+33612345678", data_stream_codes: ["CERTDC", "AEC"]
      )
      expect(result.membership.agent).to have_attributes(
        new_record?: true, email: "alice.martin@ville.fr", first_name: "Alice", last_name: "Martin", civility: "ms"
      )
      expect(result.membership.organization_link)
        .to have_attributes(persisted?: true, siret: "21750056000016", insee_code: "75056")
      expect([result.send_invitation, result.source_info]).to eq([true, source_info])
    end

    # L'identité est rafraîchie par ProConnect à la connexion, l'enregistrement ne la corrige pas.
    it "builds the membership of a known agent and organisation, the identity of the agent untouched" do
      agent = create(:agent, email: "alice.martin@ville.fr", first_name: "Alicia", last_name: "Martin-Durand")
      link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
      form = build(:api_internal_v1_agent_create_form, email: "alice.martin@ville.fr", civility: "ms")

      result = described_class.call(form:)

      expect(result.membership.agent).to eq(agent)
      expect(result.membership.agent).to have_attributes(first_name: "Alicia", last_name: "Martin-Durand", civility: nil)
      expect(result.membership.agent).not_to be_changed
      expect(result.membership.organization_link).to eq(link)
      expect([result.send_invitation, result.source_info]).to eq([false, nil])
    end

    # Deux premiers agents d'une organisation enregistrés ensemble créent chacun le lien : le premier a
    # commité depuis la recherche du second, dont la validation voit le lien. Le cas de l'index (lien non
    # encore commité) se joue sur deux connexions, dans create_concurrency_spec.
    it "reads the link committed meanwhile by a concurrent registration, that the validation finds taken" do
      link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
      taken = OrganizationLink.new(siret: "21750056000016", insee_code: "75056").tap(&:validate)
      expect(OrganizationLink).to receive(:find_or_create_by!).and_raise(ActiveRecord::RecordInvalid.new(taken))

      result = described_class.call(form: build(:api_internal_v1_agent_create_form))

      expect(result.membership.organization_link).to eq(link)
      expect(OrganizationLink.count).to eq(1)
    end
  end
end
