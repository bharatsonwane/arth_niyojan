/* ============================================================
 Lookup tables and shared helper functions

 lookup_types / lookup_groups / lookups are created before users because
 users."statusId" references lookups. Their createdBy / updatedBy / archivedBy
 foreign keys to users are added in 004 once users exists (DEFERRABLE, to
 handle the circular dependency).
 ============================================================ */

/* ============================================================
 LOOKUP TYPES e.g. systemUserStatus, timezone
 ============================================================ */
CREATE TABLE lookup_types (
    id SERIAL PRIMARY KEY,
    code VARCHAR(10) UNIQUE NOT NULL,
    "keyName" VARCHAR(255) UNIQUE NOT NULL,
    name VARCHAR(255) UNIQUE NOT NULL,
    "isSystem" BOOLEAN NOT NULL,
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT,
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT,
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT
);

/* ============================================================
 LOOKUP GROUPS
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
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT,
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT,
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT,
    CONSTRAINT "uniqueLookupGroupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName"),
    CONSTRAINT "uniqueLookupGroupNamePerType" UNIQUE ("lookupTypeId", name)
);

/* ============================================================
 LOOKUPS e.g. active, inactive, pending
 ============================================================ */
CREATE TABLE lookups (
    id SERIAL PRIMARY KEY,
    code VARCHAR(10) UNIQUE NOT NULL,
    "lookupTypeId" INT NOT NULL REFERENCES lookup_types(id),
    "lookupGroupId" INT REFERENCES lookup_groups(id),
    "keyName" VARCHAR(100) NOT NULL,
    name VARCHAR(255) NOT NULL,
    description TEXT,
    "sortOrder" INT NOT NULL DEFAULT 0,
    "isSystem" BOOLEAN NOT NULL DEFAULT FALSE,
    "createdAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "createdBy" INT,
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updatedBy" INT,
    "isArchived" BOOLEAN NOT NULL DEFAULT FALSE,
    "archivedAt" TIMESTAMPTZ,
    "archivedBy" INT,
    CONSTRAINT "uniqueLookupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName"),
    CONSTRAINT "uniqueLookupNamePerType" UNIQUE ("lookupTypeId", name)
);

/* ============================================================
 Helper function to validate lookup type by keyName
 ============================================================ */
CREATE OR REPLACE FUNCTION validate_main_lookup_type(p_lookup_id INT, p_expected_key TEXT) RETURNS BOOLEAN LANGUAGE plpgsql
SET search_path = main
AS $$
DECLARE v_exists BOOLEAN;
BEGIN -- Allow NULL values to pass when the referencing column is nullable
IF p_lookup_id IS NULL THEN RETURN TRUE;
END IF;
-- Allow restoration to proceed if lookups table is not yet populated
IF NOT EXISTS (SELECT 1 FROM lookups LIMIT 1) THEN RETURN TRUE;
END IF;
SELECT EXISTS (
        SELECT 1
        FROM lookups l
            JOIN lookup_types lt ON lt.id = l."lookupTypeId"
        WHERE l.id = p_lookup_id
            AND lt."keyName" = p_expected_key
    ) INTO v_exists;
RETURN v_exists;
END;
$$;

/* ============================================================
 Email sanitize helpers
 - validate whitespace + basic format
 - return lowercased trimmed value
 ============================================================ */
CREATE OR REPLACE FUNCTION sanitize_email(p_email text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = main, public
AS $$
DECLARE
    v text;
BEGIN
    IF p_email IS NULL THEN
        RETURN NULL;
    END IF;

    v := btrim(p_email);
    IF v = '' THEN
        RETURN NULL;
    END IF;

    -- Support inbound "Display Name <user@domain.com>" forms
    IF v ~ '<' THEN
        v := substring(v FROM '<([^>]+)>');
        IF v IS NULL THEN
            RAISE EXCEPTION 'invalid email format: %', p_email
                USING ERRCODE = 'check_violation';
        END IF;
        v := btrim(v);
    END IF;

    IF v = '' THEN
        RETURN NULL;
    END IF;

    IF v ~ '[[:space:]]' THEN
        RAISE EXCEPTION 'email must not contain whitespace: %', p_email
            USING ERRCODE = 'check_violation';
    END IF;

    IF v !~* '^[^@]+@[^@]+\.[^@]+$' THEN
        RAISE EXCEPTION 'invalid email format: %', p_email
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN lower(v);
END;
$$;

CREATE OR REPLACE FUNCTION sanitize_email_trigger()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = main, public
AS $$
DECLARE
    col text;
    val text;
    sanitized text;
    new_json jsonb;
BEGIN
    IF TG_NARGS < 1 THEN
        RAISE EXCEPTION 'sanitize_email_trigger requires at least one column name argument';
    END IF;

    new_json := to_jsonb(NEW);
    FOREACH col IN ARRAY TG_ARGV LOOP
        val := new_json ->> col;
        sanitized := sanitize_email(val);
        new_json := new_json || jsonb_build_object(col, sanitized);
    END LOOP;

    NEW := jsonb_populate_record(NEW, new_json);
    RETURN NEW;
END;
$$;
