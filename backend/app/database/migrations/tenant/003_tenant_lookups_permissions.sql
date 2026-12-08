/* ============================================================
 Lookups, permissions, roles, secrets and config settings
 Generated tables are listed in dependency order; foreign keys to tables created later in this
 migration set are added after those tables exist.
 ============================================================ */

/* ============================================================
 TENANT ENUM: permission_type_enum
 ============================================================ */
CREATE TYPE permission_type_enum AS ENUM ('parent', 'create', 'read', 'update', 'archive', 'delete');

/* ============================================================
 TENANT LOOKUP TYPES
 ============================================================ */
CREATE TABLE lookup_types (
  id SERIAL PRIMARY KEY,
  code VARCHAR(10) UNIQUE NOT NULL,
  "keyName" VARCHAR(255) UNIQUE NOT NULL,
  name VARCHAR(255) UNIQUE NOT NULL,
  "isSystem" BOOLEAN NOT NULL,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id)
);

/* ============================================================
 TENANT LOOKUP GROUPS
 ============================================================ */
CREATE TABLE lookup_groups (
  id SERIAL PRIMARY KEY,
  code VARCHAR(10) UNIQUE NOT NULL,
  "lookupTypeId" INT NOT NULL REFERENCES lookup_types(id),
  "keyName" VARCHAR(255) UNIQUE NOT NULL,
  name VARCHAR(255) NOT NULL,
  description TEXT,
  "sortOrder" INT NOT NULL DEFAULT 0,
  "isSystem" BOOLEAN NOT NULL,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id),
  CONSTRAINT "uniqueLookupGroupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName"),
  CONSTRAINT "uniqueLookupGroupNamePerType" UNIQUE ("lookupTypeId", name)
);

/* ============================================================
 TENANT LOOKUPS
 ============================================================ */
CREATE TABLE lookups (
  id SERIAL PRIMARY KEY,
  code VARCHAR(10) UNIQUE NOT NULL,
  "lookupTypeId" INT NOT NULL REFERENCES lookup_types(id),
  "parentLookupId" INT REFERENCES lookups(id),
  "lookupGroupId" INT REFERENCES lookup_groups(id),
  "keyName" VARCHAR(100) NOT NULL,
  name VARCHAR(255) NOT NULL,
  description TEXT,
  "sortOrder" INT NOT NULL DEFAULT 0,
  "isSystem" BOOLEAN NOT NULL DEFAULT false,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id),
  CONSTRAINT "uniqueLookupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName")
);

/* ============================================================
 TENANT PERMISSIONS
 ============================================================ */
CREATE TABLE permissions (
  id SERIAL PRIMARY KEY,
  "keyName" VARCHAR(100) UNIQUE NOT NULL,
  name VARCHAR(255) UNIQUE NOT NULL,
  "shortName" VARCHAR(50),
  description TEXT,
  type permission_type_enum NOT NULL,
  "sortOrder" INT NOT NULL DEFAULT 0,
  "isSystem" BOOLEAN NOT NULL DEFAULT false,
  "parentPermissionId" INT REFERENCES permissions(id),
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id)
);
CREATE TRIGGER trg_permissions_grant_tenant_admin AFTER INSERT ON permissions FOR EACH ROW EXECUTE FUNCTION grant_permission_to_tenant_admin();

/* ============================================================
 TENANT ROLES
 ============================================================ */
CREATE TABLE roles (
  id SERIAL PRIMARY KEY,
  code VARCHAR(10) UNIQUE NOT NULL,
  "keyName" VARCHAR(100) UNIQUE NOT NULL,
  name VARCHAR(255) UNIQUE NOT NULL,
  description TEXT,
  "sortOrder" INT NOT NULL DEFAULT 0,
  "isSystem" BOOLEAN NOT NULL DEFAULT false,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id)
);

/* ============================================================
 TENANT ROLE PERMISSIONS XREF
 ============================================================ */
CREATE TABLE role_permissions_xref (
  id SERIAL PRIMARY KEY,
  "roleId" INT NOT NULL REFERENCES roles(id),
  "permissionId" INT NOT NULL REFERENCES permissions(id),
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  CONSTRAINT "role_permissions_xref_roleId_permissionId_key" UNIQUE ("roleId", "permissionId")
);

/* ============================================================
 TENANT USER ROLES XREF
 ============================================================ */
CREATE TABLE user_roles_xref (
  id SERIAL PRIMARY KEY,
  "userId" INT NOT NULL REFERENCES main.users(id),
  "roleId" INT NOT NULL REFERENCES roles(id),
  "isActive" BOOLEAN NOT NULL DEFAULT true,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id),
  CONSTRAINT "user_roles_xref_userId_roleId_key" UNIQUE ("userId", "roleId")
);

/* ============================================================
 TENANT DB SECRETS
 ============================================================ */
CREATE TABLE db_secrets (
  id SERIAL PRIMARY KEY,
  "keyName" VARCHAR(255) UNIQUE NOT NULL,
  value TEXT,
  description TEXT,
  "kmsKeyId" VARCHAR(255),
  "isEncrypted" BOOLEAN NOT NULL DEFAULT false,
  "isSensitive" BOOLEAN NOT NULL DEFAULT false,
  "sortOrder" INT NOT NULL DEFAULT 0,
  "isSystem" BOOLEAN NOT NULL DEFAULT false,
  "isActive" BOOLEAN NOT NULL DEFAULT false,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id)
);

/* ============================================================
 TENANT CONFIG SETTINGS
 ============================================================ */
CREATE TABLE config_settings (
  id SERIAL PRIMARY KEY,
  code VARCHAR(10) UNIQUE NOT NULL,
  "keyName" VARCHAR(255) UNIQUE NOT NULL,
  name VARCHAR(255) NOT NULL,
  description TEXT,
  "configTypeId" INT NOT NULL REFERENCES lookups(id),
  config JSONB NOT NULL DEFAULT '{}'::jsonb,
  "sortOrder" INT NOT NULL DEFAULT 0,
  "isSystem" BOOLEAN NOT NULL DEFAULT false,
  "isActive" BOOLEAN NOT NULL DEFAULT true,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "createdBy" INT REFERENCES main.users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT now(),
  "updatedBy" INT REFERENCES main.users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT false,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES main.users(id)
);
CREATE INDEX config_settings_configtypeid_isactive_idx ON config_settings USING btree ("configTypeId", "isActive");
