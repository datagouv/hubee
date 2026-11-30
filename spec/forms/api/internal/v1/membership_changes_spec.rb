# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::MembershipChanges do
  let(:agent) { create(:agent) }

  # Le cas standard : un membre habilité sur un flux.
  def attach(role: "member", codes: ["CERTDC"], **organization)
    create(:membership, agent:, role:, organization_link: create(:organization_link, **organization)).tap do |membership|
      codes.each { create(:data_stream_access, membership:, data_stream_code: it) }
    end
  end

  # Comme le form d'agent : la liste telle que reçue, sur les rattachements préchargés de l'agent.
  def changes_of(raw)
    described_class.new(raw, Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id).memberships.to_a)
  end

  # Une création telle que reçue dans le JSON : un membre habilité sur un flux.
  def creation(overrides = {})
    {"siret" => "21750056000016", "insee_code" => "75056", "role" => "member", "data_stream_codes" => ["CERTDC"]}.merge(overrides)
  end

  # Les motifs de la liste sous :base, ceux de chaque élément sous sa position.
  def reasons_of(changes)
    changes.validate
    {base: changes.errors.details[:base], **changes.elements.each_with_index.to_h { |element, position| [position, element.errors.details] }}
      .reject { |_, reasons| reasons.blank? }
  end

  describe "#elements" do
    it "builds one form per element, of its kind, indexed like the request" do
      kept = attach
      removed = attach

      changes = changes_of([{"id" => kept.id, "role" => "local_administrator"}, {"id" => removed.id, "_destroy" => true}, creation, 42])

      expect(changes.elements.map(&:class)).to eq([
        API::Internal::V1::MembershipUpdate, API::Internal::V1::MembershipRemoval,
        API::Internal::V1::MembershipCreation, API::Internal::V1::MembershipRejection
      ])
      expect([changes.updates, changes.removals, changes.creations]).to eq([[changes.element(0)], [changes.element(1)], [changes.element(2)]])
      expect(changes.element(0)).to have_attributes(membership: kept, resulting_role: "local_administrator")
      expect(changes.element(1).membership).to eq(removed)
      expect(changes.element(2).organization_key).to eq(["21750056000016", "75056"])
      expect(changes.position(changes.element(2))).to eq(2)
    end

    it "changes nothing for an empty list" do
      attach

      changes = changes_of([])

      expect(changes.elements).to eq([])
      expect(changes).to be_valid
    end

    # Le rattachement résolu est un paramètre : une clé `membership` reçue ne prend pas sa place.
    it "reads the element as received, a membership key included, without taking it as the resolved membership" do
      membership = attach

      changes = changes_of([{"id" => membership.id, "membership" => {"id" => "x"}, "first_name" => "Alice"}])

      expect(changes.element(0).membership).to eq(membership)
      expect(changes).to be_valid
    end
  end

  describe "#valid?" do
    it "refuses memberships that is not a list, null included, and builds nothing" do
      attach

      ["x", {"id" => "x"}, 42, nil].each do |raw|
        changes = changes_of(raw)

        expect(reasons_of(changes)).to eq(base: [{error: :not_a_list}])
        expect(changes.elements).to eq([])
      end
    end

    it "refuses a list longer than the bound, without examining its elements" do
      attach
      too_many = Array.new(described_class::MAX_MEMBERSHIPS + 1) { |n| creation("role" => "x", "siret" => format("%014d", n)) }

      changes = changes_of(too_many)

      expect(reasons_of(changes)).to eq(base: [{error: :too_many, count: 50}])
      expect(changes.elements).to eq([])
      expect([changes.organizations_to_verify, changes.data_stream_codes_to_verify]).to eq([[], []])
    end

    it "accepts a list at the bound" do
      attach
      at_bound = Array.new(described_class::MAX_MEMBERSHIPS) { |n| creation("siret" => format("217500%08d", n)) }

      expect(changes_of(at_bound)).to be_valid
    end

    it "is invalid when one of its elements is" do
      membership = attach

      changes = changes_of([{"id" => membership.id, "role" => "x"}])

      expect(changes).to be_invalid
      expect(changes.errors.details).to eq(elements: [{error: :invalid}])
    end

    it "refuses an element that is not an object" do
      membership = attach

      changes = changes_of([{"id" => membership.id}, 42, "x", nil, [creation]])

      expect(reasons_of(changes)).to eq((1..4).to_h { [it, {base: [{error: :not_an_object}]}] })
    end

    it "refuses an id that is not a string" do
      attach

      [42, nil, ["x"]].each do |id|
        expect(reasons_of(changes_of([{"id" => id}]))).to eq(0 => {id: [{error: :invalid}]})
      end
    end

    it "refuses an id unknown among the memberships of the agent, without judging the rest of the element" do
      attach

      expect(reasons_of(changes_of([{"id" => SecureRandom.uuid, "role" => "x"}]))).to eq(0 => {id: [{error: :unknown}]})
    end

    it "refuses the id of a membership of another agent, as unknown, and resolves nothing of it" do
      attach
      foreign = create(:membership, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75056"))

      changes = changes_of([{"id" => foreign.id, "_destroy" => true}])

      expect(reasons_of(changes)).to eq(0 => {id: [{error: :unknown}]})
      expect(changes.removals).to eq([])
    end

    it "refuses the second occurrence of the same id, and ignores it" do
      membership = attach

      changes = changes_of([{"id" => membership.id, "job_title" => "Archiviste"}, {"id" => membership.id, "_destroy" => true}])

      expect(reasons_of(changes)).to eq(1 => {id: [{error: :duplicated}]})
      expect(changes.element(0).job_title).to eq("Archiviste")
      expect(changes.removals).to eq([])
    end

    it "refuses an unknown id cited twice as unknown twice" do
      attach
      unknown = SecureRandom.uuid

      expect(reasons_of(changes_of([{"id" => unknown}, {"id" => unknown}]))).to eq(0 => {id: [{error: :unknown}]}, 1 => {id: [{error: :unknown}]})
    end

    it "refuses the removal of the only membership" do
      membership = attach

      expect(reasons_of(changes_of([{"id" => membership.id, "_destroy" => true}]))).to eq(base: [{error: :at_least_one}])
    end

    it "refuses the removal of every membership, each by _destroy" do
      first = attach
      second = attach(role: "local_administrator", codes: [])

      changes = changes_of([{"id" => first.id, "_destroy" => true}, {"id" => second.id, "_destroy" => true}])

      expect(reasons_of(changes)).to eq(base: [{error: :at_least_one}])
    end

    it "accepts the removal of a membership while another one is kept, even uncited" do
      removed = attach
      attach

      expect(changes_of([{"id" => removed.id, "_destroy" => true}])).to be_valid
    end

    # L'état actuel n'est pas jugé : un rattachement qui ne tient plus une règle doit pouvoir être retiré.
    it "accepts the removal of a member without code, ignoring every other key of the element" do
      removed = attach(codes: [])
      attach

      changes = changes_of([{"id" => removed.id, "_destroy" => true, "role" => "x", "job_title" => 5, "siret" => "21750056000016"}])

      expect(changes).to be_valid
    end

    it "accepts the change of organization in one call: the old one removed, the new one created" do
      membership = attach(siret: "21750056000016", insee_code: "75056")

      changes = changes_of([{"id" => membership.id, "_destroy" => true}, creation("siret" => "21690123400019", "insee_code" => "69123")])

      expect(changes).to be_valid
      expect(changes.removals.map(&:membership)).to eq([membership])
      expect(changes.creations.map(&:organization_key)).to eq([["21690123400019", "69123"]])
    end

    it "frees the organization of a removed membership for a creation in the same list" do
      membership = attach(siret: "21750056000016", insee_code: "75056")

      expect(changes_of([creation, {"id" => membership.id, "_destroy" => true}])).to be_valid
    end

    it "refuses on its element the creation of an organization the agent keeps, even uncited" do
      attach(siret: "21750056000016", insee_code: "75056")

      expect(reasons_of(changes_of([creation]))).to eq(0 => {siret: [{error: :already_in_list}]})
    end

    it "refuses the second creation of the same organization" do
      attach

      expect(reasons_of(changes_of([creation, creation("role" => "local_administrator")]))).to eq(1 => {siret: [{error: :already_in_list}]})
    end

    it "refuses the creation under a SIRET the agent keeps with another insee_code" do
      attach(siret: "21750056000016", insee_code: "75056")

      expect(reasons_of(changes_of([creation("insee_code" => "75101")]))).to eq(0 => {insee_code: [{error: :siret_already_attached}]})
    end

    it "refuses the second creation under the same SIRET with another insee_code" do
      attach

      expect(reasons_of(changes_of([creation, creation("insee_code" => "75101")]))).to eq(1 => {insee_code: [{error: :siret_already_attached}]})
    end

    it "does not compare the organization of a creation whose SIRET or insee_code has its own reason" do
      attach(siret: "21750056000016", insee_code: "75056")

      changes = changes_of([creation("siret" => ""), creation("siret" => ""), creation("insee_code" => nil)])

      expect(reasons_of(changes)).to eq(
        0 => {siret: [{error: :blank}]},
        1 => {siret: [{error: :blank}]},
        2 => {insee_code: [{error: :blank}]}
      )
    end

    it "judges each element, leaving its reasons on its form" do
      membership = attach

      changes = changes_of([{"id" => membership.id, "role" => "x", "_destroy" => "yes"}, creation("siret" => "21690123400019", "data_stream_codes" => [])])

      expect(reasons_of(changes)).to eq(
        0 => {_destroy: [{error: :inclusion, value: "yes"}], role: [{error: :inclusion, value: "x"}]},
        1 => {data_stream_codes: [{error: :required_for_member}]}
      )
    end
  end

  describe "#organizations_to_verify" do
    it "lists each creation whose organization is valid, with its position" do
      membership = attach(siret: "21750056000016", insee_code: "75056")

      changes = changes_of([
        {"id" => membership.id, "job_title" => "Archiviste"},
        creation("siret" => "21690123400019", "insee_code" => "69123"),
        creation("siret" => "123"),
        creation,
        creation("siret" => "21130055300016", "insee_code" => "13055", "role" => "x")
      ]).tap(&:validate)

      expect(changes.organizations_to_verify).to eq([
        {siret: "21690123400019", insee_code: "69123", membership: 1},
        {siret: "21130055300016", insee_code: "13055", membership: 4}
      ])
    end
  end

  describe "#data_stream_codes_to_verify" do
    def codes(range) = range.map { format("CODE%03d", it) }

    it "lists each code to verify of each valid element, with its position" do
      kept = attach(codes: ["CERTDC"])
      removed = attach(codes: ["DECES"])
      malformed = attach

      changes = changes_of([
        {"id" => kept.id, "data_stream_codes" => ["CERTDC", "DECES", "NAISSANCE"]},
        {"id" => removed.id, "_destroy" => true},
        {"id" => malformed.id, "data_stream_codes" => ["CERTDC", "pas un code"]},
        creation("siret" => "21690123400019", "insee_code" => "69123", "data_stream_codes" => ["DECES"]),
        creation("data_stream_codes" => nil)
      ]).tap(&:validate)

      expect(changes.data_stream_codes_to_verify).to eq([
        {code: "DECES", membership: 0},
        {code: "NAISSANCE", membership: 0},
        {code: "DECES", membership: 3}
      ])
    end

    it "refuses a list whose distinct codes exceed the bound, and asks for none" do
      attach

      changes = changes_of([
        creation("siret" => "21690123400019", "insee_code" => "69123", "data_stream_codes" => codes(1..60)),
        creation("siret" => "21130055300016", "insee_code" => "13055", "data_stream_codes" => codes(61..120))
      ])

      expect(reasons_of(changes)).to eq(base: [{error: :too_many_data_stream_codes, count: 100}])
      expect(changes.data_stream_codes_to_verify).to eq([])
    end

    it "counts a code cited by several elements once" do
      attach
      shared = codes(1..100)

      changes = changes_of([
        creation("siret" => "21690123400019", "insee_code" => "69123", "data_stream_codes" => shared),
        creation("siret" => "21130055300016", "insee_code" => "13055", "data_stream_codes" => shared)
      ])

      expect(changes).to be_valid
      expect(changes.data_stream_codes_to_verify.size).to eq(200)
    end

    # Le motif de liste suffit à l'élément : ses codes ne coûtent aucun appel, ni ne pèsent dans la borne.
    it "leaves out the codes of an element that already has a list reason" do
      attach(siret: "21750056000016", insee_code: "75056")

      changes = changes_of([
        creation("siret" => "21690123400019", "insee_code" => "69123", "data_stream_codes" => codes(1..100)),
        creation("siret" => "21750056000016", "insee_code" => "75056", "data_stream_codes" => codes(101..150)),
        creation("siret" => "21750056000016", "insee_code" => "75101", "data_stream_codes" => codes(151..160)),
        creation("siret" => "21690123400019", "insee_code" => "69123", "data_stream_codes" => codes(161..170))
      ])

      expect(reasons_of(changes)).not_to include(:base)
      expect(changes.data_stream_codes_to_verify.map { it[:membership] }.uniq).to eq([0])
      expect(changes.data_stream_codes_to_verify.size).to eq(100)
    end
  end

  describe "#error_details" do
    it "words the reasons of the list under base and those of each element under its position" do
      kept = attach(siret: "21750056000016", insee_code: "75056")

      changes = changes_of([
        {"id" => kept.id, "_destroy" => true},
        {"id" => kept.id},
        {"id" => 42},
        {"id" => SecureRandom.uuid},
        42
      ]).tap(&:validate)

      expect(changes.error_details).to eq(
        "base" => ["doit contenir au moins un rattachement"],
        "1" => {id: ["désigne un rattachement déjà cité plus haut dans la liste"]},
        "2" => {id: ["doit être l'identifiant d'un rattachement, en chaîne de caractères"]},
        "3" => {id: ["ne désigne aucun rattachement de cet agent"]},
        "4" => {base: ["doit être un objet"]}
      )
    end

    it "words the reasons of the list itself" do
      attach

      expect([
        changes_of(nil).tap(&:validate).error_details,
        changes_of(Array.new(51) { creation }).tap(&:validate).error_details,
        changes_of(Array.new(2) { |n| creation("siret" => "2169012340001#{n}", "data_stream_codes" => Array.new(60) { "CODE#{n}#{it}" }) }).tap(&:validate).error_details
      ]).to eq([
        {"base" => ["doit être une liste de rattachements"]},
        {"base" => ["ne peut pas compter plus de 50 rattachements"]},
        {"base" => ["ne peut pas demander la vérification de plus de 100 codes de flux distincts"]}
      ])
    end

    it "words the reasons the list gives to its elements" do
      attach(siret: "21750056000016", insee_code: "75056")

      changes = changes_of([creation("insee_code" => "75101"), creation("siret" => "21690123400019", "insee_code" => "69123"), creation("siret" => "21690123400019", "insee_code" => "69123")]).tap(&:validate)

      expect(changes.error_details).to eq(
        "0" => {insee_code: ["diffère de celui d'un autre rattachement de la liste au même SIRET"]},
        "2" => {siret: ["déjà présent dans la liste"]}
      )
    end

    it "gives a reason added to an element form after the validation" do
      attach

      changes = changes_of([creation("siret" => "21690123400019", "insee_code" => "69123")]).tap(&:validate)
      changes.element(0).errors.add(:data_stream_codes, :unknown_data_stream, code: "CERTDC")

      expect(changes.error_details).to eq("0" => {data_stream_codes: ["contient un code de flux inconnu du référentiel : « CERTDC »"]})
    end

    it "is empty for a valid list" do
      membership = attach

      expect(changes_of([{"id" => membership.id, "job_title" => "Archiviste"}]).tap(&:validate).error_details).to eq({})
    end
  end

  describe "#element" do
    # Une étape qui vise une position sans élément a un défaut : la liste le dit en levant.
    it "raises on a position out of the list, negative included" do
      changes = changes_of([creation])

      [-1, 1].each do |position|
        expect { changes.element(position) }.to raise_error(ArgumentError, "aucun élément de rattachement à la position #{position}")
      end
    end
  end

  describe "#resolve" do
    def reloaded = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id).memberships.to_a

    it "judges an id whose membership vanished in between as unknown" do
      membership = attach
      attach
      changes = changes_of([{"id" => membership.id, "role" => "local_administrator"}])
      expect(changes).to be_valid

      membership.destroy!
      changes.resolve(reloaded)

      expect(reasons_of(changes)).to eq(0 => {id: [{error: :unknown}]})
      expect(changes.updates).to eq([])
    end

    it "rejudges against the memberships read again, and resolves each element on them" do
      membership = attach(codes: ["CERTDC"])
      changes = changes_of([{"id" => membership.id, "data_stream_codes" => []}, creation])
      expect(reasons_of(changes)).to eq(0 => {data_stream_codes: [{error: :required_for_member}]})

      membership.update!(role: "local_administrator")
      attach(siret: "21750056000016", insee_code: "75056")
      changes.resolve(reloaded)

      expect(changes.element(0).membership.role).to eq("local_administrator")
      expect(reasons_of(changes)).to eq(
        0 => {data_stream_codes: [{error: :grants_all_data_streams}]},
        1 => {siret: [{error: :already_in_list}]}
      )
    end
  end
end
