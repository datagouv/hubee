# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update::ValidatePayload do
  describe ".call" do
    # Les motifs s'accumulent avec ceux des vérifications suivantes : rien ne s'arrête ici.
    it "lays the reasons on the form without failing" do
      form = agent_update_form(habilitated_agent, {"email" => "alice"})

      result = described_class.call(form:)

      expect(result).to be_success
      expect(form.error_details).to eq(email: ["n'est pas valide"])
      expect(result.refusals).to be_nil
    end

    # Le modèle voit l'adresse prise ; le contrat la rend en 409 par un refus, pas en motif.
    it "turns an address another agent carries into the email_taken refusal" do
      create(:agent, email: "bob.durand@ville.fr")
      form = agent_update_form(habilitated_agent, {"email" => "bob.durand@ville.fr"})

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to eq([:email_taken])
      expect(form.error_details).to eq({})
    end
  end
end
