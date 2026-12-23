CREATE SCHEMA main;

CREATE TYPE main.auth_type_enum AS ENUM (
    'password',
    'google',
    'outlook',
    'apple'
);

CREATE TYPE main.blood_group_enum AS ENUM (
    'A+',
    'A-',
    'B+',
    'B-',
    'AB+',
    'AB-',
    'O+',
    'O-'
);

CREATE TYPE main.permission_type_enum AS ENUM (
    'parent',
    'create',
    'read',
    'update',
    'archive',
    'delete'
);

CREATE TYPE main.system_access_status_enum AS ENUM (
    'not_enabled',
    'migration_in_progress',
    'migration_failed',
    'enabled'
);

CREATE FUNCTION main."auditTriggerFn"() RETURNS trigger
    LANGUAGE plpgsql
    AS $_$
DECLARE pkColumn TEXT := TG_ARGV [0];
vRecordId TEXT;
vChangedBy TEXT;
diffSet JSONB := '{}'::jsonb;
k TEXT;
oldRow JSONB;
newRow JSONB;
BEGIN oldRow := to_jsonb(OLD);
newRow := to_jsonb(NEW);
EXECUTE format('SELECT ($1).%I', pkColumn) INTO vRecordId USING CASE
    WHEN TG_OP = 'DELETE' THEN OLD
    ELSE NEW
END;
/* App user id from session (set by DbManager.connection); NULL if not authenticated */
vChangedBy := NULLIF(
    trim(
        split_part(current_setting('app.user_id', true), ':', 1)
    ),
    ''
);
/* UPDATE (diff only) */
IF TG_OP = 'UPDATE' THEN FOR k IN
SELECT jsonb_object_keys(newRow) LOOP IF oldRow->k IS DISTINCT
FROM newRow->k THEN diffSet := diffSet || jsonb_build_object(k, newRow->k);
END IF;
END LOOP;
IF diffSet = '{}'::jsonb THEN RETURN NEW;
END IF;
EXECUTE format(
    'INSERT INTO %I.%I ("recordId", "operation", "beforeSnapshot", "changeSet", "performedBy", "performedByPgUser")
             VALUES ($1, $2, $3, $4, $5, current_user)',
    TG_TABLE_SCHEMA,
    'audit_' || TG_TABLE_NAME
) USING vRecordId,
TG_OP,
oldRow,
diffSet,
vChangedBy;
RETURN NEW;
END IF;
/* DELETE */
IF TG_OP = 'DELETE' THEN EXECUTE format(
    'INSERT INTO %I.%I ("recordId", "operation", "beforeSnapshot", "performedBy", "performedByPgUser")
             VALUES ($1, $2, $3, $4, current_user)',
    TG_TABLE_SCHEMA,
    'audit_' || TG_TABLE_NAME
) USING vRecordId,
TG_OP,
oldRow,
vChangedBy;
RETURN OLD;
END IF;
END;
$_$;

CREATE FUNCTION main."autoAuditOnAlterTable"() RETURNS event_trigger
    LANGUAGE plpgsql
    AS $_$
DECLARE
obj RECORD;
sch TEXT;
tbl TEXT;
function_exists BOOLEAN;
BEGIN
FOR obj IN
SELECT *
FROM pg_event_trigger_ddl_commands()
WHERE command_tag = 'ALTER TABLE'
    AND object_type IN ('table', 'table column') LOOP
SELECT n.nspname,
    c.relname INTO sch,
    tbl
FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.oid = obj.objid
    AND c.relkind = 'r';
IF tbl IS NULL
OR tbl LIKE 'audit\_%'
OR tbl = 'migrations' THEN CONTINUE;
END IF;
SELECT EXISTS (
        SELECT 1
        FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = sch
            AND p.proname = 'syncAuditColumnNames'
    ) INTO function_exists;
IF function_exists THEN BEGIN EXECUTE format('SELECT %I."syncAuditColumnNames"($1, $2)', sch) USING sch,
tbl;
EXCEPTION
WHEN OTHERS THEN RAISE WARNING 'syncAuditColumnNames failed for %.%: %',
sch,
tbl,
SQLERRM;
END;
END IF;
END LOOP;
END;
$_$;

CREATE FUNCTION main."autoAuditOnCreateTable"() RETURNS event_trigger
    LANGUAGE plpgsql
    AS $_$
DECLARE obj RECORD;
table_name TEXT;
function_exists BOOLEAN;
BEGIN FOR obj IN
SELECT *
FROM pg_event_trigger_ddl_commands()
WHERE command_tag = 'CREATE TABLE'
    AND object_type = 'table'
    AND schema_name NOT IN ('pg_catalog', 'information_schema', 'pg_toast')
    /* Skip system schemas */
    LOOP
    /* Get table name from pg_class using objid */
SELECT c.relname INTO table_name
FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.oid = obj.objid
    AND n.nspname = obj.schema_name;
