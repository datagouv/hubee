# frozen_string_literal: true

# Un amont dont l'exemple règle le débit : chaque bloc, la fin (`:end`) ou une erreur part quand
# l'exemple le pousse. Entre deux, la lecture attend, comme un hub-api lent.
class PacedUpstream
  def initialize
    @items = Queue.new
    @delivered = Queue.new
    @count = 0
    @finished = Queue.new
  end

  def push(*items)
    items.each { @items << it }
    self
  end

  # `kill` n'est pas une exception : seul un arrêt de l'extérieur laisse `:killed`.
  def serve(&on_chunk)
    outcome = :killed
    loop do
      item = @items.pop
      break if item == :end
      raise item if item.is_a?(Exception)

      on_chunk.call(item)
      @delivered << (@count += 1)
    end
    outcome = :served
    @finished << true
  rescue
    outcome = :raised
    raise
  ensure
    @outcome = outcome
  end

  # La lecture est allée au bout, sans que personne ne lise le corps.
  def wait_until_served(timeout: 2)
    @finished.pop(timeout:) || raise("the upstream was not read to the end within #{timeout} s")
  end

  # Le relais a reçu le bloc n.
  def wait_until_delivered(count, timeout: 2)
    loop do
      delivered = @delivered.pop(timeout:) || raise("block #{count} not delivered within #{timeout} s")
      break if delivered >= count
    end
  end

  def abandoned? = @outcome == :killed

  def served? = @outcome == :served
end

module PacedUpstreamHelpers
  def pace_upstream(client, *first_items)
    upstream = PacedUpstream.new.push(*first_items)
    expect(client).to receive(:get_binary) do |*, &on_chunk|
      upstream.serve(&on_chunk)
      {body: nil, headers: {}}
    end
    upstream
  end

  # Le fil dort : il attend l'amont, ou il a fini.
  def wait_until_blocked(thread, timeout: 2)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until thread.stop?
      raise "#{thread.inspect} still running after #{timeout} s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      Thread.pass
    end
  end

  def relay_threads = Thread.list.select { it.name == "attachment-relay" && it.alive? }

  # Ce que Puma remet à l'agent, bloc par bloc.
  def chunks_sent_by(relay, &on_chunk)
    [].tap do |chunks|
      relay.each do |chunk|
        chunks << chunk
        on_chunk&.call(chunks)
      end
    end
  end
end

RSpec.configure do |config|
  config.include PacedUpstreamHelpers
end
