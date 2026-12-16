# frozen_string_literal: true

require "rails_helper"

# La liste des agents regarde l'administrateur local seul, et ses habilitations par flux n'y
# changent rien. Les rattachements sont locaux : le scope est la borne elle-même, et une
# organisation qui partage le SIRET n'en fait pas partie. L'ajout juge le rattachement construit : il doit
# être de l'organisation de l'administrateur, lien contre lien. La modification aussi ; le rôle, les
# habilitations et l'état actif ne se modifient que sur le rattachement d'un autre.
RSpec.describe Portail::MembershipPolicy do
  def scope = described_class::Scope.new(membership, Membership.all).resolve

  def index? = described_class.new(membership, Membership).index?

  def new? = described_class.new(membership, Membership).new?

  def create?(added = addition_to(membership.organization_link)) = described_class.new(membership, added).create?

  def show?(target) = described_class.new(membership, target).show?

  def update?(target) = described_class.new(membership, target).update?

  def update_role?(target) = described_class.new(membership, target).update_role?

  def addition_to(organization_link) = organization_link.memberships.build(email: "alice.martin@ville.fr", data_stream_codes: ["CERTDC"])

  def colleague_of(membership) = create(:membership, organization_link: membership.organization_link)

  def same_siret_outsider_of(membership)
    link = create(:organization_link, siret: membership.organization_link.siret)
    create(:membership, organization_link: link)
  end

  context "for a member habilitated on CERTDC" do
    let(:membership) { create(:membership, data_stream_codes: ["CERTDC"]) }

    describe "#index?" do
      it "refuses the list" do
        expect(index?).to be(false)
      end
    end

    describe "#new?" do
      it "refuses the form" do
        expect(new?).to be(false)
      end
    end

    describe "#create?" do
      it "refuses the addition" do
        expect(create?).to be(false)
      end
    end

    describe "#show?" do
      it "refuses the page of a colleague, and his own" do
        expect([show?(colleague_of(membership)), show?(membership)]).to eq([false, false])
      end
    end

    describe "#update? and #update_role?" do
      it "refuses the update of a colleague, and of himself" do
        colleague = colleague_of(membership)

        expect([update?(colleague), update_role?(colleague)]).to eq([false, false])
        expect([update?(membership), update_role?(membership)]).to eq([false, false])
      end
    end

    describe "Scope#resolve" do
      it "keeps nothing, not even the member's own organisation" do
        colleague_of(membership)

        expect(scope).to be_empty
      end
    end
  end

  context "for a local administrator habilitated on CERTDC" do
    let(:membership) { create(:membership, :local_administrator, data_stream_codes: ["CERTDC"]) }

    describe "#index?" do
      it "accepts the list" do
        expect(index?).to be(true)
      end
    end

    describe "#new?" do
      it "accepts the form" do
        expect(new?).to be(true)
      end
    end

    describe "#create?" do
      it "accepts the addition to its own organisation" do
        expect(create?).to be(true)
      end

      it "refuses the addition to another organisation" do
        expect(create?(addition_to(create(:organization_link)))).to be(false)
      end

      it "refuses the addition to an organisation sharing the SIRET under another insee code" do
        same_siret = create(:organization_link, siret: membership.organization_link.siret)

        expect(create?(addition_to(same_siret))).to be(false)
      end
    end

    describe "#show?" do
      it "accepts the page of a colleague and his own, refuses an agent of another organisation, even sharing the SIRET" do
        expect([show?(colleague_of(membership)), show?(membership)]).to eq([true, true])
        expect([show?(create(:membership)), show?(same_siret_outsider_of(membership))]).to eq([false, false])
      end
    end

    describe "#update? and #update_role?" do
      it "accepts the update of a colleague, his role and access included" do
        colleague = colleague_of(membership)

        expect([update?(colleague), update_role?(colleague)]).to eq([true, true])
      end

      # Ses coordonnées oui, jamais son propre rôle, ses habilitations ni son état actif.
      it "accepts the update of his own contact details and habilitations, not of his role nor his access" do
        expect([update?(membership), update_role?(membership)]).to eq([true, false])
      end

      it "refuses the update of an agent of another organisation, even sharing the SIRET" do
        [create(:membership), same_siret_outsider_of(membership)].each do |outsider|
          expect([update?(outsider), update_role?(outsider)]).to eq([false, false])
        end
      end
    end

    describe "Scope#resolve" do
      it "keeps the organisation's memberships, drops one sharing the SIRET" do
        colleague = colleague_of(membership)
        same_siret_outsider_of(membership)

        expect(scope).to contain_exactly(membership, colleague)
      end
    end
  end

  context "for a local administrator without habilitation" do
    let(:membership) { create(:membership, :local_administrator) }

    describe "#index?" do
      it "accepts the list" do
        expect(index?).to be(true)
      end
    end

    describe "#new?" do
      it "accepts the form" do
        expect(new?).to be(true)
      end
    end

    describe "#create?" do
      it "accepts the addition to its own organisation" do
        expect(create?).to be(true)
      end

      it "refuses the addition to another organisation" do
        expect(create?(addition_to(create(:organization_link)))).to be(false)
      end

      it "refuses the addition to an organisation sharing the SIRET under another insee code" do
        same_siret = create(:organization_link, siret: membership.organization_link.siret)

        expect(create?(addition_to(same_siret))).to be(false)
      end
    end

    describe "#show?" do
      it "accepts the page of a colleague and his own, refuses an agent of another organisation, even sharing the SIRET" do
        expect([show?(colleague_of(membership)), show?(membership)]).to eq([true, true])
        expect([show?(create(:membership)), show?(same_siret_outsider_of(membership))]).to eq([false, false])
      end
    end

    describe "#update? and #update_role?" do
      it "accepts the update of a colleague, his role and access included" do
        colleague = colleague_of(membership)

        expect([update?(colleague), update_role?(colleague)]).to eq([true, true])
      end

      # Ses coordonnées oui, jamais son propre rôle, ses habilitations ni son état actif.
      it "accepts the update of his own contact details and habilitations, not of his role nor his access" do
        expect([update?(membership), update_role?(membership)]).to eq([true, false])
      end

      it "refuses the update of an agent of another organisation, even sharing the SIRET" do
        [create(:membership), same_siret_outsider_of(membership)].each do |outsider|
          expect([update?(outsider), update_role?(outsider)]).to eq([false, false])
        end
      end
    end

    describe "Scope#resolve" do
      it "keeps the organisation's memberships, drops one sharing the SIRET" do
        colleague = colleague_of(membership)
        same_siret_outsider_of(membership)

        expect(scope).to contain_exactly(membership, colleague)
      end
    end
  end
end
