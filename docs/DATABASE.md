# Hubee V2 - Schéma Base de Données

**Version**: 1.3.0
**Date**: 2025-11-03
**SGBD**: PostgreSQL 18+
**UUID**: Version 7 (time-sortable)

> **Voir aussi** : `.ai/context/CODE_STYLE.md` pour patterns migrations, UUID, indexes concurrents, seeds

---

## Schéma Complet

```sql
-- Organizations (SIRET) - Producteurs et Consommateurs
CREATE TABLE organizations (
  id UUID PRIMARY KEY DEFAULT uuidv7(),
  name VARCHAR NOT NULL,
  siret VARCHAR(14) NOT NULL UNIQUE,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
);

-- API Tokens pour authentification M2M
CREATE TABLE api_tokens (
  id BIGSERIAL PRIMARY KEY,
  organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  name VARCHAR NOT NULL,
  token_digest VARCHAR NOT NULL,
  last_used_at TIMESTAMP,
  expires_at TIMESTAMP NOT NULL,
  revoked_at TIMESTAMP,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
);

CREATE INDEX idx_api_tokens_digest ON api_tokens(token_digest);
CREATE INDEX idx_api_tokens_org ON api_tokens(organization_id);

-- Flux de données (ex: CertDC)
CREATE TABLE data_streams (
  id UUID PRIMARY KEY DEFAULT uuidv7(),
  name VARCHAR NOT NULL,
  description TEXT,
  owner_organization_id UUID REFERENCES organizations(id),
  retention_days INTEGER DEFAULT 365,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
);

-- Abonnements (qui peut lire/écrire un flux)
CREATE TABLE subscriptions (
  id UUID PRIMARY KEY DEFAULT uuidv7(),
  data_stream_id UUID NOT NULL REFERENCES data_streams(id) ON DELETE CASCADE,
  organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  can_read BOOLEAN NOT NULL DEFAULT TRUE,
  can_write BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL,
  UNIQUE(data_stream_id, organization_id),
  CHECK (can_read = TRUE OR can_write = TRUE)
);

-- Paquets de données (transmission d'un ensemble de fichiers)
CREATE TABLE data_packages (
  id UUID PRIMARY KEY DEFAULT uuidv7(),
  data_stream_id UUID NOT NULL REFERENCES data_streams(id) ON DELETE RESTRICT,
  sender_organization_id UUID NOT NULL REFERENCES organizations(id),
  state VARCHAR NOT NULL DEFAULT 'draft',
  -- State: draft → transmitted → acknowledged (AASM state machine)
  title VARCHAR,
  delivery_criteria JSONB DEFAULT '{}',
  -- Delivery criteria schema: {"siret": [...], "organization_id": [...], "_or": [...], "_and": [...]}
  -- Supported: siret, organization_id, subscription_id
  -- Max depth: 2, Max criteria: 20
  sent_at TIMESTAMP,
  acknowledged_at TIMESTAMP,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
);

CREATE INDEX idx_data_packages_stream_state ON data_packages(data_stream_id, state);
CREATE INDEX idx_data_packages_sender ON data_packages(sender_organization_id);

-- Notifications (liens data_package → subscriptions)
CREATE TABLE notifications (
  id BIGSERIAL PRIMARY KEY,
  data_package_id UUID NOT NULL REFERENCES data_packages(id) ON DELETE CASCADE,
  subscription_id UUID NOT NULL REFERENCES subscriptions(id) ON DELETE RESTRICT,
  organization_id UUID NOT NULL REFERENCES organizations(id),
  status VARCHAR NOT NULL DEFAULT 'pending',
  -- Status: pending → sent → acknowledged
  sent_at TIMESTAMP,
  acknowledged_at TIMESTAMP,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL,
  UNIQUE(data_package_id, subscription_id)
);

CREATE INDEX idx_notifications_org_status ON notifications(organization_id, status);

-- Fichiers attachés (métadonnées)
CREATE TABLE attachments (
  id BIGSERIAL PRIMARY KEY,
  data_package_id BIGINT NOT NULL REFERENCES data_packages(id) ON DELETE CASCADE,
  filename VARCHAR NOT NULL,
  content_type VARCHAR,
  byte_size BIGINT,
  checksum_sha256 VARCHAR,
  processing_status VARCHAR NOT NULL DEFAULT 'pending',
  -- Status: pending, scanning, scan_failed, encrypting, encryption_failed, uploading, upload_failed, completed
  processing_error TEXT, -- Message d'erreur si échec
  retry_count INTEGER DEFAULT 0, -- Compteur retry (max 3)
  failed_at TIMESTAMP, -- Date du dernier échec
  virus_scan_result VARCHAR, -- 'pending', 'clean', 'infected'
  virus_scan_at TIMESTAMP,
  encrypted BOOLEAN DEFAULT FALSE,
  encrypted_at TIMESTAMP,
  encrypted_blob_key VARCHAR, -- S3 final (fichier chiffré uniquement, pas de bucket temp)
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
);

CREATE INDEX idx_attachments_processing_status ON attachments(processing_status);
CREATE INDEX idx_attachments_package ON attachments(data_package_id);

-- Événements audit (RGS) : immuables, sans organisation (un agent n'en a pas d'unique)
CREATE TABLE events (
  id UUID PRIMARY KEY DEFAULT uuidv7(),
  eventable_type VARCHAR NOT NULL,
  eventable_id UUID NOT NULL, -- Sans REFERENCES : la trace survit à la suppression de son sujet
  event_type VARCHAR NOT NULL, -- Liste fermée, format à point : 'agent.created', 'agent.updated', 'agent.invited', 'membership.created', 'membership.updated', 'membership.deleted'…
  metadata JSONB NOT NULL DEFAULT '{}',
  created_at TIMESTAMP NOT NULL -- Pas de updated_at (immuable)
);

CREATE INDEX idx_events_eventable ON events(eventable_type, eventable_id);
CREATE INDEX idx_events_created_at ON events(created_at);

-- Users (interface web future)
CREATE TABLE users (
  id BIGSERIAL PRIMARY KEY,
  organization_id BIGINT REFERENCES organizations(id),
  email VARCHAR NOT NULL UNIQUE,
  password_digest VARCHAR NOT NULL,
  role INTEGER DEFAULT 0, -- 0: user, 1: admin, 2: super_admin
  reset_password_token VARCHAR,
  reset_password_sent_at TIMESTAMP,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
);

CREATE INDEX idx_users_email ON users(email);
CREATE INDEX idx_users_reset_token ON users(reset_password_token);
```

