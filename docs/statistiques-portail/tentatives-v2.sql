-- Une ligne par SIRET présenté par ProConnect lors d'un refus de connexion. Aucune donnée personnelle.
-- Réauthentifications exclues. Historique d'un an. Un refus sans SIRET (jeton invalide) n'apparaît pas.
SELECT siret::text AS siret,
       count(*) AS nb_refus,
       -- L'adresse plutôt que le sub : ProConnect attribue un sub par fournisseur d'identité.
       count(DISTINCT coalesce(lower(btrim(email)), provider_sub)) AS nb_personnes,
       count(*) FILTER (WHERE reason = 'insufficient_authentication_level') AS refus_niveau_insuffisant,
       count(*) FILTER (WHERE reason = 'unknown_agent') AS refus_agent_inconnu,
       count(*) FILTER (WHERE reason = 'email_mismatch') AS refus_adresse_differente,
       count(*) FILTER (WHERE reason = 'organization_mismatch') AS refus_non_rattache_au_siret,
       count(*) FILTER (WHERE reason = 'deactivated_membership') AS refus_rattachement_desactive,
       count(*) FILTER (WHERE reason = 'second_factor_required') AS refus_second_facteur_requis,
       -- Tout motif ajouté au code après l'écriture de cette requête.
       count(*) FILTER (WHERE reason IS NULL OR reason NOT IN ('insufficient_authentication_level', 'unknown_agent',
         'email_mismatch', 'organization_mismatch', 'deactivated_membership', 'second_factor_required')) AS refus_autre_motif
FROM access_decisions
WHERE outcome = 'denied'
  AND kind = 'sign_in'
  AND siret <> ''
GROUP BY siret
ORDER BY siret
