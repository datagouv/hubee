# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Attachments::Show::Download do
  let(:delivery) { build(:portail_delivery) }
  let(:attachment) { build(:portail_attachment) }
  let(:agent) { create(:agent, first_name: "Alice", last_name: "Martin", email: "alice@exemple.gouv.fr") }
  let(:membership) do
    build(:membership, agent: agent,
      organization_link: build(:organization_link, siret: "12345678901234", insee_code: "75056"))
  end

  def fetch(attachment: self.attachment, membership: self.membership)
    described_class.call(delivery: delivery, attachment: attachment, membership: membership)
  end

  # Les identifiants viennent de l'inventaire servi, jamais de l'URL. L'auteur vient de la session,
  # jamais d'un paramètre de requête : aucun agent ne peut tracer sous une autre identité.
  it "fetches the file of the piece within its delivery, signed by the agent of the session" do
    file = instance_double(Tempfile)
    expect(Portail::HubAPI::Attachments).to receive(:download).with(
      delivery: delivery, attachment: attachment,
      filename: "certificat.pdf", author: "Alice MARTIN", siret: "12345678901234", insee_code: "75056"
    ).and_return(file)

    result = fetch

    expect(result).to be_success
    expect(result.file).to be(file)
  end

  # L'émetteur du dossier lit l'auteur : sans nom, on n'écrit pas, donc on ne remet rien. Jamais
  # l'adresse en repli — elle serait publiée chez lui.
  it "serves nothing, and asks nothing of the upstream, for an agent without a name" do
    nameless = build(:membership, agent: create(:agent, first_name: nil, last_name: nil),
      organization_link: build(:organization_link))
    expect(Portail::HubAPI::Attachments).not_to receive(:download)

    result = fetch(membership: nameless)

    expect(result).to be_failure
    expect(result.error).to eq(:unknown_author)
  end

  # `hash_including` dans les trois exemples qui suivent : le hash complet est éprouvé par
  # l'exemple ci-dessus, et chacun n'isole que la dimension qu'il fait varier.
  #
  # La trace porte le nom BRUT : la lecture V1 apparie l'événement à la pièce par égalité stricte.
  # Le nom assaini reste réservé au fichier posé sur le disque de l'agent.
  it "traces the filename as the partner wrote it, never the sanitised one" do
    raw = build(:portail_attachment, filename: "..\\rap\r\nport.pdf")
    expect(Portail::HubAPI::Attachments).to receive(:download)
      .with(hash_including(filename: "..\\rap\r\nport.pdf")).and_return(instance_double(Tempfile))

    expect(fetch(attachment: raw)).to be_success
  end

  # Anomalie de données amont : le téléchargement aboutit, donc le journal seul, sans signalement.
  # La ligne d'historique ne s'appariera alors à aucune pièce, conséquence connue.
  it "traces a nameless piece under the shared fallback, logged as a warning" do
    nameless = build(:portail_attachment, filename: "")
    expect(Portail::HubAPI::Attachments).to receive(:download)
      .with(hash_including(filename: "piece")).and_return(instance_double(Tempfile))

    events = capture_semantic_logger_events { fetch(attachment: nameless) }

    expect(events).to include(be_a_semantic_logger_event(
      level: :warn, message: "Pièce sans nom tracée sous un nom de repli",
      payload_includes: {
        delivery_id: "94b1b09d-b47f-4480-9b48-93b8b36108f2", id: "a1111111-1111-1111-1111-111111111111"
      }
    ))
  end

  # La trace amont atteste que le PORTAIL a retiré le fichier ; cette ligne-ci, que cet agent l'a
  # demandé. L'identifiant, pas le nom : le portail tourne sans donnée personnelle dans sa
  # supervision.
  it "logs a successful retrieval with the agent, the delivery and the piece" do
    expect(Portail::HubAPI::Attachments).to receive(:download).and_return(instance_double(Tempfile))

    events = capture_semantic_logger_events { fetch }

    expect(events).to include(be_a_semantic_logger_event(
      level: :info, message: "Pièce récupérée",
      payload_includes: {
        delivery_id: "94b1b09d-b47f-4480-9b48-93b8b36108f2", id: "a1111111-1111-1111-1111-111111111111",
        agent_id: agent.id
      }
    ))
  end

  # État durable du dossier, pas incident : avertissement au journal, jamais de signalement, et une
  # issue à part — l'agent ne voit pas la même page selon la cause.
  it "fails as event limit reached, logged as a warning, when the upstream history is saturated" do
    expect(Portail::HubAPI::Attachments).to receive(:download)
      .and_raise(Portail::HubAPI::EventLimitReached)

    result = nil
    events = capture_semantic_logger_events { result = fetch }

    expect(result).to be_failure
    expect(result.error).to eq(:event_limit_reached)
    expect(events).to include(be_a_semantic_logger_event(
      level: :warn, message: "Historique du télédossier saturé",
      payload_includes: {
        delivery_id: "94b1b09d-b47f-4480-9b48-93b8b36108f2", id: "a1111111-1111-1111-1111-111111111111"
      }
    ))
  end

  # L'inventaire disait reçue, l'amont ne la sert plus : l'inventaire a vieilli.
  it "fails as not found, logged under its own reason, when the upstream no longer serves the piece" do
    expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::NotFound)

    result = nil
    events = capture_semantic_logger_events { result = fetch }

    expect(result).to be_failure
    expect(result.error).to eq(:not_found)
    expect(events).to include(be_a_semantic_logger_event(
      level: :info, message: "Pièce non livrable",
      payload_includes: {
        delivery_id: "94b1b09d-b47f-4480-9b48-93b8b36108f2", id: "a1111111-1111-1111-1111-111111111111",
        reason: :gone_upstream
      }
    ))
  end

  # L'amont a répondu sans les octets, sans dire si la pièce est purgée ou son stockage en panne :
  # une issue à part, ni la panne ni l'absence. Déjà journalisé par la frontière : avertissement.
  it "fails as content unavailable, logged as a warning, when the upstream serves no content" do
    expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::ContentUnavailable)

    result = nil
    events = capture_semantic_logger_events { result = fetch }

    expect(result).to be_failure
    expect(result.error).to eq(:content_unavailable)
    expect(events).to include(be_a_semantic_logger_event(
      level: :warn, message: "Pièce non remise",
      payload_includes: {
        delivery_id: "94b1b09d-b47f-4480-9b48-93b8b36108f2", id: "a1111111-1111-1111-1111-111111111111",
        reason: :content_unavailable
      }
    ))
  end

  # Le disque du portail, pas l'amont : personne d'autre ne le signale, et l'agent voit la page de
  # la panne plutôt qu'une erreur serveur.
  it "fails as unavailable, reported and logged, when the disk of the portal is full" do
    expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Errno::ENOSPC)
    expect(Rails.error).to receive(:report).with(an_instance_of(Errno::ENOSPC), handled: true)

    result = nil
    events = capture_semantic_logger_events { result = fetch }

    expect(result).to be_failure
    expect(result.error).to eq(:unavailable)
    expect(events).to include(be_a_semantic_logger_event(
      level: :error, message: "Pièce indisponible",
      payload_includes: {
        delivery_id: "94b1b09d-b47f-4480-9b48-93b8b36108f2", id: "a1111111-1111-1111-1111-111111111111",
        error: "Errno::ENOSPC"
      }
    ))
  end

  # La panne est déjà signalée par la frontière : ici, seulement le journal et l'échec.
  it "fails as unavailable, logged, when the upstream raises Unavailable" do
    expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::Unavailable)

    result = nil
    events = capture_semantic_logger_events { result = fetch }

    expect(result).to be_failure
    expect(result.error).to eq(:unavailable)
    expect(events).to include(be_a_semantic_logger_event(
      level: :error, message: "Pièce indisponible",
      payload_includes: {
        delivery_id: "94b1b09d-b47f-4480-9b48-93b8b36108f2", id: "a1111111-1111-1111-1111-111111111111",
        error: "Portail::HubAPI::Unavailable"
      }
    ))
  end
end