## Stratégie Identifiants API

**Principe** : Ne jamais exposer les IDs séquentiels dans l'API (sécurité)

### Identifiants Naturels (ex: SIRET)
- Organizations : utiliser `siret` (14 chiffres, unique, immuable)
- Routes API : `/api/v1/organizations/:siret`
- Réponse JSON : `{id: "11122233300001", name: "...", siret: "11122233300001", ...}`

### UUID v7 : Identifiants Time-Sortable

**Version utilisée** : UUID v7 (RFC 9562)
**Générateur** : PostgreSQL 18 native `uuidv7()` function

**Avantages UUID v7** :
- ✅ Time-sortable : pas besoin de `implicit_order_column`
- ✅ Performance : +49% inserts, -25% stockage vs UUID v4
- ✅ Index B-tree optimal : réduction de la fragmentation
- ✅ Ordre chronologique naturel par ID

**Nouvelles Tables** :
```ruby
class CreateNewResource < ActiveRecord::Migration[8.1]
  def change
    create_table :resources, id: :uuid do |t|
      # PostgreSQL génère automatiquement UUID v7 via DEFAULT uuidv7()
      t.string :name, null: false
      t.timestamps
    end
  end
end
```

**Tables Existantes** :
Toutes les tables avec UUID utilisent déjà UUID v7 :
- `organizations`, `data_streams`, `subscriptions`, `data_packages`

**Note** : L'extension `pgcrypto` n'est pas nécessaire. PostgreSQL 18 fournit `uuidv7()` nativement.

