# frozen_string_literal: true

require "rails_helper"
# Le catalogue vit sous db/ : ni autoloadé ni eager-loadé, la spec le charge elle-même.
require Rails.root.join("db/seeds/test_accounts")

RSpec.describe Seeds::TestAccounts do
  describe ".apply!" do
    it "enrols every catalogued account on its organization, with its role" do
      described_class.apply!(%i[local deployed])

      enrolments = Membership.includes(:agent, :organization_link).map do |membership|
        [membership.agent.email, membership.role, membership.organization_link.siret]
      end
      expect(enrolments).to match_array(described_class::ACCOUNTS.map { |account|
        [account.email, account.role, described_class::ORGANIZATIONS.fetch(account.organization).fetch(:siret)]
      })
    end

    it "enrols only the accounts of the requested scopes, and only their organizations" do
      described_class.apply!(%i[deployed])

      deployed = described_class::ACCOUNTS.select { |account| account.scope == :deployed }
      expect(Agent.pluck(:email)).to match_array(deployed.map(&:email))
      expect(OrganizationLink.pluck(:siret)).to contain_exactly("21260274200018", "22010001000010")
    end

    it "replays without duplicating anything, preserving an identity sealed since the first run" do
      described_class.apply!(%i[deployed])
      agent = Agent.find_by!(email: "membre-etatcivil@test.proconnect.gouv.fr")
      agent.update!(provider_sub: "proconnect-sub-scelle")

      expect {
        described_class.apply!(%i[deployed])
      }.not_to change(Membership, :count)
      expect(Agent.count).to eq(described_class.accounts(%i[deployed]).size)
      expect(agent.reload.provider_sub).to eq("proconnect-sub-scelle")
    end

    it "realigns a role that has drifted from the catalogue" do
      described_class.apply!(%i[deployed])
      membership = membership_for("membre-etatcivil@test.proconnect.gouv.fr")
      membership.update!(role: "local_administrator")

      described_class.apply!(%i[deployed])

      expect(membership.reload.role).to eq("member")
    end

    # Un membre a toujours une habilitation : ses flux reviennent avant son rôle, sans quoi la
    # validation refuserait le réalignement.
    it "realigns a member drifted to a local administrator without habilitation" do
      described_class.apply!(%i[deployed])
      membership = membership_for("membre-etatcivil@test.proconnect.gouv.fr")
      membership.update!(role: "local_administrator")
      DataStreamAccess.where(membership:).delete_all

      described_class.apply!(%i[deployed])

      expect(membership.reload).to have_attributes(role: "member", data_stream_codes: ["EtatCivil"])
    end

    it "revokes a data stream access that the catalogue no longer declares" do
      described_class.apply!(%i[deployed])
      membership = membership_for("membre-etatcivil@test.proconnect.gouv.fr")
      DataStreamAccess.create!(membership:, data_stream_code: "OBSOLETE")

      described_class.apply!(%i[deployed])

      expect(membership.reload.data_stream_codes).to eq(["EtatCivil"])
    end

    it "revokes every data stream access of an account declared without any, restoring its full perimeter" do
      described_class.apply!(%i[deployed])
      membership = membership_for("admin-total@test.proconnect.gouv.fr")
      DataStreamAccess.create!(membership:, data_stream_code: "OBSOLETE")

      described_class.apply!(%i[deployed])

      expect(membership.reload.data_stream_codes).to be_empty
      expect(Portail::Access::DataStreamPerimeter).to be_unrestricted(membership)
    end
  end

  describe ".accounts" do
    # Les pages réservées à l'administrateur local, abonnements et agents, se testent contre le
    # socle sans retoucher un rôle en console : le cas standard, habilité sur ses démarches portail.
    it "offers a local administrator on the socle organisation, habilitated on its portal data streams" do
      socle_administrators = described_class.accounts(%i[local])
        .select { |account| account.organization == :socle && account.role == "local_administrator" }

      expect(socle_administrators.map { |account| [account.email, account.data_stream_codes] })
        .to eq([["admin-socle@test.proconnect.gouv.fr", %w[CERTDC EtatCivil recensementCitoyen]]])
    end
  end

  describe ".personal_accounts" do
    it "derives three Rochefourchat accounts from a personal mailbox, by sub-addressing" do
      accounts = described_class.personal_accounts("prenom.nom@numerique.gouv.fr")

      expect(accounts.map { |account| [account.email, account.organization, account.role, account.data_stream_codes] })
        .to eq([
          ["prenom.nom+agtetatcivilrochefourchat@numerique.gouv.fr", :rochefourchat, "member", ["EtatCivil"]],
          ["prenom.nom+admetatcivilrochefourchat@numerique.gouv.fr", :rochefourchat, "local_administrator", ["EtatCivil"]],
          ["prenom.nom+admtotalrochefourchat@numerique.gouv.fr", :rochefourchat, "local_administrator", []]
        ])
    end

    it "rejects an address that is already sub-addressed or is not an address" do
      expect { described_class.personal_accounts("prenom.nom+agt@numerique.gouv.fr") }.to raise_error(ArgumentError)
      expect { described_class.personal_accounts("prenom.nom") }.to raise_error(ArgumentError)
    end
  end

  describe ".enrol!" do
    it "enrols the given accounts, leaving names to ProConnect" do
      memberships = described_class.enrol!(described_class.personal_accounts("prenom.nom@numerique.gouv.fr"))

      expect(memberships.map { |membership| [membership.agent.email, membership.data_stream_codes] }).to eq([
        ["prenom.nom+agtetatcivilrochefourchat@numerique.gouv.fr", ["EtatCivil"]],
        ["prenom.nom+admetatcivilrochefourchat@numerique.gouv.fr", ["EtatCivil"]],
        ["prenom.nom+admtotalrochefourchat@numerique.gouv.fr", []]
      ])
      expect(Agent.pluck(:first_name, :last_name).uniq).to eq([[nil, nil]])
    end
  end

  describe ".report" do
    it "states the effective perimeter of each membership" do
      memberships = described_class.apply!(%i[deployed])

      expect(described_class.report(memberships)).to include(
        a_string_matching(/admin-total@test\.proconnect\.gouv\.fr\s+local_administrator\s+voit tout/),
        a_string_matching(/membre-etatcivil@test\.proconnect\.gouv\.fr\s+member\s+limité à EtatCivil/)
      )
    end
  end

  def membership_for(email) = Membership.joins(:agent).find_by!(agents: {email:})
end
