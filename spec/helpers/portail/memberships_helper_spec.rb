# frozen_string_literal: true

require "rails_helper"

# Les champs d'un rattachement dans la liste des agents, chacun avec son repli.
RSpec.describe Portail::MembershipsHelper, type: :helper do
  describe "#membership_full_name" do
    def full_name(agent) = helper.membership_full_name(build_stubbed(:membership, agent:))

    it "names the agent first name first, keeping the one present" do
      expect(full_name(build(:agent, first_name: "Élise", last_name: "de La Fontaine"))).to eq("Élise de La Fontaine")
      expect(full_name(build(:agent, first_name: nil, last_name: "Martin"))).to eq("Martin")
      expect(full_name(build(:agent, first_name: "Camille", last_name: ""))).to eq("Camille")
    end

    # Un agent ajouté au portail n'a de nom qu'à sa première connexion : l'adresse dit encore qui.
    it "falls back to the address of the agent without a name" do
      expect(full_name(build(:agent, first_name: nil, last_name: "", email: "camille.martin@example.gouv.fr")))
        .to eq("camille.martin@example.gouv.fr")
    end
  end

  describe "#membership_agent_name" do
    def cell(agent, **attributes) = Capybara.string(helper.membership_agent_name(build_stubbed(:membership, agent:, **attributes)))

    it "links its name to the page of the agent" do
      membership = build_stubbed(:membership, agent: build(:agent, first_name: "Camille", last_name: "Martin"))

      expect(Capybara.string(helper.membership_agent_name(membership)))
        .to have_link("Camille Martin", href: "/agents/#{membership.id}", exact: true)
      expect(cell(build(:agent, first_name: nil, last_name: "", email: "camille.martin@example.gouv.fr")))
        .to have_link("camille.martin@example.gouv.fr", exact: true)
    end

    # Le statut suit le nom : c'est la colonne qu'on parcourt pour repérer quelqu'un, et il concerne l'accès
    # de la personne, pas son rôle.
    it "marks a deactivated membership with a badge under the name" do
      deactivated = cell(build(:agent, first_name: "Camille", last_name: "Martin"), active: false)

      expect(deactivated).to have_link("Camille Martin", exact: true)
      expect(deactivated).to have_css("p.fr-badge.fr-badge--error", text: "Désactivé")
    end
  end

  describe "#membership_email" do
    it "shows the agent's email address" do
      expect(helper.membership_email(build(:membership, agent: build(:agent, email: "camille.martin@example.gouv.fr"))))
        .to eq("camille.martin@example.gouv.fr")
    end
  end

  describe "#membership_job_title" do
    it "shows the job title, or a dash" do
      expect(helper.membership_job_title(build(:membership, job_title: "Juriste"))).to eq("Juriste")
      expect(helper.membership_job_title(build(:membership, job_title: nil))).to eq("—")
    end
  end

  describe "#membership_national_phone_number" do
    it "shows the phone in the national form of the form, overseas included, a foreign one international, or a dash" do
      membership = build(:membership, phone_number: "+33142762000", mobile_phone_number: "+262692123456")

      expect(helper.membership_national_phone_number(membership, :phone_number)).to eq("01 42 76 20 00")
      expect(helper.membership_national_phone_number(membership, :mobile_phone_number)).to eq("06 92 12 34 56")
      expect(helper.membership_national_phone_number(build(:membership, phone_number: "+32470123456"), :phone_number))
        .to eq("+32470123456")
      expect(helper.membership_national_phone_number(build(:membership, phone_number: nil), :phone_number)).to eq("—")
    end
  end

  describe "#membership_role" do
    it "names each role in a badge of its own colour" do
      expect(Capybara.string(helper.membership_role(build(:membership, :local_administrator))))
        .to have_css("p.fr-badge.fr-badge--sm.fr-badge--purple-glycine", exact_text: "Administrateur local")
      expect(Capybara.string(helper.membership_role(build(:membership))))
        .to have_css("p.fr-badge.fr-badge--sm.fr-badge--blue-cumulus", exact_text: "Membre")
    end

    it "names the role alone, whatever the status of the membership" do
      expect(helper.membership_role(build(:membership, active: false))).to eq(helper.membership_role(build(:membership)))
    end
  end

  describe "#membership_every_data_stream?" do
    it "tells a local administrator without habilitation, on every data stream, from the others" do
      expect(helper.membership_every_data_stream?(build(:membership, :local_administrator, data_stream_codes: []))).to be(true)
      expect(helper.membership_every_data_stream?(build(:membership, :local_administrator, data_stream_codes: ["CERTDC"])))
        .to be(false)
      expect(helper.membership_every_data_stream?(build(:membership, data_stream_codes: ["CERTDC"]))).to be(false)
    end
  end

  describe "#membership_member_in_database?" do
    it "tells a member as saved, whatever role the input chose, and not a membership being added" do
      member = create(:membership)
      member.role = "local_administrator"

      expect(helper.membership_member_in_database?(member)).to be(true)
      expect(helper.membership_member_in_database?(create(:membership, :local_administrator))).to be(false)
      expect(helper.membership_member_in_database?(build(:membership))).to be(false)
    end
  end

  describe "#membership_role_rights" do
    it "puts each role name alone in bold before its rights, one role per line" do
      expect(helper.membership_role_rights).to eq(
        "<strong>Membre</strong> : gère les télédossiers des démarches sur lesquelles il est habilité.<br>" \
        "<strong>Administrateur local</strong> : gère les agents et les abonnements de la structure, et les " \
        "télédossiers des démarches sur lesquelles il est habilité."
      )
    end
  end

  describe "#membership_last_signed_in_at" do
    it "writes the date in full, or says the agent never signed in" do
      signed_in_at = Time.zone.local(2026, 10, 20, 14, 30)

      expect(helper.membership_last_signed_in_at(build(:membership, last_signed_in_at: signed_in_at)))
        .to eq(I18n.l(signed_in_at, format: :long))
      expect(helper.membership_last_signed_in_at(build(:membership, last_signed_in_at: nil))).to eq("Jamais")
    end
  end

  describe "#membership_last_connection" do
    it "tells the day and the hour of the last connection, or that the agent never signed in" do
      signed_in_at = Time.zone.local(2026, 12, 15, 9, 5)

      expect(helper.membership_last_connection(build(:membership, last_signed_in_at: signed_in_at)))
        .to eq("Dernière connexion le 15/12/2026 à 09 h 05")
      expect(helper.membership_last_connection(build(:membership, last_signed_in_at: nil)))
        .to eq("Aucune connexion au portail")
    end
  end

  describe "#membership_access" do
    it "tells the access to the portal in a badge, green when active, red when deactivated" do
      expect(Capybara.string(helper.membership_access(build(:membership))))
        .to have_css("p.fr-badge.fr-badge--sm.fr-badge--success", exact_text: "Actif")
      expect(Capybara.string(helper.membership_access(build(:membership, active: false))))
        .to have_css("p.fr-badge.fr-badge--sm.fr-badge--error", exact_text: "Désactivé")
    end
  end

  describe "#membership_data_streams" do
    def membership_with(*codes, role: "member") = create(:membership, role:, data_stream_codes: codes)

    def cell(membership, names:, subscribed_codes:, api_only_codes: [], portal_codes: nil)
      Capybara.string(helper.membership_data_streams(membership, names:, subscribed_codes:, api_only_codes:, portal_codes:))
    end

    def tags(cell) = cell.all("ul.fr-tags-group li p.fr-tag").map { |tag| tag.text.strip }

    # Des tags et non une liste : douze noms passent à la ligne dans la cellule au lieu d'étirer
    # la ligne de l'agent d'autant.
    it "names each subscribed data stream in a tag, in name order, without a badge" do
      rendered = cell(membership_with("CERTDC", "AEC"),
        names: {"CERTDC" => "Certificat de décès électronique", "AEC" => "Actes d'état civil"},
        subscribed_codes: ["CERTDC", "AEC"])

      expect(tags(rendered)).to eq(["Actes d'état civil", "Certificat de décès électronique"])
      expect(rendered).not_to have_css(".membership-data-streams__unsubscribed")
    end

    # Le tag lui-même change d'allure : un badge à côté se perdait parmi douze tags. Le texte le
    # dit aussi, la couleur seule ne suffit pas.
    it "flags a data stream the organisation does not subscribe to" do
      rendered = cell(membership_with("CERTDC", "HORS"),
        names: {"CERTDC" => "Certificat de décès électronique"}, subscribed_codes: ["CERTDC"])

      expect(rendered).to have_css("p.fr-tag.fr-icon-warning-fill.membership-data-streams__unsubscribed", exact_text: "HORS · non abonné")
      expect(rendered).to have_css("p.fr-tag:not(.membership-data-streams__unsubscribed)", exact_text: "Certificat de décès électronique")
    end

    # Abonné, mais seulement par l'API : l'habilitation n'ouvre aucun télédossier au portail. Une information,
    # pas une alerte : l'abonnement existe. Le texte le dit, la couleur seule ne suffit pas.
    it "tells a data stream subscribed through the API only" do
      rendered = cell(membership_with("CERTDC", "DEMO_API"),
        names: {"CERTDC" => "Certificat de décès électronique", "DEMO_API" => "Démonstration"},
        subscribed_codes: ["CERTDC", "DEMO_API"], api_only_codes: ["DEMO_API"])

      expect(rendered).to have_css("p.fr-tag.fr-icon-information-fill.membership-data-streams__api", exact_text: "Démonstration · par l'API")
      expect(rendered).to have_css("p.fr-tag:not(.membership-data-streams__api)", exact_text: "Certificat de décès électronique")
      expect(rendered).not_to have_css(".membership-data-streams__unsubscribed")
    end

    # Des codes renseignés bornent l'administrateur comme un membre : non abonnés, ils ne lui
    # ouvrent rien, et il ne doit pas passer pour habilité sur tout.
    it "flags an administrator's unsubscribed data streams instead of granting every one" do
      rendered = cell(membership_with("HORS", role: "local_administrator"), names: {}, subscribed_codes: [])

      expect(rendered).to have_css("p.membership-data-streams__unsubscribed", exact_text: "HORS · non abonné")
      expect(rendered).not_to have_text("Tous les flux")
    end

    # Seul le nom manque : l'abonnement existe, rien à signaler.
    it "shows the bare code of a subscribed data stream without a name" do
      rendered = cell(membership_with("SANS_NOM"), names: {}, subscribed_codes: ["SANS_NOM"])

      expect(tags(rendered)).to eq(["SANS_NOM"])
      expect(rendered).not_to have_css(".membership-data-streams__unsubscribed")
    end

    # Rien de vérifié, rien d'accusé.
    it "shows bare codes without a badge when the subscriptions could not be read" do
      rendered = cell(membership_with("CERTDC"), names: {}, subscribed_codes: nil)

      expect(tags(rendered)).to eq(["CERTDC"])
      expect(rendered).not_to have_css(".membership-data-streams__unsubscribed")
    end

    # Son périmètre réel, celui du filtre de ses télédossiers : les flux reçus par le portail. Un flux reçu
    # par l'API ne lui ouvre rien, il n'est pas listé.
    it "lists the portal data streams of an administrator without habilitation" do
      rendered = cell(membership_with(role: "local_administrator"),
        names: {"CERTDC" => "Certificat de décès électronique", "DEMO_API" => "Démonstration"},
        subscribed_codes: ["CERTDC", "DEMO_API"], api_only_codes: ["DEMO_API"], portal_codes: ["CERTDC"])

      expect(tags(rendered)).to eq(["Certificat de décès électronique"])
      expect(rendered).not_to have_text("Tous les flux")
    end

    # Rien de vérifié : la règle, et le lien qui répond à « lesquels ? », son nom accessible disant où il mène.
    it "says an administrator without habilitation reaches every data stream when the subscriptions are unknown" do
      rendered = cell(membership_with(role: "local_administrator"), names: {}, subscribed_codes: nil, portal_codes: nil)

      expect(rendered).to have_link("Tous les flux", href: "/abonnements")
      expect(rendered).to have_css("a[aria-label='Tous les flux, voir les abonnements de la structure']")
      expect(rendered).not_to have_css(".fr-tag")
    end

    it "says an administrator without habilitation reaches none when nothing is received through the portal" do
      rendered = cell(membership_with(role: "local_administrator"), names: {}, subscribed_codes: ["DEMO_API"],
        api_only_codes: ["DEMO_API"], portal_codes: [])

      expect(rendered).to have_text("Aucun flux")
      expect(rendered).not_to have_css(".fr-tag")
    end

    # Une cellule de douze tags étirait la ligne de l'agent : les cinq premiers, le reste sur demande.
    it "shows five data streams and folds the rest behind a toggle" do
      codes = %w[A1 A2 A3 A4 A5 A6]
      membership = membership_with(*codes)
      rendered = cell(membership, names: {}, subscribed_codes: codes)

      expect(rendered.first("ul.fr-tags-group").all("li").map { it.text.strip }).to eq(%w[A1 A2 A3 A4 A5])
      toggle = rendered.find("button[aria-expanded='false']")
      expect(toggle[:"aria-controls"]).to eq("membership-data-streams-more-#{membership.id}")
      expect(rendered.find(".fr-collapse##{toggle[:"aria-controls"]}", visible: :all)).to have_css("li", text: "A6", visible: :all)
      # Le libellé suit l'état que le DSFR porte sur `aria-expanded` (application.css) : déplié, le bouton
      # propose de réduire. Sous la liste entière, les flux dépliés suivent les cinq premiers.
      expect(toggle).to have_css(".membership-data-streams__more", exact_text: "Voir 1 autre flux")
      expect(toggle).to have_css(".membership-data-streams__less", exact_text: "Réduire")
      expect(rendered).to have_xpath("//div[contains(@class, 'fr-collapse')]/following-sibling::button", visible: :all)
    end

    it "counts the folded data streams" do
      codes = %w[A1 A2 A3 A4 A5 A6 A7]
      rendered = cell(membership_with(*codes), names: {}, subscribed_codes: codes)

      expect(rendered).to have_button("Voir les 2 autres flux")
    end

    it "shows no toggle up to five data streams" do
      codes = %w[A1 A2 A3 A4 A5]
      rendered = cell(membership_with(*codes), names: {}, subscribed_codes: codes)

      expect(tags(rendered)).to eq(codes)
      expect(rendered).not_to have_css("button")
      expect(rendered).not_to have_css(".fr-collapse")
    end

    # Un membre enregistré a toujours une habilitation (Membership#member_habilitated) : la défense
    # s'éprouve sur un rattachement construit.
    it "says a member without habilitation reaches none" do
      rendered = cell(build(:membership, data_stream_codes: []), names: {}, subscribed_codes: [])

      expect(rendered).to have_text("Aucun flux")
      expect(rendered).not_to have_css(".fr-tag")
    end
  end
end
