#!/usr/bin/env ruby
# frozen_string_literal: true

# Usage du portail par les organisations abonnées, à partir de trois exports CSV. Mode d'emploi : README.md.

require "csv"
require "date"
require "optparse"

ENV["TZ"] = "Europe/Paris"

MOTIFS = {
  "refus_niveau_insuffisant" => "niveau d'authentification insuffisant",
  "refus_agent_inconnu" => "agent inconnu",
  "refus_adresse_differente" => "adresse différente",
  "refus_non_rattache_au_siret" => "non rattaché à ce SIRET",
  "refus_rattachement_desactive" => "rattachement désactivé",
  "refus_second_facteur_requis" => "second facteur requis",
  "refus_autre_motif" => "autre motif"
}.freeze

def lire(chemin) = CSV.read(chemin, headers: true, encoding: "bom|utf-8")

# Un export peut perdre les zéros de tête si la colonne est lue comme un nombre.
def siret(valeur) = valeur.to_s.strip.then { it.match?(/\A\d{1,13}\z/) ? it.rjust(14, "0") : it }
def code_guichet(valeur) = valeur.to_s.strip.then { it.match?(/\A\d{1,4}\z/) ? it.rjust(5, "0") : it }
def cle(ligne) = "#{siret(ligne["siret"])}-#{code_guichet(ligne["code_guichet"])}"
def vrai?(valeur) = %w[true t 1 vrai].include?(valeur.to_s.strip.downcase)

MOIS = %w[janvier février mars avril mai juin juillet août septembre octobre novembre décembre].freeze
DATE_FORMATEE = /\A(\p{L}+) (\d{1,2}), (\d{4})(?:, (\d{1,2}):(\d{2}) ([AP]M))?/

# Accepte l'export non formaté (ISO) et l'export formaté de Metabase (« décembre 31, 2026, 11:00 PM »).
# Une heure formatée est lue en UTC et ramenée au jour de Paris : 31/12 à 23 h vaut le 1er janvier.
def date(valeur)
  texte = valeur.to_s.strip
  return Date.iso8601(texte[0, 10]) if texte.match?(/\A\d{4}-\d{2}-\d{2}/)

  mois, jour, annee, heure, minute, demi = texte.match(DATE_FORMATEE)&.captures
  numero = MOIS.index(mois.to_s.downcase)&.succ or return
  return Date.new(annee.to_i, numero, jour.to_i) unless heure

  heure = (heure.to_i % 12) + ((demi == "PM") ? 12 : 0)
  Time.utc(annee.to_i, numero, jour.to_i, heure, minute.to_i).localtime.to_date
end

def fr(date) = date&.strftime("%d/%m/%Y")

# :ouvert dès qu'un abonnement est déjà ouvert ; :a_venir si tous attendent leur date d'activation.
def etat(abonnements)
  return if abonnements.empty?

  (abonnements.all? { vrai?(it["activation_a_venir"]) }) ? :a_venir : :ouvert
end

def compter(abonnements, orgs, tentatives)
  stats = Hash.new(0)
  dates_a_venir = []
  sirets_tentative = []

  abonnements.group_by { cle(it) }.each do |cle, ses_abonnements|
    v2 = orgs[cle]
    portail, hors_portail = ses_abonnements.partition { it["mode_acces"] == "portail" }

    case etat(portail)
    when :a_venir
      stats[:a_venir] += 1
      dates_a_venir.concat(portail.filter_map { date(it["date_activation"]) })
    when :ouvert
      if v2 && v2["nb_agents_connectes"].to_i.positive?
        stats[:connectee] += 1
      elsif tentatives.key?(siret(ses_abonnements.first["siret"]))
        stats[:tentative] += 1
        sirets_tentative << siret(ses_abonnements.first["siret"])
      else
        stats[:rien] += 1
      end
    end

    case etat(hors_portail)
    when :a_venir then stats[:bonus_a_venir] += 1
    when :ouvert then stats[vrai?(v2&.[]("admin_local_connecte")) ? :bonus_admin : :bonus_sans_admin] += 1
    end

    stats[:mixtes] += 1 if portail.any? && hors_portail.any?
    stats[:inconnues_v2] += 1 if v2.nil?
    stats[:admin_desactive] += 1 if v2 && vrai?(v2["admin_local_connecte"]) && v2["nb_admins_locaux_actifs"].to_i.zero?
  end

  stats[:portail] = stats.values_at(:connectee, :tentative, :rien, :a_venir).sum
  stats[:bonus] = stats.values_at(:bonus_admin, :bonus_sans_admin, :bonus_a_venir).sum
  stats[:abonnements] = abonnements.size
  stats[:dates_a_venir] = dates_a_venir.minmax
  stats[:refus] = sirets_tentative.uniq.map { tentatives[it] }
  stats
end

