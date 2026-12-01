# frozen_string_literal: true

module TempfileWatch
  # Chaque fichier temporaire créé. Sans nom dès sa création, il ne libère le disque qu'une fois
  # fermé : c'est sa fermeture qui prouve que rien n'a survécu.
  def watch_tempfiles
    files = []
    expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
      new.call(*args, **options).tap { files << it }
    end
    files
  end

  # Fermé ET sans chemin : un `close` simple sur un fichier resté nommé le laisserait sur le disque.
  def be_released = be_closed.and(have_attributes(path: nil))
end

RSpec.configure do |config|
  config.include TempfileWatch
end
