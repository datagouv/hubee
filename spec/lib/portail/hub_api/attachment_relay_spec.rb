# frozen_string_literal: true

require "rails_helper"

# Ce que la frontière ne sait pas produire : un bloc vide, un amont plus court que l'annonce dont
# le contrôle aurait sauté, une erreur du portail pendant l'envoi, un fil qui meurt mal.
RSpec.describe Portail::HubAPI::AttachmentRelay do
  def relay_of(size) = described_class.new(size:, delivery_id: "d", attachment_id: "a", agent_id: 1)

  def download_line(events) = events.find { it.message == "Téléchargement de pièce" }

  after { expect(relay_threads).to be_empty }

  it "waits for a block that carries bytes before handing the first one over" do
    relay = relay_of(3)
    upstream = Queue.new
    relay.start do
      relay.write("")
      relay.write(upstream.pop)
    end
    waiter = Thread.new { relay.wait_first_block }

    wait_until_blocked(waiter)
    expect(waiter).to be_alive
    upstream << "abc"

    expect(waiter.value).to be(relay)
    expect(chunks_sent_by(relay)).to eq(["abc"])
  ensure
    relay&.close
  end

  it "cuts the response, reported, when the upstream ends short of the announced size" do
    relay = relay_of(10)
    relay.start { relay.write("abc") }.wait_first_block
    expect(Rails.error).to receive(:report)
      .with(an_instance_of(described_class::Interrupted), handled: true, context: {request_id: nil})
    chunks = []

    events = capture_semantic_logger_events do
      expect { relay.each { chunks << it } }.to raise_error(described_class::Interrupted)
      relay.close
    end

    expect(chunks).to eq(["abc"])
    expect(download_line(events).payload).to include(outcome: :failed, reason: "Portail::HubAPI::AttachmentRelay::Interrupted",
      received: 3, sent: 3)
  end

  it "cuts the response, reported, when reading the file fails during the sending" do
    files = watch_tempfiles
    relay = relay_of(3)
    relay.start { relay.write("abc") }.wait_first_block
    expect(files.first).to receive(:pread).and_raise(Errno::EIO)
    expect(Rails.error).to receive(:report).with(an_instance_of(Errno::EIO), handled: true, context: {request_id: nil})

    events = capture_semantic_logger_events do
      expect { relay.each { nil } }.to raise_error(described_class::Interrupted) { expect(it.cause).to be_a(Errno::EIO) }
      relay.close
    end

    expect(download_line(events)).to be_a_semantic_logger_event(level: :error, message: "Téléchargement de pièce")
    expect(download_line(events).payload).to include(outcome: :failed, reason: "Errno::EIO", sent: 0)
  end

  # Un arrêt de Puma n'est pas une connexion perdue : il remonte tel quel.
  it "lets an exception outside StandardError through, reported and logged as failed" do
    shutdown = Class.new(Exception) # standard:disable Lint/InheritException
    files = watch_tempfiles
    relay = relay_of(3)
    relay.start { relay.write("abc") }.wait_first_block
    expect(files.first).to receive(:pread).and_raise(shutdown)
    expect(Rails.error).to receive(:report).with(an_instance_of(shutdown), handled: true, context: {request_id: nil})

    events = capture_semantic_logger_events do
      expect { relay.each { nil } }.to raise_error(shutdown)
      relay.close
    end

    expect(download_line(events).payload).to include(outcome: :failed)
  end

  # Chez Puma, une exception à la fermeture remplacerait la connexion perdue par une réponse 500.
  it "closes the file and logs, without raising, when stopping the reader fails" do
    files = watch_tempfiles
    relay = relay_of(3)
    relay.start do
      relay.write("abc")
      Queue.new.pop
    end.wait_first_block
    reader = relay_threads.first
    expect(reader).to receive(:join).and_wrap_original do |join|
      join.call
      raise NoMemoryError, "failed to allocate memory"
    end
    expect(Rails.error).to receive(:report).with(an_instance_of(NoMemoryError), handled: true, context: {request_id: nil})

    events = capture_semantic_logger_events do
      expect { relay.close }.not_to raise_error
    end

    expect(files).to contain_exactly(be_released)
    expect(download_line(events).payload).to include(outcome: :agent_gone, reason: :before_sending)
  end
end
