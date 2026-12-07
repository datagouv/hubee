# frozen_string_literal: true

# Le logfmt de semantic_logger nomme `exception_name` la classe de l'exception : on garde
# `exception_class`, comme `rescued_exception_class` et `replayed_exception_class` de la ligne
# de fin de requête (cf. config/initializers/request_log.rb).
class LogfmtFormatter < SemanticLogger::Formatters::Logfmt
  private

  def handle_exception
    super
    @parsed["exception_class"] = @parsed.delete("exception_name") if @parsed.key?("exception_name")
  end
end
