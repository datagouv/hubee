# frozen_string_literal: true

require "rails_helper"

# La frontière avec la gem pour le contenu des pièces : les octets ET la trace de leur
# récupération, sous un seul nom. Succès, « non trouvé » et saturation s'éprouvent de bout en bout
# contre le FakeClient ; le contenu non servi et la panne, qu'il ne sait pas produire faute de
# stockage, par bouchon de classe.
RSpec.describe Portail::HubAPI::Attachments do
  let(:delivery_id) { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }
  let(:attachment_id) { "b7e3c2a0-5d1f-4c8e-9a6b-3f2e1d0c9b8a" }
  # Ce que la trace porte, et l'agent que la ligne de suivi d'une pièce nomme, invariables d'un
  # exemple à l'autre : seuls les exemples qui les éprouvent citent ces valeurs.
  let(:trace) do
    {filename: "certificat.pdf", author: "Alice Martin", siret: "12345678901234", insee_code: "75056", agent_id: 42}
  end

  def events_path = "#{HubApiV1::Case::PATH}/#{delivery_id}/events"

  def causes_of(error) = error.cause ? [error.cause.class, *causes_of(error.cause)] : []

  # Les rapports de tous les fils : le collecteur de Rails ne voit que celui de l'exemple.
  def error_reports
    reports = Queue.new
    subscriber = Struct.new(:reports) { def report(error, context:, **) = reports << [error, context] }.new(reports)
    Rails.error.subscribe(subscriber)
    yield
    Array.new(reports.size) { reports.pop }
  ensure
    Rails.error.unsubscribe(subscriber)
  end

  # Les octets que le fake et les bouchons servent par défaut pour cette pièce, de la taille que
  # la factory annonce.
  def served_body(id = attachment_id) = attachment_body_for(build_v2_attachment(id: id))

  # Un dossier que le fake sert vraiment, avec les pièces demandées dedans — et servi à
  # l'organisation qui trace : le verbe d'écriture rejoue cette borne avant d'écrire.
  def add_served_case(client, attachment_ids = [attachment_id])
    client.add_case(build_v2_delivery(id: delivery_id,
      recipient: build_v2_recipient(siret: trace[:siret], code_insee: trace[:insee_code]),
      data_package: build_v2_data_package(attachments: attachment_ids.map { |id| build_v2_attachment(id: id) })))
  end

  # Aucune exception de la gem ne doit survivre à cette couche. Seule la panne est signalée : un
  # robot qui balaie des adresses ne doit pas noyer la supervision.
  content_errors = {
    "an attachment the upstream does not serve" => {
      raised: HubApiV1::V2::AttachmentNotFoundError, translated: Portail::HubAPI::NotFound, reported: false
    },
    "an identifier the upstream refuses" => {
      raised: HubApiV1::V2::InvalidArgumentError, translated: Portail::HubAPI::InvalidRequest, reported: false
    },
    "a content the upstream could not serve" => {
      raised: HubApiV1::V2::AttachmentUnavailableError, translated: Portail::HubAPI::ContentUnavailable,
      reported: false
    },
    # Le compte du portail n'est pas autorisé sur la route : un incident d'exploitation, pas une
    # situation à expliquer à l'agent.
    "a configuration refusal" => {
      raised: HubApiV1::Client::ForbiddenError, translated: Portail::HubAPI::Unavailable, reported: true
    },
    "a transport failure" => {
      raised: HubApiV1::Client::Error, translated: Portail::HubAPI::Unavailable, reported: true
    },
    "an upstream error of any other family" => {
      raised: HubApiV1::Error, translated: Portail::HubAPI::Unavailable, reported: true
    }
  }

  # L'écriture a son propre rescue, et ses propres refus : ce qui survient APRÈS les octets se
  # traduit comme ce qui survient avant, sans quoi une panne de la trace passerait pour un fichier
  # absent.
  trace_errors = {
    "a delivery whose history is full" => {
      raised: HubApiV1::V2::DeliveryEventLimitReachedError,
      translated: Portail::HubAPI::EventLimitReached, reported: false
    },
    # La garde de périmètre que le verbe rejoue avant d'écrire : le dossier a disparu, ou n'a
    # jamais été celui de cette organisation.
    "a delivery the upstream refuses to serve" => {
      raised: HubApiV1::V2::DeliveryNotFoundError, translated: Portail::HubAPI::NotFound, reported: false
    },
    "a trace the upstream refuses before any call" => {
      raised: HubApiV1::V2::InvalidArgumentError, translated: Portail::HubAPI::InvalidRequest, reported: false
    },
    "a transport failure on the write" => {
      raised: HubApiV1::Client::Error, translated: Portail::HubAPI::Unavailable, reported: true
    }
  }

  describe ".download" do
    let(:attachment) { build(:portail_attachment, id: attachment_id) }
    let(:delivery) { build(:portail_delivery, id: delivery_id, attachments: [attachment]) }

    def download_line(events) = events.find { it.message == "Téléchargement de pièce" }

    def identifiers = {delivery_id: delivery_id, attachment_id: attachment_id, agent_id: 42}

    def cut = HubApiV1::Client::TransferInterruptedError.new("Transfer interrupted")

    # Aucun fil lecteur ne survit à un exemple, quelle qu'en soit l'issue.
    after { expect(relay_threads).to be_empty }

    # Des octets qui ne sont pas de l'UTF-8 valide : un ré-encodage en route se verrait.
    it "relays the bytes of the attachment untouched, announcing the size of the inventory" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      body = "%PDF-1.7\n\xFF\xFE\x00binaire".b
      client.add_attachment_content(attachment_id: attachment_id, body: body)
      piece = build(:portail_attachment, id: attachment_id, byte_size: body.bytesize)

      relay = described_class.download(delivery: delivery, attachment: piece, **trace, client: client)

      expect(relay.size).to eq(body.bytesize)
      expect(chunks_sent_by(relay).join).to eq(body)
    ensure
      relay&.close
    end

    # La pièce n'est jamais entière en mémoire : chaque bloc part sur le disque dès son arrivée,
    # dans un fichier sans nom que la fermeture du relais libère.
    it "buffers each block in an unnamed file as it arrives, released at the closing" do
      client = HubApiV1::Testing::FakeClient.new(download_chunk_size: 400)
      add_served_case(client)
      written = []
      files = []
      expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
        new.call(*args, **options).tap do |file|
          files << file
          expect(file).to receive(:write).exactly(3).times.and_wrap_original { |write, block| written << write.call(block) }
        end
      end

      relay = described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      expect(files.first.path).to be_nil
      chunks_sent_by(relay)
      relay.close

      expect(written).to eq([400, 400, 224])
      expect(files).to contain_exactly(be_released)
    end

    # Le cœur du ticket : l'agent reçoit le premier bloc pendant que l'amont sert encore la suite,
    # et la trace est déjà écrite quand il part.
    it "hands the first block over, traced, before the upstream has served the rest" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      body = served_body
      upstream = pace_upstream(client, body.byteslice(0, 512))
      traced_at_first_block = nil

      relay = described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      chunks = chunks_sent_by(relay) do |sent|
        next unless sent.one?

        traced_at_first_block = client.requests_to(events_path).any?
        upstream.push(body.byteslice(512, 512), :end)
      end

      expect(chunks).to eq([body.byteslice(0, 512), body.byteslice(512, 512)])
      expect(traced_at_first_block).to be(true)
    ensure
      relay&.close
    end

    # Toute la pièce est arrivée, mais l'amont n'a pas encore dit qu'il avait fini : le dernier bloc
    # attend, une coupure pourrait encore survenir.
    it "holds the last block back until the upstream has finished" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      body = served_body
      upstream = pace_upstream(client, body.byteslice(0, 512))
      finisher = nil
      finished_before_last_block = nil

      relay = described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      body_thread = Thread.current
      chunks_sent_by(relay) do |sent|
        if sent.one?
          upstream.push(body.byteslice(512, 512))
          finisher = Thread.new do
            upstream.wait_until_delivered(2)
            wait_until_blocked(body_thread)
            upstream.push(:end)
          end
        else
          finished_before_last_block = upstream.served?
        end
      end

      expect(finished_before_last_block).to be(true)
    ensure
      finisher&.join
      relay&.close
    end

    it "never hands the last block over when the upstream cuts after having served it" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      body = served_body
      upstream = pace_upstream(client, body.byteslice(0, 512))
      expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
        handled: true, context: hash_including(reason: :transfer_interrupted, received_size: 1024))
      finisher = nil
      chunks = []

      relay = described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      body_thread = Thread.current
      expect {
        relay.each do |chunk|
          chunks << chunk
          upstream.push(body.byteslice(512, 512))
          finisher = Thread.new do
            upstream.wait_until_delivered(2)
            wait_until_blocked(body_thread)
            upstream.push(cut)
          end
        end
      }.to raise_error(Portail::HubAPI::AttachmentRelay::Interrupted)

      expect(chunks).to eq([body.byteslice(0, 512)])
    ensure
      finisher&.join
      relay&.close
    end

    # Un agent lent ou un navigateur qui cale ne ralentit pas la lecture : Tomcat couperait un
    # lecteur muet après 60 s.
    it "reads the upstream to the end without waiting for the agent" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      body = served_body
      upstream = pace_upstream(client, body.byteslice(0, 512), body.byteslice(512, 512), :end)

      relay = described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      upstream.wait_until_served

      expect(chunks_sent_by(relay).join).to eq(body)
    ensure
      relay&.close
    end

    # L'invariant du chantier : la pièce part ET l'historique du dossier a gagné la trace. Il
    # s'éprouve contre le fake, pas par bouchon — c'est l'écriture réelle qui compte.
    it "records the retrieval in the history of the delivery" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close

      history = HubApiV1::V2::Delivery.find(id: delivery_id, siret: trace[:siret],
        code_insee: trace[:insee_code], client: client).events
      expect(history.last).to have_attributes(event_type: :"attachment.downloaded",
        content: "certificat.pdf", author: "Alice Martin")
    end

    # Hash complet : un paramètre inattendu doit se voir.
    it "sends the portal vocabulary as the upstream keywords" do
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::V2::Attachment).to receive(:download).with(
        delivery_id: delivery_id, id: attachment_id, client: client
      ).and_yield(served_body)
      # `notify: false` est une décision, pas un défaut hérité : elle se lit au site d'appel.
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).with(
        id: delivery_id, filename: "certificat.pdf", author: "Alice Martin",
        siret: "12345678901234", code_insee: "75056", notify: false, client: client
      ).and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close
    end

    it "hands the gem its shared client when none is injected" do
      shared = use_hub_api_fake_client
      expect(HubApiV1::V2::Attachment).to receive(:download).with(
        delivery_id: delivery_id, id: attachment_id, client: shared
      ).and_yield(served_body)
      # `hash_including` : le hash complet est éprouvé par l'exemple précédent ; celui-ci ne porte
      # que sur le client servi par défaut.
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download)
        .with(hash_including(client: shared)).and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace).close
    end

    # hub-api refuse tout événement à un télédossier qui en compte 57 : le portail le sait sans lire
    # la pièce. Les événements comptés sont ceux que le détail affiche.
    it "refuses a delivery whose history holds 57 events before any upstream call or file, logged" do
      client = HubApiV1::Testing::FakeClient.new
      full = build(:portail_delivery, id: delivery_id, attachments: [attachment],
        events: build_list(:portail_event, 57))
      expect(Tempfile).not_to receive(:new)
      expect(Rails.error).not_to receive(:report)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: full, attachment: attachment, **trace, client: client)
        }.to raise_error(Portail::HubAPI::EventLimitReached)
      end

      expect(client.requests).to be_empty
      expect(download_line(events).payload).to match(**identifiers, outcome: :refused,
        reason: :event_limit_reached, stage: :precheck, size: 1024, received: 0, sent: 0, elapsed_ms: an_instance_of(Integer))
    end

    # En deçà, la trace reste l'arbitre : un SI déposant peut écrire entre la lecture et le clic.
    it "reads and traces a piece of a delivery whose history holds 56 events" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      nearly_full = build(:portail_delivery, id: delivery_id, attachments: [attachment],
        events: build_list(:portail_event, 56))

      described_class.download(delivery: nearly_full, attachment: attachment, **trace, client: client).close

      expect(client.requests_to(events_path)).not_to be_empty
    end

    # « Pas de trace, pas de pièce » : l'historique s'est rempli entre la lecture du détail et le
    # clic. La lecture déjà lancée s'arrête, rien ne part. État durable, pas un incident.
    it "stops reading, serves nothing and closes the file when the trace is refused" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      client.saturate_case(delivery_id)
      upstream = pace_upstream(client, served_body.byteslice(0, 512))
      files = watch_tempfiles
      expect(Rails.error).not_to receive(:report)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        }.to raise_error(Portail::HubAPI::EventLimitReached)
      end

      expect(upstream).to be_abandoned
      expect(files).to contain_exactly(be_released)
      expect(download_line(events).payload).to match(**identifiers, outcome: :refused,
        reason: :event_limit_reached, stage: :trace, size: 1024, received: 512, sent: 0,
        first_block_ms: an_instance_of(Integer), elapsed_ms: an_instance_of(Integer))
    end

    # L'ordre est le contrat : sans octets, rien à tracer — une pièce que l'amont ne sert pas ne
    # doit pas consommer un des emplacements d'événements du dossier.
    it "writes no trace and closes the file when the content itself could not be served" do
      use_hub_api_fake_client
      stub_hub_api_v2_attachment_unavailable(attachment_id)
      files = watch_tempfiles
      expect(HubApiV1::V2::Delivery).not_to receive(:record_attachment_download)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
      end

      expect(files).to contain_exactly(be_released)
      expect(download_line(events).payload).to include(outcome: :refused, reason: :content_unavailable,
        stage: :upstream, received: 0, sent: 0)
    end

    # Un fichier vide attend 0 octet : il est entier.
    it "relays an empty piece, traced, for a piece announced and received empty" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      client.add_attachment_content(attachment_id: attachment_id, body: "")
      empty = build(:portail_attachment, id: attachment_id, byte_size: 0)

      relay = described_class.download(delivery: delivery, attachment: empty, **trace, client: client)

      expect(chunks_sent_by(relay)).to be_empty
      expect(client.requests_to(events_path)).not_to be_empty
    ensure
      relay&.close
    end

    # Une coupure avant le premier bloc : rien n'est parti, l'agent voit la page d'erreur. Ni
    # l'agent, ni le nom de la pièce, ni message d'erreur au journal.
    it "raises IncompleteContent for a transfer cut before the first block, reported and logged, untraced" do
      client = HubApiV1::Testing::FakeClient.new(download_chunk_size: 256)
      add_served_case(client)
      client.interrupt_next_download(after_bytes: 0)
      files = watch_tempfiles
      details = {delivery_id: delivery_id, attachment_id: attachment_id, reason: :transfer_interrupted,
                 expected_size: 1024, received_size: 0, cause: "HubApiV1::Client::TransferInterruptedError"}
      # Lue au signalement : le `raise` qui suit attacherait sinon la cause au même objet.
      reported_chain = nil
      expect(Rails.error).to receive(:report)
        .with(an_instance_of(Portail::HubAPI::IncompleteContent), handled: true, context: details) do
          reported_chain = causes_of(it)
        end

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        }.to raise_error(Portail::HubAPI::IncompleteContent, "transfer_interrupted")
      end

      expect(reported_chain).to eq([HubApiV1::V2::AttachmentTransferInterruptedError,
        HubApiV1::Client::TransferInterruptedError])
      expect(events).to include(be_a_semantic_logger_event(
        level: :warn, message: "Pièce reçue incomplète", payload: details
      ))
      expect(download_line(events).payload).to include(outcome: :refused, reason: :transfer_interrupted,
        stage: :upstream)
      expect(client.requests_to(events_path)).to be_empty
      expect(files).to contain_exactly(be_released)
    end

    # Sans taille, pas de Content-Length : une coupure ne se verrait pas chez l'agent. Refusée avant
    # toute lecture, et signalée comme l'était la pièce reçue d'une autre taille.
    {"a size the inventory does not give" => nil, "a negative size" => -1}.each do |situation, byte_size|
      it "raises IncompleteContent for #{situation} before any upstream call or file, reported" do
        client = HubApiV1::Testing::FakeClient.new
        announced = build(:portail_attachment, id: attachment_id, byte_size: byte_size)
        expect(Tempfile).not_to receive(:new)
        expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
          handled: true, context: {delivery_id: delivery_id, attachment_id: attachment_id, reason: :size_mismatch,
                                   expected_size: byte_size, received_size: 0})

        events = capture_semantic_logger_events do
          expect {
            described_class.download(delivery: delivery, attachment: announced, **trace, client: client)
          }.to raise_error(Portail::HubAPI::IncompleteContent, "size_mismatch")
        end

        expect(client.requests).to be_empty
        expect(download_line(events).payload).to include(outcome: :refused, reason: :size_mismatch, stage: :precheck)
      end
    end

    it "names the network error at the end of the chain as the cause of a cut, logged and reported" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      expect(client).to receive(:get_binary) do
        raise HubApiV1::Client::TransferInterruptedError, "Transfer interrupted", cause: Net::ReadTimeout.new
      end
      details = {delivery_id: delivery_id, attachment_id: attachment_id, reason: :transfer_interrupted,
                 expected_size: 1024, received_size: 0, cause: "Net::ReadTimeout"}
      expect(Rails.error).to receive(:report)
        .with(an_instance_of(Portail::HubAPI::IncompleteContent), handled: true, context: details)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        }.to raise_error(Portail::HubAPI::IncompleteContent) { |error|
          expect(causes_of(error)).to eq([HubApiV1::V2::AttachmentTransferInterruptedError,
            HubApiV1::Client::TransferInterruptedError, Net::ReadTimeout])
        }
      end

      expect(events).to include(be_a_semantic_logger_event(
        level: :warn, message: "Pièce reçue incomplète", payload: details
      ))
    end

    # Après le premier octet, plus de page possible : le corps lève une IOError, que Puma prend pour
    # une connexion perdue. Le navigateur reçoit moins que le Content-Length annoncé, donc un échec.
    # Le dernier bloc attend la fin de l'amont : une coupure après le dernier octet, ou un amont plus
    # long que l'annonce, n'est jamais remise comme entière. La trace, écrite avant, reste.
    {
      "a cut in the middle" => {rest: ->(body, cut) { [cut] }, reason: :transfer_interrupted, received: 512, buffered: 512},
      "a cut after the last byte" => {rest: ->(body, cut) { [body.byteslice(512, 512), cut] },
                                      reason: :transfer_interrupted, received: 1024, buffered: 1024},
      "more bytes than announced" => {rest: ->(body, _) { [body.byteslice(512, 512), "x" * 256, :end] },
                                      reason: :size_mismatch, received: 1280, buffered: 1024},
      "fewer bytes than announced, then a clean end" => {rest: ->(*) { [:end] }, reason: :size_mismatch,
                                                         received: 512, buffered: 512}
    }.each do |situation, failure|
      it "raises an IOError after the first block for #{situation}, reported, traced, the file closed" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client)
        body = served_body
        upstream = pace_upstream(client, body.byteslice(0, 512))
        files = watch_tempfiles
        context = {delivery_id: delivery_id, attachment_id: attachment_id, reason: failure[:reason],
                   expected_size: 1024, received_size: failure[:received]}
        context[:cause] = "HubApiV1::Client::TransferInterruptedError" if failure[:reason] == :transfer_interrupted
        expect(Rails.error).to receive(:report)
          .with(an_instance_of(Portail::HubAPI::IncompleteContent), handled: true, context: context)
        chunks = []

        events = capture_semantic_logger_events do
          relay = described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
          expect {
            relay.each do |chunk|
              chunks << chunk
              upstream.push(*failure[:rest].call(body, cut))
            end
          }.to raise_error(Portail::HubAPI::AttachmentRelay::Interrupted) { |error|
            expect(error).to be_an(IOError)
            expect(error.cause).to be_a(Portail::HubAPI::IncompleteContent)
          }
          relay.close
        end

        expect(chunks).to eq([body.byteslice(0, 512)])
        expect(client.requests_to(events_path)).not_to be_empty
        expect(files).to contain_exactly(be_released)
        expect(download_line(events)).to be_a_semantic_logger_event(level: :warn, message: "Téléchargement de pièce")
        expect(download_line(events).payload).to match(**identifiers, outcome: :upstream_cut,
          reason: failure[:reason], size: 1024, received: failure[:buffered], sent: 512,
          first_block_ms: an_instance_of(Integer), elapsed_ms: an_instance_of(Integer))
      end
    end

    # L'agent ferme l'onglet ou perd le réseau : Puma ne peut plus écrire. La lecture amont n'a
    # plus de destinataire, elle s'arrête au lieu de courir jusqu'au bout.
    it "stops reading the upstream, ends the reader and closes the file when the agent leaves" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      upstream = pace_upstream(client, served_body.byteslice(0, 512))
      files = watch_tempfiles
      expect(Rails.error).not_to receive(:report)

      events = capture_semantic_logger_events do
        relay = described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        expect { relay.each { raise Errno::EPIPE } }.to raise_error(Errno::EPIPE)
        relay.close
      end

      expect(upstream).to be_abandoned
      expect(files).to contain_exactly(be_released)
      expect(download_line(events)).to be_a_semantic_logger_event(level: :info, message: "Téléchargement de pièce")
      expect(download_line(events).payload).to match(**identifiers, outcome: :agent_gone, size: 1024,
        received: 512, sent: 0, first_block_ms: an_instance_of(Integer), elapsed_ms: an_instance_of(Integer))
    end

    # Puma n'a pas pu écrire les en-têtes, ou une erreur a suivi l'action : le corps n'est jamais lu.
    it "logs an agent gone before sending when the relay is closed unread" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)

      events = capture_semantic_logger_events do
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close
      end

      expect(download_line(events).payload).to include(outcome: :agent_gone, reason: :before_sending, sent: 0)
    end

    # Le disque du portail, pas l'amont : personne d'autre ne le signale.
    it "raises an IOError, reported, when the disk fills up during the sending" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      body = served_body
      upstream = pace_upstream(client, body.byteslice(0, 512))
      writes = 0
      expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
        new.call(*args, **options).tap do |file|
          expect(file).to receive(:write).twice.and_wrap_original do |write, block|
            ((writes += 1) == 2) ? raise(Errno::ENOSPC) : write.call(block)
          end
        end
      end
      # Le corps est lu après la sortie du middleware de Sentry : l'identifiant de la requête y supplée.
      expect(Rails.error).to receive(:report)
        .with(an_instance_of(Errno::ENOSPC), handled: true, context: {request_id: "requete-1"})

      events = capture_semantic_logger_events do
        relay = SemanticLogger.named_tagged(request_id: "requete-1") do
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        end
        expect {
          relay.each { upstream.push(body.byteslice(512, 512)) }
        }.to raise_error(Portail::HubAPI::AttachmentRelay::Interrupted)
        relay.close
      end

      expect(download_line(events)).to be_a_semantic_logger_event(level: :error, message: "Téléchargement de pièce")
      expect(download_line(events).payload).to include(outcome: :failed, reason: "Errno::ENOSPC", sent: 512)
    end

    # Le corps et le fil lecteur courent hors du middleware qui pose les tags : ils les reprennent
    # pour que la ligne se rattache à sa requête.
    it "logs the delivered download, and what the reader finds, under the tags of the request" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)

      events = capture_semantic_logger_events do
        relay = SemanticLogger.named_tagged(request_id: "requete-1") do
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        end
        chunks_sent_by(relay)
        relay.close
      end

      expect(download_line(events)).to be_a_semantic_logger_event(level: :info, message: "Téléchargement de pièce",
        named_tags: {request_id: "requete-1"})
      expect(download_line(events).payload).to match(**identifiers, outcome: :delivered, size: 1024,
        received: 1024, sent: 1024, first_block_ms: an_instance_of(Integer), elapsed_ms: an_instance_of(Integer))
    end

    it "logs the incomplete content found by the reader under the tags of the request" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      client.interrupt_next_download(after_bytes: 0)

      events = capture_semantic_logger_events do
        SemanticLogger.named_tagged(request_id: "requete-1") do
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        rescue Portail::HubAPI::IncompleteContent
          nil
        end
      end

      expect(events).to include(be_a_semantic_logger_event(message: "Pièce reçue incomplète",
        named_tags: {request_id: "requete-1"}))
    end

    # Le fil lecteur court hors du middleware de Sentry : l'identifiant de la requête y supplée.
    it "reports what the reader finds with the identifier of the request" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      client.interrupt_next_download(after_bytes: 0)

      reports = error_reports do
        SemanticLogger.named_tagged(request_id: "requete-1") do
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        rescue Portail::HubAPI::IncompleteContent
          nil
        end
      end

      expect(reports).to contain_exactly([an_instance_of(Portail::HubAPI::IncompleteContent),
        include(request_id: "requete-1", reason: :transfer_interrupted)])
    end

    it "lets a full disk at the creation of the file through, before any call" do
      client = HubApiV1::Testing::FakeClient.new
      expect(Tempfile).to receive(:new).and_raise(Errno::ENOSPC)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        }.to raise_error(Errno::ENOSPC)
      end
      expect(client.requests).to be_empty
      expect(download_line(events).payload).to include(outcome: :refused, reason: "Errno::ENOSPC", stage: :upstream)
    end

    it "lets an error in building the relay through as is" do
      expect(Portail::HubAPI::AttachmentRelay).to receive(:new).and_raise(ArgumentError, "relay")

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace,
          client: HubApiV1::Testing::FakeClient.new)
      }.to raise_error(ArgumentError, "relay")
    end

    # Une erreur qui n'est pas de la gem (disque plein…) remonte telle quelle, sans trace.
    it "closes the file and writes no trace when writing the first block fails" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      files = []
      expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
        new.call(*args, **options).tap do |file|
          expect(file).to receive(:write).and_raise(Errno::ENOSPC)
          files << file
        end
      end

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      }.to raise_error(Errno::ENOSPC)
      expect(client.requests_to(events_path)).to be_empty
      expect(files).to contain_exactly(be_released)
    end

    # Rien n'est bouchonné : c'est le vrai « non trouvé » de l'amont qui doit se produire. Le
    # journal, au message stable, porte ce qui situe la pièce et rien d'autre.
    it "lets an attachment the delivery does not carry reach the upstream refusal, logged, unreported" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      missing_id = "c9d8e7f6-1a2b-4c3d-8e4f-5a6b7c8d9e0f"
      expect(Rails.error).not_to receive(:report)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: build(:portail_attachment, id: missing_id),
            **trace, client: client)
        }.to raise_error(Portail::HubAPI::NotFound)
      end

      expect(events).to include(be_a_semantic_logger_event(level: :warn, message: "Pièce introuvable chez l'amont",
        payload: {delivery_id: delivery_id, attachment_id: missing_id}))
    end

    it "lets an identifier that is not a UUID reach the upstream refusal before any call" do
      client = HubApiV1::Testing::FakeClient.new

      expect {
        described_class.download(delivery: delivery, attachment: build(:portail_attachment, id: ".."),
          **trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests).to be_empty
    end

    # Le seul signal d'une panne de la route de contenu, que l'amont confond avec une pièce
    # purgée : une ligne au message stable, comptable en agrégat, sans rapport d'erreur.
    it "logs an unserved content with what locates it, unreported" do
      use_hub_api_fake_client
      stub_hub_api_v2_attachment_unavailable(attachment_id)
      expect(Rails.error).not_to receive(:report)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
      end

      expect(events).to include(be_a_semantic_logger_event(level: :warn,
        message: "Contenu de pièce non servi par l'amont", payload: {delivery_id: delivery_id, attachment_id: attachment_id}))
    end

    content_errors.each do |situation, error|
      it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}" do
        use_hub_api_fake_client
        expect(HubApiV1::V2::Attachment).to receive(:download).and_raise(error[:raised])
        if error[:reported]
          expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
        else
          expect(Rails.error).not_to receive(:report)
        end

        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(error[:translated])
      end
    end

    trace_errors.each do |situation, error|
      it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}, the file closed" do
        use_hub_api_fake_client
        files = watch_tempfiles
        expect(HubApiV1::V2::Attachment).to receive(:download).and_yield(served_body)
        expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).and_raise(error[:raised])
        if error[:reported]
          expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
        else
          expect(Rails.error).not_to receive(:report)
        end

        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(error[:translated])
        expect(files).to contain_exactly(be_released)
      end
    end
  end

  describe ".download, for an attachment added by an event" do
    let(:event_id) { "e2222222-2222-2222-2222-222222222222" }
    let(:attachment) { build(:portail_attachment, id: attachment_id) }
    let(:delivery) do
      build(:portail_delivery, id: delivery_id, attachments: [],
        events: [build(:portail_event, id: event_id, attachments: [attachment])])
    end

    # La pièce sur un événement du dossier, aucune au dépôt : seule la route de l'événement la sert.
    def add_case_with_event_piece(client)
      client.add_case(build_v2_delivery(id: delivery_id,
        recipient: build_v2_recipient(siret: trace[:siret], code_insee: trace[:insee_code]),
        data_package: build_v2_data_package(attachments: []),
        events: [build_v2_event(id: event_id, event_type: :"attachment.created",
          attachments: [build_v2_attachment(id: attachment_id)])]))
    end

    it "relays the bytes of the event attachment untouched" do
      client = HubApiV1::Testing::FakeClient.new
      add_case_with_event_piece(client)
      body = "%PDF-1.7\n\xFF\xFE\x00binaire".b
      client.add_attachment_content(attachment_id: attachment_id, body: body)
      piece = build(:portail_attachment, id: attachment_id, byte_size: body.bytesize)

      relay = described_class.download(delivery: delivery, attachment: piece, **trace, client: client)

      expect(chunks_sent_by(relay).join).to eq(body)
    ensure
      relay&.close
    end

    # La trace d'une pièce du dépôt, telle quelle : la lecture V1 apparie l'une et l'autre par le
    # nom brut.
    it "records the retrieval in the history of the delivery under the raw filename" do
      client = HubApiV1::Testing::FakeClient.new
      add_case_with_event_piece(client)

      described_class.download(delivery: delivery, attachment: attachment,
        **trace, filename: "Décision n°1 (signée).pdf", client: client).close!

      history = HubApiV1::V2::Delivery.find(id: delivery_id, siret: trace[:siret],
        code_insee: trace[:insee_code], client: client).events
      expect(history.last).to have_attributes(event_type: :"attachment.downloaded",
        content: "Décision n°1 (signée).pdf", author: "Alice Martin")
    end

    # Hash complet : un paramètre inattendu doit se voir.
    it "sends the three identifiers to the upstream, then the same trace as a deposit piece" do
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::V2::Attachment).to receive(:download_from_event).with(
        delivery_id: delivery_id, event_id: event_id, id: attachment_id, client: client
      ).ordered.and_yield(served_body)
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).with(
        id: delivery_id, filename: "certificat.pdf", author: "Alice Martin",
        siret: "12345678901234", code_insee: "75056", notify: false, client: client
      ).ordered.and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close!
    end

    # Par bouchons : saturer le dossier du fake en remplacerait l'historique, événement de la pièce
    # compris.
    it "serves nothing when the history of the delivery is full" do
      use_hub_api_fake_client
      stub_hub_api_v2_event_attachment_downloaded(delivery_id: delivery_id, event_id: event_id, id: attachment_id)
      stub_hub_api_v2_attachment_download_limit_reached(delivery_id)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace)
      }.to raise_error(Portail::HubAPI::EventLimitReached)
    end

    it "writes no trace when the content itself could not be served" do
      use_hub_api_fake_client
      stub_hub_api_v2_event_attachment_unavailable(delivery_id: delivery_id, event_id: event_id, id: attachment_id)
      expect(HubApiV1::V2::Delivery).not_to receive(:record_attachment_download)
      expect(Rails.logger).to receive(:warn).with("Contenu de pièce non servi par l'amont",
        delivery_id: delivery_id, attachment_id: attachment_id)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace)
      }.to raise_error(Portail::HubAPI::ContentUnavailable)
    end

    # La coupure se rattrape avant le contenu non servi, dont elle descend : sur cette route aussi.
    it "raises IncompleteContent, reported, untraced, for a transfer cut on the route of the event" do
      client = HubApiV1::Testing::FakeClient.new
      add_case_with_event_piece(client)
      client.interrupt_next_download(after_bytes: 0)
      expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
        handled: true, context: {delivery_id: delivery_id, attachment_id: attachment_id, reason: :transfer_interrupted,
                                 expected_size: 1024, received_size: 0,
                                 cause: "HubApiV1::Client::TransferInterruptedError"})

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      }.to raise_error(Portail::HubAPI::IncompleteContent)
      expect(client.requests_to(events_path)).to be_empty
    end

    # Hash complet sur la route : parmi plusieurs événements, celui qui porte la pièce, et lui seul.
    it "asks the upstream for the event that carries the attachment among the others" do
      other = build(:portail_event, id: "e3333333-3333-3333-3333-333333333333",
        attachments: [build(:portail_attachment, id: "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d")])
      delivery = build(:portail_delivery, id: delivery_id, attachments: [],
        events: [other, build(:portail_event, id: event_id, attachments: [attachment])])
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::V2::Attachment).to receive(:download_from_event).with(
        delivery_id: delivery_id, event_id: event_id, id: attachment_id, client: client
      ).and_yield(served_body)
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close!
    end

    it "refuses an event identifier that is not a UUID before any upstream call" do
      delivery = build(:portail_delivery, id: delivery_id, attachments: [],
        events: [build(:portail_event, id: "../attachments", attachments: [attachment])])
      client = HubApiV1::Testing::FakeClient.new

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests).to be_empty
    end

    content_errors.each do |situation, error|
      it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}" do
        use_hub_api_fake_client
        expect(HubApiV1::V2::Attachment).to receive(:download_from_event).and_raise(error[:raised])
        if error[:reported]
          expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
        else
          expect(Rails.error).not_to receive(:report)
        end

        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(error[:translated])
      end
    end
  end

  describe ".download_all" do
    let(:archive_trace) { trace.except(:filename, :agent_id).merge(archive_filename: "20260923-14.05_DOSSIER-42.zip") }

    def content_path(id) = "#{HubApiV1::Case::PATH}/#{delivery_id}/attachments/#{id}"

    def content_requests(client) = client.requests.count { |request| request.verb == :get_binary }

    def recorded_events(client)
      HubApiV1::V2::Delivery.find(id: delivery_id, siret: trace[:siret], code_insee: trace[:insee_code],
        client: client).events
    end

    # Sans nom, l'archive se relit par son descripteur.
    def entries_of(archive)
      Zip::File.open_buffer(StringIO.new(archive.read)).entries
        .map { |entry| {name: entry.name, body: entry.get_input_stream.read} }
    end

    def intercept_archive(&on_archive)
      expect(Portail::Archive).to receive(:new).and_wrap_original { |new, *args| new.call(*args).tap(&on_archive) }
    end

    # La taille du fichier temporaire au moment de sa fermeture.
    def watch_size_at_closing
      sizes = []
      expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
        new.call(*args, **options).tap { |file| record_size_at_closing(file, sizes) }
      end
      sizes
    end

    def record_size_at_closing(file, sizes)
      expect(file).to receive(:close!).and_wrap_original do |close|
        sizes << file.size
        close.call
      end
    end

    context "with two received attachments" do
      let(:delivery) do
        build(:portail_delivery, id: delivery_id, attachments: [
          build(:portail_attachment, id: attachment_id, filename: "certificat.pdf"),
          build(:portail_attachment, id: "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d", filename: "annexe.xml")
        ])
      end

      # L'invariant du chantier, contre le fake : les lectures dans l'ordre, puis une seule écriture,
      # et seulement après la dernière.
      it "records a single trace of all attachments, after the last content only" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!

        watched = delivery.attachments.map { |attachment| content_path(attachment.id) } + [events_path]
        expect(client.requests.map(&:path).select { |path| watched.include?(path) }).to eq(watched)
        expect(recorded_events(client).last).to have_attributes(event_type: :"attachment.all_downloaded",
          content: "20260923-14.05_DOSSIER-42.zip", author: "Alice Martin", metadata: {})
      end

      # Aucune pièce n'est jamais entière en mémoire : chaque bloc entre dans le zip dès son
      # arrivée, la pièce suivante n'est lue qu'une fois la précédente écrite.
      it "writes each block to the archive as it arrives, one piece after the other" do
        client = HubApiV1::Testing::FakeClient.new(download_chunk_size: 400)
        add_served_case(client, delivery.attachments.map(&:id))
        writes = []
        expect(Zip::OutputStream).to receive(:new).and_wrap_original do |new, *args, **options|
          new.call(*args, **options).tap do |zip|
            expect(zip).to receive(:<<).exactly(6).times.and_wrap_original do |write, block|
              writes << [content_requests(client), block.bytesize]
              write.call(block)
            end
          end
        end

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!

        expect(writes).to eq([[1, 400], [1, 400], [1, 224], [2, 400], [2, 400], [2, 224]])
      end

      # Une archive sans nom : rien ne reste après un arrêt brutal, et rien ne la rouvre par son
      # chemin.
      it "writes the archive into an unnamed file" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))

        archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

        expect(archive.path).to be_nil
        expect(entries_of(archive).size).to eq(2)
      ensure
        archive&.close!
      end

      # Hash complet : un paramètre inattendu doit se voir. L'auteur part tel quel.
      it "sends the portal vocabulary as the upstream keywords" do
        client = HubApiV1::Testing::FakeClient.new
        delivery.attachments.each do |attachment|
          expect(HubApiV1::V2::Attachment).to receive(:download)
            .with(delivery_id: delivery_id, id: attachment.id, client: client).ordered.and_yield(served_body(attachment.id))
        end
        # `notify: false` est une décision, pas un défaut hérité : elle se lit au site d'appel.
        expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download).with(
          id: delivery_id, filename: "20260923-14.05_DOSSIER-42.zip", author: "Alice Martin",
          siret: "12345678901234", code_insee: "75056", notify: false, client: client
        ).ordered.and_return(build_v2_event)

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!
      end

      it "hands the gem its shared client when none is injected" do
        shared = use_hub_api_fake_client
        delivery.attachments.each do |attachment|
          expect(HubApiV1::V2::Attachment).to receive(:download)
            .with(delivery_id: delivery_id, id: attachment.id, client: shared).ordered.and_yield(served_body(attachment.id))
        end
        # `hash_including` : le hash complet est éprouvé par l'exemple précédent ; celui-ci ne porte
        # que sur le client servi par défaut.
        expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download)
          .with(hash_including(client: shared)).ordered.and_return(build_v2_event)

        described_class.download_all(delivery: delivery, **archive_trace).close!
      end

      # Pas d'archive partielle : la pièce déjà écrite disparaît avec le fichier.
      it "stops at a content the upstream does not serve, untraced, and closes the archive" do
        client = use_hub_api_fake_client
        add_served_case(client, delivery.attachments.map(&:id))
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_attachment_unavailable(delivery.attachments.last.id)
        files = watch_tempfiles

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      it "stops at a content the upstream fails to read, reported, untraced, and closes the archive" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        expect(HubApiV1::V2::Attachment).to receive(:download).and_raise(HubApiV1::Client::Error)
        expect(Rails.error).to receive(:report).with(instance_of(HubApiV1::Client::Error), handled: true)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::Unavailable)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # La première pièce est déjà dans le zip : c'est l'archive entière qui est abandonnée.
      # Le bouchon lève l'erreur V2 sans cause : elle est sa propre origine.
      it "abandons the archive, untraced, when the second piece is cut" do
        client = use_hub_api_fake_client
        add_served_case(client, delivery.attachments.map(&:id))
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_attachment_transfer_interrupted(delivery.attachments.last.id)
        files = watch_tempfiles
        expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
          handled: true, context: {delivery_id: delivery_id, attachment_id: delivery.attachments.last.id,
                                   reason: :transfer_interrupted, expected_size: 1024, received_size: 512,
                                   cause: "HubApiV1::V2::AttachmentTransferInterruptedError"})

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::IncompleteContent, "transfer_interrupted")
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      it "abandons the archive, untraced, when the second piece differs from its announced size" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        client.add_attachment_content(attachment_id: delivery.attachments.last.id, body: "court".b)
        files = watch_tempfiles
        expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
          handled: true, context: {delivery_id: delivery_id, attachment_id: delivery.attachments.last.id,
                                   reason: :size_mismatch, expected_size: 1024, received_size: 5})

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::IncompleteContent, "size_mismatch")
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # La copie du descripteur tenue par rubyzip garderait sinon l'espace disque jusqu'au GC.
      it "empties the archive before closing it when the writing stops" do
        use_hub_api_fake_client
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_attachment_unavailable(delivery.attachments.last.id)
        sizes = watch_size_at_closing

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
        expect(sizes).to eq([0])
      end

      # Rien n'est bouchonné : c'est le vrai « non trouvé » de l'amont qui doit se produire.
      it "lets an attachment the delivery does not carry reach the upstream refusal, untraced" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, [attachment_id])
        files = watch_tempfiles
        expect(Rails.error).not_to receive(:report)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::NotFound)
        expect(client.requests_to(content_path(delivery.attachments.last.id))).not_to be_empty
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # Un état durable de l'amont, pas un incident : rien ne part vers la supervision. Le fake
      # journalise le POST avant de le refuser : c'est l'historique relu qui prouve l'absence de trace.
      it "refuses a delivery whose history is full, unreported, untraced and without archive" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        client.saturate_case(delivery_id)
        full = recorded_events(client).size
        files = watch_tempfiles
        expect(Rails.error).not_to receive(:report)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::EventLimitReached)
        expect(recorded_events(client).size).to eq(full)
        expect(files).to contain_exactly(be_released)
      end

      # L'écriture refuse un dossier hors du périmètre de l'organisation, avant tout POST.
      it "refuses a delivery outside the perimeter at the write, unreported, untraced and without archive" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        expect(Rails.error).not_to receive(:report)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, siret: "98765432109876",
            client: client)
        }.to raise_error(Portail::HubAPI::NotFound)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # Une erreur qui n'est pas de la gem (disque plein…) remonte telle quelle, sans trace.
      it "closes the archive and writes no trace when writing the archive fails" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        intercept_archive { |archive| expect(archive).to receive(:add).and_raise(Errno::ENOSPC) }

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Errno::ENOSPC)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      it "lets a full disk at the creation of the archive through, before any call" do
        client = HubApiV1::Testing::FakeClient.new
        expect(Tempfile).to receive(:new).and_raise(Errno::ENOSPC)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Errno::ENOSPC)
        expect(client.requests).to be_empty
      end

      # Le répertoire central s'écrit à la fermeture : un zip qui n'a pas pu se fermer n'est pas remis,
      # donc pas tracé.
      it "closes the archive and writes no trace when closing the archive fails" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        expect(Zip::OutputStream).to receive(:new).and_wrap_original do |new, *args, **options|
          new.call(*args, **options).tap { |zip| expect(zip).to receive(:close_buffer).and_raise(Errno::ENOSPC) }
        end

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Errno::ENOSPC)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      trace_errors.each do |situation, error|
        it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}" do
          use_hub_api_fake_client
          files = watch_tempfiles
          expect(HubApiV1::V2::Attachment).to receive(:download).twice.and_yield(served_body)
          expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download).and_raise(error[:raised])
          if error[:reported]
            expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
          else
            expect(Rails.error).not_to receive(:report)
          end

          expect {
            described_class.download_all(delivery: delivery, **archive_trace)
          }.to raise_error(error[:translated])
          expect(files).to contain_exactly(be_released)
        end
      end
    end

    # Le nommage des entrées appartient à Portail::Archive : ici, l'ordre et le tri des pièces.
    it "returns the zip of the received attachments only, in their order, rewound" do
      client = HubApiV1::Testing::FakeClient.new
      received_id = "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d"
      pending_id = "b0000000-0000-0000-0000-000000000000"
      add_served_case(client, [attachment_id, pending_id, received_id])
      client.add_attachment_content(attachment_id: attachment_id, body: "%PDF-1.7\n\xFF\xFE\x00premier".b)
      client.add_attachment_content(attachment_id: received_id, body: "<annexe/>".b)
      delivery = build(:portail_delivery, id: delivery_id, attachments: [
        build(:portail_attachment, id: attachment_id, filename: "certificat.pdf", byte_size: 19),
        build(:portail_attachment, id: pending_id, state: "pending"),
        build(:portail_attachment, id: received_id, filename: "annexe.xml", byte_size: 9)
      ])

      archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

      expect(archive).to be_a(Tempfile)
      expect(archive).to be_binmode
      expect(archive.pos).to eq(0)
      expect(entries_of(archive)).to eq([
        {name: "20260923-14.05_DOSSIER-42/certificat.pdf", body: "%PDF-1.7\n\xFF\xFE\x00premier".b},
        {name: "20260923-14.05_DOSSIER-42/annexe.xml", body: "<annexe/>".b}
      ])
      expect(client.requests_to(content_path(pending_id))).to be_empty
    ensure
      archive&.close!
    end

    # La liste s'arrête sur l'identifiant refusé : la pièce d'avant a été lue, rien n'est tracé.
    it "stops at an identifier that is not a UUID, untraced, and closes the archive" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      delivery = build(:portail_delivery, id: delivery_id,
        attachments: [build(:portail_attachment, id: attachment_id), build(:portail_attachment, id: "..")])
      files = watch_tempfiles

      expect {
        described_class.download_all(delivery: delivery, **archive_trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests.map(&:path)).to eq([content_path(attachment_id)])
      expect(files).to contain_exactly(be_released)
    end

    # Une archive vide ne se trace pas : l'appelant répond introuvable avant d'en arriver là.
    it "refuses a delivery without any received attachment before any call" do
      client = HubApiV1::Testing::FakeClient.new
      delivery = build(:portail_delivery, id: delivery_id, attachments: [build(:portail_attachment, state: "rejected")])
      expect(Tempfile).not_to receive(:new)

      expect {
        described_class.download_all(delivery: delivery, **archive_trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests).to be_empty
    end

    context "with pieces added by the history" do
      let(:event_id) { "e2222222-2222-2222-2222-222222222222" }
      let(:added_id) { "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d" }

      # Les mêmes pièces des deux côtés de la frontière : servies par le fake, lues par le portail.
      def serve(client, deposited: [], added: [])
        client.add_case(build_v2_delivery(id: delivery_id,
          recipient: build_v2_recipient(siret: trace[:siret], code_insee: trace[:insee_code]),
          data_package: build_v2_data_package(attachments: deposited.map { |piece| build_v2_attachment(piece) }),
          events: [build_v2_event(id: event_id, event_type: :"attachment.created",
            attachments: added.map { |piece| build_v2_attachment(piece) })]))
        build(:portail_delivery, id: delivery_id, attachments: deposited.map { |piece| portail_attachment(piece) },
          events: [build(:portail_event, id: event_id, attachments: added.map { |piece| portail_attachment(piece) })])
      end

      def portail_attachment(piece)
        build(:portail_attachment, **piece, state: piece.fetch(:state, :received).to_s)
      end

      it "returns the deposit pieces then the received added ones, each from its own route" do
        client = HubApiV1::Testing::FakeClient.new
        pending_id = "b0000000-0000-0000-0000-000000000000"
        delivery = serve(client, deposited: [{id: attachment_id, filename: "certificat.pdf", byte_size: 7}],
          added: [{id: added_id, filename: "complement.pdf", byte_size: 5},
            {id: pending_id, filename: "annexe.pdf", state: :pending}])
        client.add_attachment_content(attachment_id: attachment_id, body: "deposit".b)
        client.add_attachment_content(attachment_id: added_id, body: "added".b)

        archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

        expect(entries_of(archive)).to eq([
          {name: "20260923-14.05_DOSSIER-42/certificat.pdf", body: "deposit".b},
          {name: "20260923-14.05_DOSSIER-42/complement.pdf", body: "added".b}
        ])
        expect(client.requests_to(content_path(added_id))).to be_empty
        expect(client.requests.map(&:path)).to all(satisfy { |path| !path.end_with?(pending_id) })
      ensure
        archive&.close!
      end

      # Hash complet sur la route : seule celle de l'événement sert la pièce, puis une seule trace.
      it "archives a delivery whose only received piece was added, through the event that carries it" do
        client = HubApiV1::Testing::FakeClient.new
        delivery = build(:portail_delivery, id: delivery_id, attachments: [],
          events: [build(:portail_event, id: event_id, attachments: [build(:portail_attachment, id: added_id)])])
        expect(HubApiV1::V2::Attachment).not_to receive(:download)
        expect(HubApiV1::V2::Attachment).to receive(:download_from_event).with(
          delivery_id: delivery_id, event_id: event_id, id: added_id, client: client
        ).ordered.and_yield(served_body(added_id))
        expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download).ordered.and_return(build_v2_event)

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!
      end

      # Le dépôt passe d'abord et garde son nom ; la pièce ajoutée homonyme prend le suffixe.
      it "keeps both pieces when an added one bears the name of a deposit piece" do
        client = HubApiV1::Testing::FakeClient.new
        delivery = serve(client, deposited: [{id: attachment_id, filename: "certificat.pdf", byte_size: 7}],
          added: [{id: added_id, filename: "Certificat.pdf", byte_size: 5}])
        client.add_attachment_content(attachment_id: attachment_id, body: "deposit".b)
        client.add_attachment_content(attachment_id: added_id, body: "added".b)

        archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

        expect(entries_of(archive)).to eq([
          {name: "20260923-14.05_DOSSIER-42/certificat.pdf", body: "deposit".b},
          {name: "20260923-14.05_DOSSIER-42/Certificat-1.pdf", body: "added".b}
        ])
      ensure
        archive&.close!
      end

      # Pas d'archive partielle, d'où que vienne la pièce manquante.
      it "stops at an added piece the upstream does not serve, untraced, and closes the archive" do
        client = use_hub_api_fake_client
        delivery = serve(client, deposited: [{id: attachment_id}], added: [{id: added_id}])
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_event_attachment_unavailable(delivery_id: delivery_id, event_id: event_id, id: added_id)
        files = watch_tempfiles

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end
    end
  end
end
