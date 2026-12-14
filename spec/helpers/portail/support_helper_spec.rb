# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::SupportHelper, type: :helper do
  closing = "Décrivez ce que vous faisiez juste avant. Si possible, joignez une capture d'écran de la page."

  def mail_link(html) = Capybara.string(html).find("a")

  def mail_fields(html)
    query = mail_link(html)[:href].split("?", 2).last
    query.split("&").to_h { it.split("=", 2) }.transform_values { URI.decode_www_form_component(it) }
  end

  describe "#support_mail_to" do
    it "opens a mail to the support with the subject and body of the situation" do
      fields = mail_fields(helper.support_mail_to(:sign_in_denied, reason: "unknown_agent"))

      expect(mail_link(helper.support_mail_to(:sign_in_denied))[:href]).to start_with("mailto:support@hubee.numerique.gouv.fr?")
      expect(fields["subject"]).to eq("Connexion refusée au portail HubEE")
      expect(fields["body"]).to start_with("Bonjour,\n\nJe n'arrive pas à me connecter au portail HubEE.\n\n")
      expect(fields["body"]).to include("Motif technique : unknown_agent\n")
      expect(fields["body"]).to end_with("\n\n#{closing}")
    end

    it "keeps the support address as the link text by default" do
      expect(mail_link(helper.support_mail_to(:sign_in_failed)).text).to eq("support@hubee.numerique.gouv.fr")
      expect(mail_link(helper.support_mail_to(:sign_in_failed, "le support")).text).to eq("le support")
    end

    it "dates the request in Paris time, to the second" do
      travel_to Time.zone.local(2026, 12, 14, 15, 42, 7)

      expect(mail_fields(helper.support_mail_to(:sign_in_failed))["body"]).to include("Date et heure : 14/12/2026 à 15:42:07\n")
      expect(mail_fields(helper.support_mail_to(:sign_in_failed, time: 1.hour.ago))["body"])
        .to include("Date et heure : 14/12/2026 à 14:42:07\n")
    end

    it "adds the reference of the current request unless the page passes its own" do
      expect(helper.request).to receive(:request_id).at_least(:once).and_return("9b3c-requete-courante")

      expect(mail_fields(helper.support_mail_to(:sign_in_failed))["body"]).to include("Référence : 9b3c-requete-courante\n")
      expect(mail_fields(helper.support_mail_to(:sign_in_failed, reference: "7a1f-requete-en-echec"))["body"])
        .to include("Référence : 7a1f-requete-en-echec\n")
      expect(mail_fields(helper.support_mail_to(:sign_in_failed, reference: nil))["body"]).not_to include("Référence")
    end

    it "adds the signed-in agent and organization" do
      agent = create(:agent, email: "camille.martin@exemple.gouv.fr")
      organization_link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
      membership = create(:membership, agent:, organization_link:, data_stream_codes: ["CERTDC"])
      Current.provider_session = create(:provider_session, membership:)

      body = mail_fields(helper.support_mail_to(:attachment_unavailable, delivery: "TD-2026-0042"))["body"]

      expect(body).to include("Adresse de connexion : camille.martin@exemple.gouv.fr\n")
      expect(body).to include("Organisation : SIRET 21750056000016, code guichet 75056\n")
      expect(body).to include("Télédossier : TD-2026-0042\n")
    end

    it "lets the page name the address and organization of a visitor" do
      body = mail_fields(helper.support_mail_to(:sign_in_denied, email: "agent@exemple.gouv.fr",
        organization: "Mairie de Démo", siret: "21750056000016"))["body"]

      expect(body).to include("Adresse de connexion : agent@exemple.gouv.fr\nOrganisation : Mairie de Démo\nSIRET : 21750056000016\n")
    end

    it "omits blank facts" do
      body = mail_fields(helper.support_mail_to(:attachment_unavailable, delivery: "TD-2026-0042", siret: nil,
        attachment: ""))["body"]

      expect(body).to include("Télédossier : TD-2026-0042\n")
      expect(body).not_to include("SIRET")
      expect(body).not_to include("Pièce")
    end

    it "encodes special characters so the link stays valid" do
      html = helper.support_mail_to(:attachment_unavailable, attachment: "R&D #2 ?100%.pdf",
        editor: "Éditeur\nsur deux lignes")
      href = mail_link(html)[:href]

      expect(mail_fields(html)["body"]).to include("Éditeur choisi : Éditeur sur deux lignes\n")
      expect(mail_fields(html)["body"]).to include("Pièce : R&D #2 ?100%.pdf\n")
      expect(href.count("&")).to eq(1)
      expect(href).not_to include("#", " ", "\n")
    end

    it "truncates a long attachment name to stay under 2000 encoded characters" do
      agent = create(:agent, email: "camille.martin@exemple.gouv.fr")
      membership = create(:membership, agent:, data_stream_codes: ["CERTDC"])
      Current.provider_session = create(:provider_session, membership:)

      html = helper.support_mail_to(:unknown_author, delivery: "TD-2026-0042", attachment: "é" * 3000,
        reference: SecureRandom.uuid)

      expect(mail_link(html)[:href].length).to be < 2000
      expect(mail_fields(html)["body"]).to include("Pièce : éé")
      expect(mail_fields(html)["body"]).to end_with(closing)
    end
  end
end
