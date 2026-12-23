/* ============================================================
 Users, roles, permissions, secrets and config settings
 ============================================================ */

/* ============================================================
 Enums
 ============================================================ */
CREATE TYPE blood_group_enum AS ENUM ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-');
CREATE TYPE auth_type_enum AS ENUM ('password', 'google', 'outlook', 'apple');
/* permission types: parent, create, read, update, archive, delete */
CREATE TYPE permission_type_enum AS ENUM (
    'parent',
    'create',
    'read',
    'update',
    'archive',
    'delete'
);

/* ============================================================
 USERS
 ============================================================ */
CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    "statusId" INT NOT NULL REFERENCES lookups(id),
    /* lookupType for user status */
    "isSystemUser" BOOLEAN NOT NULL DEFAULT FALSE,
    code VARCHAR(10) UNIQUE NOT NULL,
    "firstName" VARCHAR(255),
    "middleName" VARCHAR(255),
    "lastName" VARCHAR(255),
    "birthDate" DATE,
    gender VARCHAR(50),
    "bloodGroup" blood_group_enum,
    "profilePictureBucketKey" TEXT,
    "knownLanguages" INT [],
    /* Array of lookup IDs referencing languages in lookups table */
    email VARCHAR(255) UNIQUE,
    "emailVerifiedAt" TIMESTAMPTZ,
    "mobileNumber" VARCHAR(50),
    "mobileVerifiedAt" TIMESTAMPTZ,
    "hashPassword" TEXT,
    "isPasswordTemporary" BOOLEAN NOT NULL DEFAULT TRUE,
    "passwordUpdatedAt" TIMESTAMPTZ,
    "authType" auth_type_enum,
    "otpCode" VARCHAR(20),
    "otpExpiresAt" TIMESTAMPTZ,
    "googleId" VARCHAR(255),
    "googleProviderData" JSONB,
    "outlookId" VARCHAR(255),
    "outlookProviderData" JSONB,
    "appleId" VARCHAR(255),
    "appleProviderData" JSONB,
    "lastLoginAt" TIMESTAMPTZ,
    "timezoneId" INT REFERENCES lookups(id),
    address VARCHAR(255),
    address2 VARCHAR(255),
    city VARCHAR(255),
    state VARCHAR(255),
    "postalCode" VARCHAR(20),
    country VARCHAR(255),
    latitude NUMERIC,
    longitude NUMERIC,
    "activatedAt" TIMESTAMPTZ,
    "activatedBy" INT REFERENCES users(id),
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT REFERENCES users(id),
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT REFERENCES users(id),
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT REFERENCES users(id),
    CONSTRAINT "chk_users_statusId_lookup_type" CHECK (
        validate_main_lookup_type("statusId", 'systemUserStatus')
    ),
    CONSTRAINT "chk_users_timezoneId_lookup_type" CHECK (
        validate_main_lookup_type("timezoneId", 'timezone')
    )
);

/* Codes of users created from the system user screen: SU0001, SU0002, ... */
CREATE SEQUENCE system_user_code_seq START 1;


CREATE TRIGGER trg_users_sanitize_email
    BEFORE INSERT OR UPDATE OF email
    ON users
    FOR EACH ROW
    EXECUTE FUNCTION sanitize_email_trigger('email');

/*
 Foreign keys from lookup_types, lookup_groups and lookups to users
 (DEFERRABLE to handle the circular dependency: users."statusId" references
 lookups). Added now that users exists.
 */