/* Skip if table name not found */
IF table_name IS NULL THEN CONTINUE;
END IF;
/* Skip audit tables and umzug migrations log only */
IF table_name LIKE 'audit_%'
OR table_name = 'migrations' THEN CONTINUE;
END IF;
/* Verify that createAuditForTable exists in the target schema before calling */
SELECT EXISTS (
        SELECT 1
        FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = obj.schema_name
            AND p.proname = 'createAuditForTable'
    ) INTO function_exists;
/* Only call if function exists in the target schema */
IF function_exists THEN EXECUTE format(
    'SELECT %I."createAuditForTable"($1, $2)',
    obj.schema_name
) USING obj.schema_name,
table_name;
END IF;
END LOOP;
END;
$_$;

CREATE FUNCTION main."createAuditForTable"(schemaname text, tablename text, pkcolumn text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql
    AS $_$
DECLARE detectedPk TEXT;
BEGIN
/* Skip audit tables themselves */
IF tableName LIKE 'audit_%' THEN RETURN;
END IF;
/* Skip umzug file-level migrations log only.
 schema_migration_states is audited like other tables. */
IF tableName = 'migrations' THEN RETURN;
END IF;
/* Detect primary key if not provided */
IF pkColumn IS NULL THEN detectedPk := "getPrimaryKeyColumn"(schemaName, tableName);
IF detectedPk IS NULL THEN
/* Skip tables without primary key */
RETURN;
END IF;
pkColumn := detectedPk;
END IF;
/* Create audit table */
EXECUTE format(
    'CREATE TABLE IF NOT EXISTS %I.%I (
            "auditId"         BIGSERIAL PRIMARY KEY,
            "recordId"        TEXT NOT NULL,
            "operation"       TEXT NOT NULL,
            "beforeSnapshot" JSONB,
            "changeSet"      JSONB,
            "performedAt"      TIMESTAMPTZ DEFAULT NOW(),
            "performedBy"      TEXT,
            "performedByPgUser" TEXT
        )',
    schemaName,
    'audit_' || tableName
);
/* Create trigger if not exists */
EXECUTE format(
    'DO $do$
         DECLARE
             v_table_oid OID;
         BEGIN
             SELECT c.oid INTO v_table_oid
             FROM pg_class c
             JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE n.nspname = %L
               AND c.relname = %L;
             
             IF NOT EXISTS (
                 SELECT 1 FROM pg_trigger
                 WHERE tgname = %L
                   AND tgrelid = v_table_oid
             ) THEN
                 CREATE TRIGGER %I
                 AFTER UPDATE OR DELETE
                 ON %I.%I
                 FOR EACH ROW
                 EXECUTE FUNCTION %I."auditTriggerFn"(%L);
             END IF;
         END
         $do$;',
    schemaName,
    tableName,
    tableName || 'AuditTrigger',
    tableName || 'AuditTrigger',
    schemaName,
    tableName,
    schemaName,
    pkColumn
);
/* No-op update guard: only for tables that have an "updatedAt" column */
IF EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = schemaName
        AND table_name = tableName
        AND column_name = 'updatedAt'
)
AND NOT EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE tgname = 'zz_skip_noop_update'
        AND tgrelid = format('%I.%I', schemaName, tableName)::regclass
) THEN EXECUTE format(
    'CREATE TRIGGER zz_skip_noop_update
         BEFORE UPDATE
         ON %I.%I
         FOR EACH ROW
         EXECUTE FUNCTION %I."skipNoopUpdateFn"()',
    schemaName,
    tableName,
    schemaName
);
END IF;
/* Remember the table's column names so a later rename can be followed
   into the audit history (section 3b) */
EXECUTE format('SELECT %I."syncAuditColumnNames"($1, $2)', schemaName) USING schemaName,
tableName;
END;
$_$;

CREATE FUNCTION main."getPrimaryKeyColumn"(schemaname text, tablename text) RETURNS text
    LANGUAGE plpgsql
    AS $$
DECLARE pkColumn TEXT;
BEGIN
SELECT a.attname INTO pkColumn
FROM pg_index i
    JOIN pg_attribute a ON a.attrelid = i.indrelid
    AND a.attnum = ANY(i.indkey)
    JOIN pg_class c ON c.oid = i.indrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE i.indisprimary = TRUE
    AND n.nspname = schemaName
    AND c.relname = tableName
LIMIT 1;
RETURN pkColumn;
END;
$$;

CREATE FUNCTION main.grant_permission_to_super_admin() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'main'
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

CREATE FUNCTION main."rebuildAuditColumnRegistry"(schemaname text) RETURNS void
    LANGUAGE plpgsql
    AS $_$