**Références** :
- [UUID v7 Specification (RFC 9562)](https://datatracker.ietf.org/doc/html/rfc9562)
- [PostgreSQL 18 UUID Functions](https://www.postgresql.org/docs/18/functions-uuid.html)

## Relations Clés

```
Organization (1) ─┬─ (N) ApiTokens
                  ├─ (N) Users
                  ├─ (N) Subscriptions (N) ─── (1) DataStream
                  └─ (N) DataPackages (sender)

DataStream (1) ─┬─ (N) Subscriptions
                └─ (N) DataPackages

DataPackage (1) ─┬─ (N) Notifications (N) ─── (1) Subscription
                 └─ (N) Attachments

Notification (N) ─── (1) Organization (recipient)
```

## Comportements Cascade

### ON DELETE CASCADE
Suppression automatique des dépendances :
- `api_tokens` → `organizations` : Tokens supprimés avec organization
- `subscriptions` → `data_streams` : Subscriptions supprimées avec data_stream
- `subscriptions` → `organizations` : Subscriptions supprimées avec organization
- `data_packages` → `attachments` : Fichiers supprimés avec paquet
- `data_packages` → `notifications` : Notifications supprimées avec paquet

### ON DELETE RESTRICT
Protection contre suppression :
- `data_streams` → `data_packages` : Ne peut supprimer stream avec paquets
- `subscriptions` → `notifications` : Ne peut supprimer subscription avec notifications

### Soft Delete (Amélioration Future)

Pour audit trail et conformité RGS, possibilité d'ajouter `deleted_at` sur :
- `data_packages` : Conserve N jours avant hard delete
- `attachments` : Conserve N jours avant hard delete

**Implémentation future** :
```ruby
# Migration
add_column :data_packages, :deleted_at, :timestamp
add_column :data_packages, :deletion_reason, :text

# Model
default_scope { where(deleted_at: nil) }

# Job cleanup
DataPackage.unscoped.where('deleted_at < ?', 90.days.ago).find_each(&:destroy!)
```

**Indexes avec soft delete** :
```sql
CREATE INDEX idx_data_packages_stream_status
  ON data_packages(data_stream_id, status)
  WHERE deleted_at IS NULL;
```

## États des Machines

### Attachment Processing Status

```ruby
# app/models/attachment.rb
enum processing_status: {
  pending: 'pending',              # Upload initial
  scanning: 'scanning',            # Scan ClamAV en cours
  scan_failed: 'scan_failed',      # Virus détecté ou erreur scan
  encrypting: 'encrypting',        # Chiffrement DS Proxy en cours
  encryption_failed: 'encryption_failed', # Erreur chiffrement
  uploading: 'uploading',          # Upload S3 final en cours
  upload_failed: 'upload_failed',  # Erreur upload S3
  completed: 'completed'           # Traitement terminé avec succès
}
```

**Transitions valides** :
- `pending` → `scanning`
- `scanning` → `encrypting` | `scan_failed`
- `encrypting` → `uploading` | `encryption_failed`
- `uploading` → `completed` | `upload_failed`
- États d'échec → retry automatique (max 3, via `retry_count`)

### DataPackage Status

```ruby
# app/models/data_package.rb
enum status: {
  draft: 'draft',           # Création initiale, ajout fichiers
  ready: 'ready',           # Tous attachments completed
  sent: 'sent',             # Notifications envoyées aux abonnés
  acknowledged: 'acknowledged' # Tous consommateurs ont acquitté
}
```

### Notification Status

```ruby
# app/models/notification.rb
enum status: {
  pending: 'pending',       # Créée, paquet pas encore envoyé
  sent: 'sent',             # Paquet disponible pour téléchargement
  acknowledged: 'acknowledged' # Consommateur a confirmé réception
}
```

## Contraintes de Validation

### Organization
```ruby
validates :name, presence: true
validates :siret, presence: true, uniqueness: true,
  format: { with: /\A\d{14}\z/, message: 'must be 14 digits' }
```

### DataStream
```ruby
validates :name, presence: true
validates :owner_organization, presence: true
validates :retention_days, numericality: { greater_than: 0 }, allow_nil: true
```

### Subscription
```ruby
validates :data_stream, presence: true
validates :organization, presence: true
validates :data_stream_id, uniqueness: { scope: :organization_id }
validate :at_least_one_permission

# Boolean permissions (can_read, can_write)
# At least one must be true
```

### DataPackage
```ruby
validates :data_stream, presence: true
validates :sender_organization, presence: true
validates :status, inclusion: { in: %w[draft ready sent acknowledged] }
validates :title, length: { maximum: 255 }
validates :delivery_criteria, delivery_criteria: true
# Custom validator enforces:
# - Must be hash (or nil/empty)
# - Only supported criteria: siret, organization_id, subscription_id
# - Only valid operators: _or, _and
# - Max nesting depth: 2
# - Max criteria count: 20
```

### Attachment
```ruby
validates :data_package, presence: true
validates :filename, presence: true
validates :byte_size, numericality: {
  greater_than: 0,
  less_than_or_equal_to: 524_288_000 # 500 MB
}
validates :processing_status, inclusion: {
  in: %w[pending scanning scan_failed encrypting encryption_failed uploading upload_failed completed]
}
```

### ApiToken
```ruby
validates :organization, presence: true
validates :name, presence: true
validates :token_digest, presence: true, uniqueness: true
validates :expires_at, presence: true

scope :active, -> {
  where(revoked_at: nil)
    .where('expires_at > ?', Time.current)
}
```

## Index Stratégiques

### Performance Queries

```sql
-- Recherche tokens actifs (authentification API)
CREATE INDEX idx_api_tokens_digest ON api_tokens(token_digest);

-- Liste data_packages par stream et statut (dashboards)
CREATE INDEX idx_data_packages_stream_status
  ON data_packages(data_stream_id, status)
  WHERE deleted_at IS NULL;

-- Liste notifications par organization (polling API)
CREATE INDEX idx_notifications_org_status
  ON notifications(organization_id, status);

-- Liste attachments en erreur (monitoring)
CREATE INDEX idx_attachments_processing_status
  ON attachments(processing_status);

-- Purge des événements audit de plus d'un an (rétention RGS)
CREATE INDEX idx_events_created_at
  ON events(created_at);
```

## Rétention et Archivage

### Rétention Fichiers (DataPackages)

```ruby
# Calculé par flux
expiration_date = data_package.created_at + data_stream.retention_days.days

# Job quotidien 2h du matin
EnforceRetentionPolicyJob.perform_later

# Delete après expiration
data_package.destroy!
```

### Audit Trail Events

```ruby
# Conservation DB : 1 an (RGS), puis purge quotidienne (API::PurgeEventsJob, 6 h, production)
Event.expired.delete_all  # created_at <= il y a 1 an : la borne est incluse

# Aucun archivage : une trace purgée disparaît.
```

**Forme des métadonnées.** Une trace se compose de trois parties, dans cet ordre :

- **l'origine** : pour l'API, le client (`api_client`, `api_client_uid`), la requête (`request_id`) et,
  quand le client la déclare (en-tête `X-Actor-Id`), la personne (`declared_actor`) ; pour le portail,
  la requête (`request_id`) et, quand l'acteur n'est pas l'agent désigné (un administrateur local qui
  ajoute un agent), l'acteur : `actor_agent_id` et `actor_email`, pour qu'il reste lisible après sa
  suppression ;
- **la désignation** de l'objet, lisible après sa suppression : `email`, et `siret` + `insee_code` pour
  un rattachement ;
- **le contenu**, selon l'action : l'état à plat pour une création ou un retrait, `before` et `after`
  (les seuls champs changés) pour une modification.

| Type | Contenu après l'origine et la désignation |
|------|-------------------------------------------|
| `agent.created` | `siret`, `insee_code`, `role`, `data_stream_codes` (le rattachement initial), `send_invitation`, `source_info` facultatif |
| `agent.updated` | `before`, `after` : `email`, `civility` changés |
| `agent.invited` | `siret`, `insee_code` de l'organisation de l'invitation, `membership_id` du rattachement invité (une invitation par rattachement) |
| `membership.created` | `role`, `data_stream_codes` (dans l'ordre de la demande), `source_info` facultatif |
| `membership.updated` | `before`, `after` : `role`, `data_stream_codes`, `job_title`, `phone_number`, `mobile_phone_number`, `active` changés |
| `membership.deleted` | `role`, `data_stream_codes` retirés |
| `subscription_credentials.consulted` | `agent_id`, `subscription_id`, `data_stream_code` |

Une création ou un retrait ne porte aucune donnée personnelle au-delà de l'adresse — celle de l'agent
désigné et, pour un ajout par le portail, celle de l'administrateur local qui l'a fait : ni nom, ni
téléphone, ni fonction. Seule une modification les porte, quand elle les change.

**Évolution.** Une trace est immuable : elle n'est jamais réécrite, même pour suivre un changement de
forme. On n'ajoute donc que des clés facultatives, absentes (et non `null`) quand l'information n'existe
pas, comme `source_info` ou `declared_actor` ; on ne renomme ni ne retire jamais une clé. Une trace se
lit ainsi avec la description actuelle jusqu'à sa purge.

## Migrations Critiques

### Strong Migrations

Utilisation de `strong_migrations` gem pour éviter :
- ❌ Ajout colonne NOT NULL sans default (lock table)
- ❌ Changement type colonne (réindexation)
- ❌ Suppression colonne sans safety_assured
- ❌ Ajout index sans algorithm: :concurrently

**Exemple safe** :
```ruby
# Ajout colonne avec default safe
def change
  add_column :attachments, :retry_count, :integer, default: 0, null: false
end

# Index concurrent (pas de lock)
disable_ddl_transaction!
def change
  add_index :attachments, :processing_status, algorithm: :concurrently
end
```