ALTER TABLE lookup_types
    ADD CONSTRAINT "fk_lookup_types_createdBy" FOREIGN KEY ("createdBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT "fk_lookup_types_updatedBy" FOREIGN KEY ("updatedBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT "fk_lookup_types_archivedBy" FOREIGN KEY ("archivedBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE lookup_groups
    ADD CONSTRAINT "fk_lookup_groups_createdBy" FOREIGN KEY ("createdBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT "fk_lookup_groups_updatedBy" FOREIGN KEY ("updatedBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT "fk_lookup_groups_archivedBy" FOREIGN KEY ("archivedBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE lookups
    ADD CONSTRAINT "fk_lookups_createdBy" FOREIGN KEY ("createdBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT "fk_lookups_updatedBy" FOREIGN KEY ("updatedBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT "fk_lookups_archivedBy" FOREIGN KEY ("archivedBy") REFERENCES users(id) DEFERRABLE INITIALLY DEFERRED;

/* ============================================================
 DB SECRETS
 ============================================================ */
CREATE TABLE db_secrets (
    id SERIAL PRIMARY KEY,
    "keyName" VARCHAR(255) UNIQUE NOT NULL,
    "value" TEXT NULL,
    "description" TEXT,
    "kmsKeyId" VARCHAR(255),
    "isEncrypted" BOOLEAN NOT NULL DEFAULT FALSE,
    "isSensitive" BOOLEAN NOT NULL DEFAULT FALSE,
    "sortOrder" INT NOT NULL DEFAULT 0,
    "isSystem" BOOLEAN NOT NULL DEFAULT FALSE,
    "isActive" BOOLEAN NOT NULL DEFAULT FALSE,
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT REFERENCES users(id),
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT REFERENCES users(id),
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT REFERENCES users(id)
);

/* ============================================================
 ROLES
 ============================================================ */
CREATE TABLE roles (
    id SERIAL PRIMARY KEY,
    code VARCHAR(10) UNIQUE NOT NULL,
    "keyName" VARCHAR(100) UNIQUE NOT NULL,
    name VARCHAR(255) UNIQUE NOT NULL,
    description TEXT,
    "sortOrder" INT NOT NULL DEFAULT 0,
    "isSystem" BOOLEAN NOT NULL DEFAULT FALSE,
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT REFERENCES users(id),
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT REFERENCES users(id),
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT REFERENCES users(id)
);

/* ============================================================
 PERMISSIONS
 ============================================================ */
CREATE TABLE permissions (
    id SERIAL PRIMARY KEY,
    "keyName" VARCHAR(100) UNIQUE NOT NULL,
    name VARCHAR(255) UNIQUE NOT NULL,
    "shortName" VARCHAR(50),
    description TEXT,
    type permission_type_enum NOT NULL,
    "sortOrder" INT NOT NULL DEFAULT 0,
    "isSystem" BOOLEAN NOT NULL DEFAULT FALSE,
    "parentPermissionId" INT REFERENCES permissions(id),
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT REFERENCES users(id),
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT REFERENCES users(id),
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT REFERENCES users(id)
);

/* ============================================================
 USER ROLES XREF
 ============================================================ */
CREATE TABLE user_roles_xref (
    id SERIAL PRIMARY KEY,
    "userId" INT NOT NULL REFERENCES users(id),
    "roleId" INT NOT NULL REFERENCES roles(id),
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT REFERENCES users(id),
    UNIQUE ("userId", "roleId")
);

/* ============================================================
 ROLE PERMISSIONS XREF
 ============================================================ */
CREATE TABLE role_permissions_xref (
    id SERIAL PRIMARY KEY,
    "roleId" INT NOT NULL REFERENCES roles(id),
    "permissionId" INT NOT NULL REFERENCES permissions(id),
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT REFERENCES users(id),
    UNIQUE ("roleId", "permissionId")
);

/* ============================================================
 Auto-grant every new permission to the superAdmin role
 ============================================================ */
CREATE OR REPLACE FUNCTION grant_permission_to_super_admin()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = main
AS $$
BEGIN
  INSERT INTO role_permissions_xref ("roleId", "permissionId", "createdAt")
  SELECT r.id, NEW.id, NOW()
  FROM roles r
  WHERE r."keyName" = 'superAdmin'
    AND r."isArchived" = false
  ON CONFLICT ("roleId", "permissionId") DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_permissions_grant_super_admin
  AFTER INSERT ON permissions
  FOR EACH ROW
  EXECUTE FUNCTION grant_permission_to_super_admin();

/* ============================================================
 CONFIG SETTINGS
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
  "isSystem" BOOLEAN NOT NULL DEFAULT FALSE,
  "isActive" BOOLEAN NOT NULL DEFAULT TRUE,
  "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  "createdBy" INT REFERENCES users(id),
  "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  "updatedBy" INT REFERENCES users(id),
  "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
  "archivedAt" TIMESTAMPTZ,
  "archivedBy" INT REFERENCES users(id)
);
CREATE INDEX config_settings_configtypeid_isactive_idx ON config_settings ("configTypeId", "isActive");