DECLARE r RECORD;
BEGIN
FOR r IN
SELECT c.relname::text AS "tableName"
FROM pg_class c
WHERE c.relnamespace = schemaName::regnamespace
    AND c.relkind = 'r'
    AND c.relname NOT LIKE 'audit\_%'
    AND c.relname <> 'migrations' LOOP EXECUTE format('SELECT %I."syncAuditColumnNames"($1, $2)', schemaName) USING schemaName,
r."tableName";
END LOOP;
END;
$_$;

CREATE FUNCTION main.sanitize_email(p_email text) RETURNS text
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO 'main', 'public'
    AS $_$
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
$_$;

CREATE FUNCTION main.sanitize_email_trigger() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'main', 'public'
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

CREATE FUNCTION main."skipNoopUpdateFn"() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
oldRow JSONB := to_jsonb(OLD);
newRow JSONB := to_jsonb(NEW);
keep JSONB := '{}'::jsonb;
BEGIN
IF (oldRow - 'updatedAt' - 'updatedBy') IS DISTINCT FROM (newRow - 'updatedAt' - 'updatedBy') THEN
RETURN NEW;
END IF;
IF oldRow ? 'updatedAt' THEN keep := keep || jsonb_build_object('updatedAt', oldRow->'updatedAt');
END IF;
IF oldRow ? 'updatedBy' THEN keep := keep || jsonb_build_object('updatedBy', oldRow->'updatedBy');
END IF;
NEW := jsonb_populate_record(NEW, keep);
RETURN NEW;
END;
$$;

CREATE FUNCTION main."syncAuditColumnNames"(schemaname text, tablename text) RETURNS void
    LANGUAGE plpgsql
    AS $_$
DECLARE
r RECORD;
reg TEXT := 'audit_column_registry';
auditTable TEXT := 'audit_' || tableName;
tableRef TEXT := format('%I.%I', schemaName, tableName);
tableOid OID;
oldName TEXT;
oldAudit TEXT;
pkRenamed BOOLEAN := FALSE;
pkColumn TEXT;
BEGIN
IF to_regclass(format('%I.%I', schemaName, reg)) IS NULL
OR to_regclass(tableRef) IS NULL THEN RETURN;
END IF;
tableOid := tableRef::regclass::oid;
/* Table rename: the registry knows this OID under another name */
EXECUTE format(
    'SELECT "tableName" FROM %I.%I WHERE "tableOid" = $1 LIMIT 1',
    schemaName,
    reg
) INTO oldName USING tableOid;
IF oldName IS NOT NULL AND oldName <> tableName THEN oldAudit := 'audit_' || oldName;
IF to_regclass(format('%I.%I', schemaName, oldAudit)) IS NOT NULL THEN IF to_regclass(format('%I.%I', schemaName, auditTable)) IS NOT NULL THEN RAISE WARNING 'audit table %.% already exists; %.% was not renamed',
schemaName,
auditTable,
schemaName,
oldAudit;
ELSE EXECUTE format('ALTER TABLE %I.%I RENAME TO %I', schemaName, oldAudit, auditTable);
IF to_regclass(format('%I.%I', schemaName, oldAudit || '_auditId_seq')) IS NOT NULL THEN EXECUTE format(
    'ALTER SEQUENCE %I.%I RENAME TO %I',
    schemaName,
    oldAudit || '_auditId_seq',
    auditTable || '_auditId_seq'
);
END IF;
IF EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = format('%I.%I', schemaName, auditTable)::regclass
        AND conname = oldAudit || '_pkey'
) THEN EXECUTE format(
    'ALTER TABLE %I.%I RENAME CONSTRAINT %I TO %I',
    schemaName,
    auditTable,
    oldAudit || '_pkey',
    auditTable || '_pkey'
);
END IF;
END IF;
END IF;
IF EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE tgrelid = tableRef::regclass
        AND tgname = oldName || 'AuditTrigger'
) THEN EXECUTE format(
    'ALTER TRIGGER %I ON %I.%I RENAME TO %I',
    oldName || 'AuditTrigger',
    schemaName,
    tableName,
    tableName || 'AuditTrigger'
);
END IF;
EXECUTE format(
    'UPDATE %I.%I SET "tableName" = %L WHERE "tableName" = %L',
    schemaName,
    reg,
    tableName,
    oldName
);
END IF;
IF to_regclass(format('%I.%I', schemaName, auditTable)) IS NULL THEN RETURN;
END IF;
pkColumn := "getPrimaryKeyColumn"(schemaName, tableName);
FOR r IN EXECUTE format(
    'SELECT g."columnName" AS "oldName", a.attname::text AS "newName"
         FROM %I.%I g
         JOIN pg_attribute a
           ON a.attrelid = %L::regclass
          AND a.attnum = g."attnum"
          AND a.attnum > 0
          AND NOT a.attisdropped
         WHERE g."tableName" = %L
           AND g."tableOid" = %L::oid
           AND g."columnName" <> a.attname::text',
    schemaName,
    reg,
    tableRef,
    tableName,
    tableOid
) LOOP
EXECUTE format(
    'UPDATE %1$I.%2$I SET
             "changeSet" = CASE WHEN "changeSet" ? %3$L
                 THEN ("changeSet" - %3$L) || jsonb_build_object(%4$L, "changeSet" -> %3$L)
                 ELSE "changeSet" END,
             "beforeSnapshot" = CASE WHEN "beforeSnapshot" ? %3$L
                 THEN ("beforeSnapshot" - %3$L) || jsonb_build_object(%4$L, "beforeSnapshot" -> %3$L)
                 ELSE "beforeSnapshot" END
         WHERE "changeSet" ? %3$L OR "beforeSnapshot" ? %3$L',
    schemaName,
    auditTable,
    r."oldName",
    r."newName"
);
IF r."newName" = pkColumn THEN pkRenamed := TRUE;
END IF;
END LOOP;
/* Refresh the registry: renames, added columns and dropped columns */
EXECUTE format(
    'DELETE FROM %I.%I
         WHERE "tableName" = %L
            OR "tableName" NOT IN (
                SELECT relname::text FROM pg_class
                WHERE relnamespace = %L::regnamespace AND relkind = ''r''
            )',
    schemaName,
    reg,
    tableName,
    schemaName
);
EXECUTE format(
    'INSERT INTO %I.%I ("tableName", "tableOid", "attnum", "columnName")
         SELECT %L, %L::oid, a.attnum, a.attname::text
         FROM pg_attribute a
         WHERE a.attrelid = %L::regclass AND a.attnum > 0 AND NOT a.attisdropped',
    schemaName,
    reg,
    tableName,
    tableOid,
    tableRef
);
/* The audit trigger names the key column: recreate it for a renamed key */
IF pkRenamed THEN EXECUTE format(
    'DROP TRIGGER IF EXISTS %I ON %I.%I',
    tableName || 'AuditTrigger',
    schemaName,
    tableName
);
EXECUTE format('SELECT %I."createAuditForTable"($1, $2)', schemaName) USING schemaName,
tableName;
END IF;
END;
$_$;

