# frozen_string_literal: true

module Portail
  # Les agents de l'organisation, réservés à l'administrateur local, quelles que soient ses
  # habilitations : elles bornent les télédossiers, pas cette liste. Les rattachements sont en
  # base : le scope n'y vérifie pas un amont, il est la borne elle-même.
  class MembershipPolicy
    attr_reader :membership, :record

    # La liste et le formulaire vierge n'ont pas d'enregistrement à juger : seul le rattachement de
    # l'agent connecté compte. L'ajout juge le rattachement construit (`record`), la modification celui
    # qu'elle vise.
    def initialize(membership, record)
      @membership = membership
      @record = record
    end

    def index? = membership.local_administrator?

    def new? = membership.local_administrator?

    # Le lien et non le SIRET : deux organisations peuvent le partager. Le contrôleur construit déjà le
    # rattachement depuis l'organisation de l'administrateur ; ce contrôle en garde la certitude.
    def create?
      membership.local_administrator? && record.organization_link == membership.organization_link
    end

    # La fiche de tout agent de l'organisation, la sienne comprise : elle mène à sa modification.
    def show? = update?

    def edit? = update?

    # Les coordonnées de tout agent de l'organisation, les siennes comprises.
    def update? = create?

    # Le rôle, les habilitations et l'état actif : jamais les siens, un autre administrateur local de la
    # structure s'en charge.
    def update_access? = update? && record != membership

    class Scope
      attr_reader :membership, :scope

      def initialize(membership, scope)
        @membership = membership
        @scope = scope
      end

      # Le lien et non le SIRET : deux organisations peuvent le partager.
      def resolve
        return scope.none unless membership.local_administrator?

        scope.where(organization_link_id: membership.organization_link_id)
      end
    end
  end
end
