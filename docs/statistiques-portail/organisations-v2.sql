-- Une ligne par organisation (SIRET + code guichet), avec ou sans rattachement. Aucune donnée personnelle.
-- Connecté = au moins une connexion réussie : memberships.last_signed_in_at, ou une connexion accordée
-- dans access_decisions (conservée un an). Les rattachements désactivés comptent, pas les supprimés.
WITH connexions AS (
  SELECT membership_id, max(created_at) AS derniere_connexion
  FROM access_decisions
  WHERE outcome = 'granted' AND kind = 'sign_in'
  GROUP BY membership_id
),
rattachements AS (
  SELECT m.organization_link_id,
         m.active,
         m.role,
         greatest(m.last_signed_in_at, c.derniere_connexion) AS derniere_connexion
  FROM memberships m
  LEFT JOIN connexions c ON c.membership_id = m.id
)
SELECT ol.siret::text AS siret,
       ol.insee_code::text AS code_guichet,
       count(*) FILTER (WHERE r.derniere_connexion IS NOT NULL) AS nb_agents_connectes,
       count(*) FILTER (WHERE r.role = 'local_administrator' AND r.derniere_connexion IS NOT NULL) > 0 AS admin_local_connecte,
       count(*) FILTER (WHERE r.role = 'local_administrator' AND r.active) AS nb_admins_locaux_actifs
FROM organization_links ol
LEFT JOIN rattachements r ON r.organization_link_id = ol.id
GROUP BY ol.id, ol.siret, ol.insee_code
ORDER BY ol.siret, ol.insee_code