CREATE FUNCTION main.validate_main_lookup_type(p_lookup_id integer, p_expected_key text) RETURNS boolean
    LANGUAGE plpgsql
    SET search_path TO 'main'
    AS $$
DECLARE v_exists BOOLEAN;
BEGIN -- Allow NULL values to pass when the referencing column is nullable
IF p_lookup_id IS NULL THEN RETURN TRUE;
END IF;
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

CREATE TABLE main.audit_column_registry (
    "tableName" text NOT NULL,
    "tableOid" oid NOT NULL,
    attnum integer NOT NULL,
    "columnName" text NOT NULL
);

CREATE TABLE main.audit_config_settings (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_config_settings_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_config_settings_auditId_seq" OWNED BY main.audit_config_settings."auditId";

CREATE TABLE main.audit_db_secrets (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_db_secrets_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_db_secrets_auditId_seq" OWNED BY main.audit_db_secrets."auditId";

CREATE TABLE main.audit_lookup_groups (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_lookup_groups_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_lookup_groups_auditId_seq" OWNED BY main.audit_lookup_groups."auditId";

CREATE TABLE main.audit_lookup_types (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_lookup_types_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_lookup_types_auditId_seq" OWNED BY main.audit_lookup_types."auditId";

CREATE TABLE main.audit_lookups (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_lookups_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_lookups_auditId_seq" OWNED BY main.audit_lookups."auditId";

CREATE TABLE main.audit_permissions (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_permissions_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_permissions_auditId_seq" OWNED BY main.audit_permissions."auditId";

CREATE TABLE main.audit_role_permissions_xref (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_role_permissions_xref_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_role_permissions_xref_auditId_seq" OWNED BY main.audit_role_permissions_xref."auditId";

CREATE TABLE main.audit_roles (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_roles_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_roles_auditId_seq" OWNED BY main.audit_roles."auditId";

CREATE TABLE main.audit_schema_migration_states (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_schema_migration_states_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_schema_migration_states_auditId_seq" OWNED BY main.audit_schema_migration_states."auditId";

CREATE TABLE main.audit_tenants (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_tenants_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_tenants_auditId_seq" OWNED BY main.audit_tenants."auditId";

CREATE TABLE main.audit_user_roles_xref (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_user_roles_xref_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_user_roles_xref_auditId_seq" OWNED BY main.audit_user_roles_xref."auditId";

CREATE TABLE main.audit_users (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE main."audit_users_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main."audit_users_auditId_seq" OWNED BY main.audit_users."auditId";

CREATE TABLE main.config_settings (
    id integer NOT NULL,
    code character varying(10) NOT NULL,
    "keyName" character varying(255) NOT NULL,
    name character varying(255) NOT NULL,
    description text,
    "configTypeId" integer NOT NULL,
    config jsonb DEFAULT '{}'::jsonb NOT NULL,
    "sortOrder" integer DEFAULT 0 NOT NULL,
    "isSystem" boolean DEFAULT false NOT NULL,
    "isActive" boolean DEFAULT true NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE SEQUENCE main.config_settings_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.config_settings_id_seq OWNED BY main.config_settings.id;

CREATE TABLE main.db_secrets (
    id integer NOT NULL,
    "keyName" character varying(255) NOT NULL,
    value text,
    description text,
    "kmsKeyId" character varying(255),
    "isEncrypted" boolean DEFAULT false NOT NULL,
    "isSensitive" boolean DEFAULT false NOT NULL,
    "sortOrder" integer DEFAULT 0 NOT NULL,
    "isSystem" boolean DEFAULT false NOT NULL,
    "isActive" boolean DEFAULT false NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE SEQUENCE main.db_secrets_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.db_secrets_id_seq OWNED BY main.db_secrets.id;

CREATE TABLE main.lookup_groups (
    id integer NOT NULL,
    code character varying(10) NOT NULL,
    "lookupTypeId" integer NOT NULL,
    "keyName" character varying(255) NOT NULL,
    name character varying(255) NOT NULL,
    description text,
    "sortOrder" integer DEFAULT 0 NOT NULL,
    "isSystem" boolean NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE SEQUENCE main.lookup_groups_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.lookup_groups_id_seq OWNED BY main.lookup_groups.id;

CREATE TABLE main.lookup_types (
    id integer NOT NULL,
    code character varying(10) NOT NULL,
    "keyName" character varying(255) NOT NULL,
    name character varying(255) NOT NULL,
    "isSystem" boolean NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE SEQUENCE main.lookup_types_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.lookup_types_id_seq OWNED BY main.lookup_types.id;

CREATE TABLE main.lookups (
    id integer NOT NULL,
    code character varying(10) NOT NULL,
    "lookupTypeId" integer NOT NULL,
    "lookupGroupId" integer,
    "keyName" character varying(100) NOT NULL,
    name character varying(255) NOT NULL,
    description text,
    "sortOrder" integer DEFAULT 0 NOT NULL,
    "isSystem" boolean DEFAULT false NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE SEQUENCE main.lookups_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.lookups_id_seq OWNED BY main.lookups.id;

CREATE TABLE main.migrations (
    version bigint NOT NULL,
    name text NOT NULL,
    md5 text NOT NULL,
    run_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE main.permissions (
    id integer NOT NULL,
    "keyName" character varying(100) NOT NULL,
    name character varying(255) NOT NULL,
    "shortName" character varying(50),
    description text,
    type main.permission_type_enum NOT NULL,
    "sortOrder" integer DEFAULT 0 NOT NULL,
    "isSystem" boolean DEFAULT false NOT NULL,
    "parentPermissionId" integer,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE SEQUENCE main.permissions_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.permissions_id_seq OWNED BY main.permissions.id;

CREATE TABLE main.role_permissions_xref (
    id integer NOT NULL,
    "roleId" integer NOT NULL,
    "permissionId" integer NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer
);

CREATE SEQUENCE main.role_permissions_xref_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.role_permissions_xref_id_seq OWNED BY main.role_permissions_xref.id;

CREATE TABLE main.roles (
    id integer NOT NULL,
    code character varying(10) NOT NULL,
    "keyName" character varying(100) NOT NULL,
    name character varying(255) NOT NULL,
    description text,
    "sortOrder" integer DEFAULT 0 NOT NULL,
    "isSystem" boolean DEFAULT false NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE SEQUENCE main.roles_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.roles_id_seq OWNED BY main.roles.id;

CREATE TABLE main.schema_migration_states (
    "schemaName" character varying(255) NOT NULL,
    "lastMigrationStartedAt" timestamp with time zone,
    "lastMigrationEndedAt" timestamp with time zone,
    "lastMigrationError" text,
    "viewsMd5" text,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL
);

CREATE SEQUENCE main.system_user_code_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

CREATE TABLE main.tenants (
    id integer NOT NULL,
    "keyName" character varying(255) NOT NULL,
    name character varying(255) NOT NULL,
    code character varying(255),
    email character varying(255) NOT NULL,
    "phoneNumber" character varying(255),
    "addressLine1" character varying(255),
    "addressLine2" character varying(255),
    city character varying(255),
    state character varying(255),
    "postalCode" character varying(20),
    "timeZoneId" integer,
    "systemAccessStatus" main.system_access_status_enum DEFAULT 'not_enabled'::main.system_access_status_enum NOT NULL,
    "isActive" boolean DEFAULT false NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer,
    CONSTRAINT "chk_tenants_timeZoneId_lookup_type" CHECK (main.validate_main_lookup_type("timeZoneId", 'timezone'::text))
);

CREATE SEQUENCE main.tenants_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.tenants_id_seq OWNED BY main.tenants.id;

CREATE TABLE main.user_roles_xref (
    id integer NOT NULL,
    "userId" integer NOT NULL,
    "roleId" integer NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer
);

CREATE SEQUENCE main.user_roles_xref_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.user_roles_xref_id_seq OWNED BY main.user_roles_xref.id;

CREATE TABLE main.users (
    id integer NOT NULL,
    "statusId" integer NOT NULL,
    "isSystemUser" boolean DEFAULT false NOT NULL,
    code character varying(10) NOT NULL,
    "firstName" character varying(255),
    "middleName" character varying(255),
    "lastName" character varying(255),
    "birthDate" date,
    gender character varying(50),
    "bloodGroup" main.blood_group_enum,
    "profilePictureBucketKey" text,
    "knownLanguages" integer[],
    email character varying(255),
    "emailVerifiedAt" timestamp with time zone,
    "mobileNumber" character varying(50),
    "mobileVerifiedAt" timestamp with time zone,
    "hashPassword" text,
    "isPasswordTemporary" boolean DEFAULT true NOT NULL,
    "passwordUpdatedAt" timestamp with time zone,
    "authType" main.auth_type_enum,
    "otpCode" character varying(20),
    "otpExpiresAt" timestamp with time zone,
    "googleId" character varying(255),
    "googleProviderData" jsonb,
    "outlookId" character varying(255),
    "outlookProviderData" jsonb,
    "appleId" character varying(255),
    "appleProviderData" jsonb,
    "lastLoginAt" timestamp with time zone,
    "timezoneId" integer,
    address character varying(255),
    address2 character varying(255),
    city character varying(255),
    state character varying(255),
    "postalCode" character varying(20),
    country character varying(255),
    latitude numeric,
    longitude numeric,
    "activatedAt" timestamp with time zone,
    "activatedBy" integer,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer,
    CONSTRAINT "chk_users_statusId_lookup_type" CHECK (main.validate_main_lookup_type("statusId", 'systemUserStatus'::text)),
    CONSTRAINT "chk_users_timezoneId_lookup_type" CHECK (main.validate_main_lookup_type("timezoneId", 'timezone'::text))
);

CREATE SEQUENCE main.users_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE main.users_id_seq OWNED BY main.users.id;

ALTER TABLE ONLY main.audit_config_settings ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_config_settings_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_db_secrets ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_db_secrets_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_lookup_groups ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_lookup_groups_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_lookup_types ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_lookup_types_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_lookups ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_lookups_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_permissions ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_permissions_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_role_permissions_xref ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_role_permissions_xref_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_roles ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_roles_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_schema_migration_states ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_schema_migration_states_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_tenants ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_tenants_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_user_roles_xref ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_user_roles_xref_auditId_seq"'::regclass);

ALTER TABLE ONLY main.audit_users ALTER COLUMN "auditId" SET DEFAULT nextval('main."audit_users_auditId_seq"'::regclass);

ALTER TABLE ONLY main.config_settings ALTER COLUMN id SET DEFAULT nextval('main.config_settings_id_seq'::regclass);

ALTER TABLE ONLY main.db_secrets ALTER COLUMN id SET DEFAULT nextval('main.db_secrets_id_seq'::regclass);

ALTER TABLE ONLY main.lookup_groups ALTER COLUMN id SET DEFAULT nextval('main.lookup_groups_id_seq'::regclass);

ALTER TABLE ONLY main.lookup_types ALTER COLUMN id SET DEFAULT nextval('main.lookup_types_id_seq'::regclass);

ALTER TABLE ONLY main.lookups ALTER COLUMN id SET DEFAULT nextval('main.lookups_id_seq'::regclass);

ALTER TABLE ONLY main.permissions ALTER COLUMN id SET DEFAULT nextval('main.permissions_id_seq'::regclass);

ALTER TABLE ONLY main.role_permissions_xref ALTER COLUMN id SET DEFAULT nextval('main.role_permissions_xref_id_seq'::regclass);

ALTER TABLE ONLY main.roles ALTER COLUMN id SET DEFAULT nextval('main.roles_id_seq'::regclass);

ALTER TABLE ONLY main.tenants ALTER COLUMN id SET DEFAULT nextval('main.tenants_id_seq'::regclass);

ALTER TABLE ONLY main.user_roles_xref ALTER COLUMN id SET DEFAULT nextval('main.user_roles_xref_id_seq'::regclass);

ALTER TABLE ONLY main.users ALTER COLUMN id SET DEFAULT nextval('main.users_id_seq'::regclass);

ALTER TABLE ONLY main.audit_column_registry
    ADD CONSTRAINT audit_column_registry_pkey PRIMARY KEY ("tableName", attnum);

ALTER TABLE ONLY main.audit_config_settings
    ADD CONSTRAINT audit_config_settings_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_db_secrets
    ADD CONSTRAINT audit_db_secrets_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_lookup_groups
    ADD CONSTRAINT audit_lookup_groups_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_lookup_types
    ADD CONSTRAINT audit_lookup_types_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_lookups
    ADD CONSTRAINT audit_lookups_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_permissions
    ADD CONSTRAINT audit_permissions_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_role_permissions_xref
    ADD CONSTRAINT audit_role_permissions_xref_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_roles
    ADD CONSTRAINT audit_roles_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_schema_migration_states
    ADD CONSTRAINT audit_schema_migration_states_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_tenants
    ADD CONSTRAINT audit_tenants_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_user_roles_xref
    ADD CONSTRAINT audit_user_roles_xref_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.audit_users
    ADD CONSTRAINT audit_users_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY main.config_settings
    ADD CONSTRAINT config_settings_code_key UNIQUE (code);

ALTER TABLE ONLY main.config_settings
    ADD CONSTRAINT "config_settings_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY main.config_settings
    ADD CONSTRAINT config_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.db_secrets
    ADD CONSTRAINT "db_secrets_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY main.db_secrets
    ADD CONSTRAINT db_secrets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT lookup_groups_code_key UNIQUE (code);

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT "lookup_groups_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT lookup_groups_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.lookup_types
    ADD CONSTRAINT lookup_types_code_key UNIQUE (code);

ALTER TABLE ONLY main.lookup_types
    ADD CONSTRAINT "lookup_types_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY main.lookup_types
    ADD CONSTRAINT lookup_types_name_key UNIQUE (name);

ALTER TABLE ONLY main.lookup_types
    ADD CONSTRAINT lookup_types_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT lookups_code_key UNIQUE (code);

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT lookups_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.migrations
    ADD CONSTRAINT migrations_pkey PRIMARY KEY (version);

ALTER TABLE ONLY main.permissions
    ADD CONSTRAINT "permissions_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY main.permissions
    ADD CONSTRAINT permissions_name_key UNIQUE (name);

ALTER TABLE ONLY main.permissions
    ADD CONSTRAINT permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.role_permissions_xref
    ADD CONSTRAINT role_permissions_xref_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_roleId_permissionId_key" UNIQUE ("roleId", "permissionId");

ALTER TABLE ONLY main.roles
    ADD CONSTRAINT roles_code_key UNIQUE (code);

ALTER TABLE ONLY main.roles
    ADD CONSTRAINT "roles_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY main.roles
    ADD CONSTRAINT roles_name_key UNIQUE (name);

ALTER TABLE ONLY main.roles
    ADD CONSTRAINT roles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.schema_migration_states
    ADD CONSTRAINT schema_migration_states_pkey PRIMARY KEY ("schemaName");

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT tenants_code_key UNIQUE (code);

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT tenants_email_key UNIQUE (email);

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT "tenants_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT tenants_name_key UNIQUE (name);

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT tenants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT "uniqueLookupGroupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName");

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT "uniqueLookupGroupNamePerType" UNIQUE ("lookupTypeId", name);

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT "uniqueLookupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName");

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT "uniqueLookupNamePerType" UNIQUE ("lookupTypeId", name);

ALTER TABLE ONLY main.user_roles_xref
    ADD CONSTRAINT user_roles_xref_pkey PRIMARY KEY (id);

ALTER TABLE ONLY main.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_userId_roleId_key" UNIQUE ("userId", "roleId");

ALTER TABLE ONLY main.users
    ADD CONSTRAINT users_code_key UNIQUE (code);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT users_email_key UNIQUE (email);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);

CREATE INDEX config_settings_configtypeid_isactive_idx ON main.config_settings USING btree ("configTypeId", "isActive");

CREATE TRIGGER "config_settingsAuditTrigger" AFTER DELETE OR UPDATE ON main.config_settings FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "db_secretsAuditTrigger" AFTER DELETE OR UPDATE ON main.db_secrets FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "lookup_groupsAuditTrigger" AFTER DELETE OR UPDATE ON main.lookup_groups FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "lookup_typesAuditTrigger" AFTER DELETE OR UPDATE ON main.lookup_types FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "lookupsAuditTrigger" AFTER DELETE OR UPDATE ON main.lookups FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "permissionsAuditTrigger" AFTER DELETE OR UPDATE ON main.permissions FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "role_permissions_xrefAuditTrigger" AFTER DELETE OR UPDATE ON main.role_permissions_xref FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "rolesAuditTrigger" AFTER DELETE OR UPDATE ON main.roles FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "schema_migration_statesAuditTrigger" AFTER DELETE OR UPDATE ON main.schema_migration_states FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('schemaName');

CREATE TRIGGER "tenantsAuditTrigger" AFTER DELETE OR UPDATE ON main.tenants FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER trg_permissions_grant_super_admin AFTER INSERT ON main.permissions FOR EACH ROW EXECUTE FUNCTION main.grant_permission_to_super_admin();

CREATE TRIGGER trg_tenants_sanitize_email BEFORE INSERT OR UPDATE OF email ON main.tenants FOR EACH ROW EXECUTE FUNCTION main.sanitize_email_trigger('email');

CREATE TRIGGER trg_users_sanitize_email BEFORE INSERT OR UPDATE OF email ON main.users FOR EACH ROW EXECUTE FUNCTION main.sanitize_email_trigger('email');

CREATE TRIGGER "user_roles_xrefAuditTrigger" AFTER DELETE OR UPDATE ON main.user_roles_xref FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER "usersAuditTrigger" AFTER DELETE OR UPDATE ON main.users FOR EACH ROW EXECUTE FUNCTION main."auditTriggerFn"('id');

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.config_settings FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.db_secrets FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.lookup_groups FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.lookup_types FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.lookups FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.permissions FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.roles FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.schema_migration_states FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.tenants FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON main.users FOR EACH ROW EXECUTE FUNCTION main."skipNoopUpdateFn"();

ALTER TABLE ONLY main.config_settings
    ADD CONSTRAINT "config_settings_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.config_settings
    ADD CONSTRAINT "config_settings_configTypeId_fkey" FOREIGN KEY ("configTypeId") REFERENCES main.lookups(id);

ALTER TABLE ONLY main.config_settings
    ADD CONSTRAINT "config_settings_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.config_settings
    ADD CONSTRAINT "config_settings_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.db_secrets
    ADD CONSTRAINT "db_secrets_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.db_secrets
    ADD CONSTRAINT "db_secrets_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.db_secrets
    ADD CONSTRAINT "db_secrets_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT "fk_lookup_groups_archivedBy" FOREIGN KEY ("archivedBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT "fk_lookup_groups_createdBy" FOREIGN KEY ("createdBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT "fk_lookup_groups_updatedBy" FOREIGN KEY ("updatedBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookup_types
    ADD CONSTRAINT "fk_lookup_types_archivedBy" FOREIGN KEY ("archivedBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookup_types
    ADD CONSTRAINT "fk_lookup_types_createdBy" FOREIGN KEY ("createdBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookup_types
    ADD CONSTRAINT "fk_lookup_types_updatedBy" FOREIGN KEY ("updatedBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT "fk_lookups_archivedBy" FOREIGN KEY ("archivedBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT "fk_lookups_createdBy" FOREIGN KEY ("createdBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT "fk_lookups_updatedBy" FOREIGN KEY ("updatedBy") REFERENCES main.users(id) DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE ONLY main.lookup_groups
    ADD CONSTRAINT "lookup_groups_lookupTypeId_fkey" FOREIGN KEY ("lookupTypeId") REFERENCES main.lookup_types(id);

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT "lookups_lookupGroupId_fkey" FOREIGN KEY ("lookupGroupId") REFERENCES main.lookup_groups(id);

ALTER TABLE ONLY main.lookups
    ADD CONSTRAINT "lookups_lookupTypeId_fkey" FOREIGN KEY ("lookupTypeId") REFERENCES main.lookup_types(id);

ALTER TABLE ONLY main.permissions
    ADD CONSTRAINT "permissions_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.permissions
    ADD CONSTRAINT "permissions_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.permissions
    ADD CONSTRAINT "permissions_parentPermissionId_fkey" FOREIGN KEY ("parentPermissionId") REFERENCES main.permissions(id);

ALTER TABLE ONLY main.permissions
    ADD CONSTRAINT "permissions_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_permissionId_fkey" FOREIGN KEY ("permissionId") REFERENCES main.permissions(id);

ALTER TABLE ONLY main.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_roleId_fkey" FOREIGN KEY ("roleId") REFERENCES main.roles(id);

ALTER TABLE ONLY main.roles
    ADD CONSTRAINT "roles_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.roles
    ADD CONSTRAINT "roles_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.roles
    ADD CONSTRAINT "roles_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT "tenants_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT "tenants_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT "tenants_timeZoneId_fkey" FOREIGN KEY ("timeZoneId") REFERENCES main.lookups(id);

ALTER TABLE ONLY main.tenants
    ADD CONSTRAINT "tenants_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_roleId_fkey" FOREIGN KEY ("roleId") REFERENCES main.roles(id);

ALTER TABLE ONLY main.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_userId_fkey" FOREIGN KEY ("userId") REFERENCES main.users(id);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT "users_activatedBy_fkey" FOREIGN KEY ("activatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT "users_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT "users_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT "users_statusId_fkey" FOREIGN KEY ("statusId") REFERENCES main.lookups(id);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT "users_timezoneId_fkey" FOREIGN KEY ("timezoneId") REFERENCES main.lookups(id);

ALTER TABLE ONLY main.users
    ADD CONSTRAINT "users_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);