def message(stats, date_extraction)
  premiere, derniere = stats[:dates_a_venir]
  <<~TEXTE
    Bonjour,

    Voici où en est l'utilisation du portail HubEE par les organisations abonnées à vos démarches, au #{fr(date_extraction)}.

    **Abonnements en mode portail**
    - Organisations abonnées : **#{stats[:portail]}**
    - dont au moins un agent connecté au portail : **#{stats[:connectee]}**
    - dont aucun agent connecté, mais au moins une tentative de connexion : **#{stats[:tentative]}**
    - dont aucune connexion ni tentative sur HubEE : **#{stats[:rien]}**#{"\n- dont abonnement pas encore ouvert (activation programmée) : **#{stats[:a_venir]}**, activation entre le #{fr(premiere)} et le #{fr(derniere)}. L'absence de connexion y est normale." if stats[:a_venir].positive?}

    **Abonnements en mode API ou sans mode d'accès**
    - Organisations abonnées : **#{stats[:bonus]}**
    - dont au moins un administrateur local connecté : **#{stats[:bonus_admin]}**
    - dont aucun administrateur local connecté : **#{stats[:bonus_sans_admin]}**#{"\n- dont abonnement pas encore ouvert (activation programmée) : **#{stats[:bonus_a_venir]}**" if stats[:bonus_a_venir].positive?}

    À savoir pour lire ces chiffres :
    - Une organisation abonnée à une démarche en mode portail et à une autre en mode API compte dans les deux blocs.
    - Les connexions et tentatives sont connues sur les douze derniers mois.
    - Une tentative est rattachée au SIRET présenté par l'agent : elle compte pour toutes les organisations qui partagent ce SIRET.
    - Un agent qui abandonne avant d'arriver sur HubEE (sur ProConnect) n'est pas vu : la ligne « aucune connexion ni tentative » peut inclure des organisations qui ont essayé.

    Nous pouvons aussi vous fournir ces chiffres par démarche si c'est utile.
  TEXTE
end

def controles(stats, demarches)
  refus = stats[:refus]
  lignes = [
    "Abonnements actifs pris en compte : #{stats[:abonnements]}",
    "Organisations en portail et hors portail (comptées dans les deux blocs) : #{stats[:mixtes]}",
    "Organisations inconnues de la V2 : #{stats[:inconnues_v2]}",
    "Organisations dont l'admin local connecté est aujourd'hui désactivé (aucun admin local actif) : #{stats[:admin_desactive]}",
    "Tentatives (#{refus.size} SIRET, #{refus.sum { it["nb_refus"].to_i }} refus, #{refus.sum { it["nb_personnes"].to_i }} personnes) :"
  ]
  lignes += MOTIFS.map { |colonne, libelle| "  - #{libelle} : #{refus.sum { it[colonne].to_i }}" }
  lignes << "Démarches : #{demarches.map { |code, n| "#{code} (#{n})" }.join(", ")}" if demarches
  lignes.join("\n")
end

options = {exclure: [], par_demarche: false, date: Date.today}
OptionParser.new do |o|
  o.banner = "ruby stats.rb v1.csv orgs.csv tentatives.csv [options]"
  o.on("--exclure CODES", Array, "Démarches à écarter (codes exacts, séparés par des virgules)") { options[:exclure] = it }
  o.on("--par-demarche", "Chiffres par démarche, sans message") { options[:par_demarche] = true }
  o.on("--date AAAA-MM-JJ", "Date d'extraction (aujourd'hui par défaut)") { options[:date] = Date.iso8601(it) }
end.parse!
abort "Usage : ruby stats.rb v1.csv orgs.csv tentatives.csv [--exclure CODE,CODE] [--par-demarche]" unless ARGV.size == 3

v1, orgs_csv, tentatives_csv = ARGV.map { lire(it) }
manquantes = {v1 => %w[producteur code_demarche siret code_guichet mode_acces statut date_activation activation_a_venir],
              orgs_csv => %w[siret code_guichet nb_agents_connectes admin_local_connecte nb_admins_locaux_actifs],
              tentatives_csv => %w[siret nb_refus nb_personnes] + MOTIFS.keys}
  .flat_map { |csv, colonnes| colonnes - csv.headers }
abort "Colonnes absentes des exports : #{manquantes.join(", ")}" if manquantes.any?

orgs = orgs_csv.to_h { [cle(it), it] }
tentatives = tentatives_csv.to_h { [siret(it["siret"]), it] }
abonnements = v1.select { it["statut"] == "Actif" }.reject { options[:exclure].include?(it["code_demarche"]) }

inconnues = options[:exclure] - v1.map { it["code_demarche"] }
warn "Démarches à exclure introuvables dans l'export V1 : #{inconnues.join(", ")}" if inconnues.any?

if options[:par_demarche]
  abonnements.group_by { [it["producteur"], it["code_demarche"]] }.sort.each do |(producteur, demarche), lignes|
    s = compter(lignes, orgs, tentatives)
    puts "#{producteur} · #{demarche} : portail #{s[:portail]} (connectées #{s[:connectee]}, tentative #{s[:tentative]}, " \
         "ni l'un ni l'autre #{s[:rien]}, à venir #{s[:a_venir]}) ; hors portail #{s[:bonus]} " \
         "(admin connecté #{s[:bonus_admin]}, sans #{s[:bonus_sans_admin]}, à venir #{s[:bonus_a_venir]})"
  end
else
  abonnements.group_by { it["producteur"] }.sort.each do |producteur, lignes|
    s = compter(lignes, orgs, tentatives)
    demarches = lignes.map { it["code_demarche"] }.tally.sort
    puts "=" * 20, "#{producteur} — message", "=" * 20, message(s, options[:date])
    puts "-" * 20, "#{producteur} — contrôles (à ne pas envoyer)", "-" * 20, controles(s, demarches), ""
  end
end
