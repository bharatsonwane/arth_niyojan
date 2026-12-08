/* ============================================================
 TENANT SYSTEM ACCESS STATUS
 not_enabled -> migration_in_progress -> enabled, or migration_failed when the
 tenant schema migration fails.
 ============================================================ */
CREATE TYPE system_access_status_enum AS ENUM (
    'not_enabled',
    'migration_in_progress',
    'migration_failed',
    'enabled'
);

/* ============================================================
 TENANTS
 One row per tenant; each non-archived tenant gets a tenant_<id> schema.
 ============================================================ */
CREATE TABLE tenants (
    id SERIAL PRIMARY KEY,
    "keyName" VARCHAR(255) UNIQUE NOT NULL,
    name VARCHAR(255) UNIQUE NOT NULL,
    code VARCHAR(255) UNIQUE,
    email VARCHAR(255) UNIQUE NOT NULL,
    "phoneNumber" VARCHAR(255),
    "addressLine1" VARCHAR(255),
    "addressLine2" VARCHAR(255),
    city VARCHAR(255),
    state VARCHAR(255),
    "postalCode" VARCHAR(20),
    "timeZoneId" INT REFERENCES lookups(id),
    "systemAccessStatus" system_access_status_enum NOT NULL DEFAULT 'not_enabled',
    "isActive" BOOLEAN NOT NULL DEFAULT FALSE,
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT REFERENCES users(id),
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT REFERENCES users(id),
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT REFERENCES users(id),
    CONSTRAINT "chk_tenants_timeZoneId_lookup_type" CHECK (
        validate_main_lookup_type("timeZoneId", 'timezone')
    )
);

CREATE TRIGGER trg_tenants_sanitize_email
    BEFORE INSERT OR UPDATE OF email ON tenants
    FOR EACH ROW EXECUTE FUNCTION sanitize_email_trigger('email');
