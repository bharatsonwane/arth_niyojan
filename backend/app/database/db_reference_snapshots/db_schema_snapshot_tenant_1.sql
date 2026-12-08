CREATE SCHEMA tenant_1;

CREATE TYPE tenant_1.permission_type_enum AS ENUM (
    'parent',
    'create',
    'read',
    'update',
    'archive',
    'delete'
);

CREATE FUNCTION tenant_1."auditTriggerFn"() RETURNS trigger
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

CREATE FUNCTION tenant_1."createAuditForTable"(schemaname text, tablename text, pkcolumn text DEFAULT NULL::text) RETURNS void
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

CREATE FUNCTION tenant_1."getPrimaryKeyColumn"(schemaname text, tablename text) RETURNS text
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

CREATE FUNCTION tenant_1.grant_permission_to_tenant_admin() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'tenant_1', 'main', 'public'
    AS $$
BEGIN
  INSERT INTO role_permissions_xref ("roleId", "permissionId", "createdAt")
  SELECT r.id, NEW.id, NOW()
  FROM roles r
  WHERE r."keyName" = 'admin'
    AND r."isArchived" = false
  ON CONFLICT ("roleId", "permissionId") DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE FUNCTION tenant_1."rebuildAuditColumnRegistry"(schemaname text) RETURNS void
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

CREATE FUNCTION tenant_1."skipNoopUpdateFn"() RETURNS trigger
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

CREATE FUNCTION tenant_1."syncAuditColumnNames"(schemaname text, tablename text) RETURNS void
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

CREATE FUNCTION tenant_1.tenant_lookup_key(p_lookup_id integer) RETURNS text
    LANGUAGE plpgsql STABLE
    SET search_path TO 'tenant_1', 'main', 'public'
    AS $$
DECLARE v_key text;
BEGIN
  SELECT l."keyName"::text INTO v_key FROM lookups l WHERE l.id = p_lookup_id;
  RETURN v_key;
END;
$$;

CREATE FUNCTION tenant_1.validate_tenant_lookup_type(p_lookup_id integer, p_expected_key text) RETURNS boolean
    LANGUAGE plpgsql
    SET search_path TO 'tenant_1', 'main', 'public'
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

CREATE TABLE tenant_1.roles (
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

CREATE TABLE tenant_1.user_roles_xref (
    id integer NOT NULL,
    "userId" integer NOT NULL,
    "roleId" integer NOT NULL,
    "isActive" boolean DEFAULT true NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer,
    "updatedAt" timestamp with time zone DEFAULT now() NOT NULL,
    "updatedBy" integer,
    "isArchived" boolean DEFAULT false NOT NULL,
    "archivedAt" timestamp with time zone,
    "archivedBy" integer
);

CREATE VIEW tenant_1.active_members AS
 SELECT u.id AS "userId",
    u.email,
    u."firstName",
    u."lastName",
    r."keyName" AS "roleKeyName",
    r.name AS "roleName"
   FROM ((tenant_1.user_roles_xref x
     JOIN main.users u ON ((u.id = x."userId")))
     JOIN tenant_1.roles r ON ((r.id = x."roleId")))
  WHERE (x."isActive" AND (NOT x."isArchived") AND (NOT u."isArchived"));

CREATE TABLE tenant_1.audit_column_registry (
    "tableName" text NOT NULL,
    "tableOid" oid NOT NULL,
    attnum integer NOT NULL,
    "columnName" text NOT NULL
);

CREATE TABLE tenant_1.audit_config_settings (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_config_settings_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_config_settings_auditId_seq" OWNED BY tenant_1.audit_config_settings."auditId";

CREATE TABLE tenant_1.audit_db_secrets (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_db_secrets_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_db_secrets_auditId_seq" OWNED BY tenant_1.audit_db_secrets."auditId";

CREATE TABLE tenant_1.audit_lookup_groups (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_lookup_groups_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_lookup_groups_auditId_seq" OWNED BY tenant_1.audit_lookup_groups."auditId";

CREATE TABLE tenant_1.audit_lookup_types (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_lookup_types_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_lookup_types_auditId_seq" OWNED BY tenant_1.audit_lookup_types."auditId";

CREATE TABLE tenant_1.audit_lookups (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_lookups_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_lookups_auditId_seq" OWNED BY tenant_1.audit_lookups."auditId";

CREATE TABLE tenant_1.audit_permissions (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_permissions_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_permissions_auditId_seq" OWNED BY tenant_1.audit_permissions."auditId";

CREATE TABLE tenant_1.audit_role_permissions_xref (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_role_permissions_xref_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_role_permissions_xref_auditId_seq" OWNED BY tenant_1.audit_role_permissions_xref."auditId";

CREATE TABLE tenant_1.audit_roles (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_roles_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_roles_auditId_seq" OWNED BY tenant_1.audit_roles."auditId";

CREATE TABLE tenant_1.audit_user_roles_xref (
    "auditId" bigint NOT NULL,
    "recordId" text NOT NULL,
    operation text NOT NULL,
    "beforeSnapshot" jsonb,
    "changeSet" jsonb,
    "performedAt" timestamp with time zone DEFAULT now(),
    "performedBy" text,
    "performedByPgUser" text
);

CREATE SEQUENCE tenant_1."audit_user_roles_xref_auditId_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1."audit_user_roles_xref_auditId_seq" OWNED BY tenant_1.audit_user_roles_xref."auditId";

CREATE TABLE tenant_1.config_settings (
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

CREATE SEQUENCE tenant_1.config_settings_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.config_settings_id_seq OWNED BY tenant_1.config_settings.id;

CREATE TABLE tenant_1.db_secrets (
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

CREATE SEQUENCE tenant_1.db_secrets_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.db_secrets_id_seq OWNED BY tenant_1.db_secrets.id;

CREATE TABLE tenant_1.lookup_groups (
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

CREATE SEQUENCE tenant_1.lookup_groups_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.lookup_groups_id_seq OWNED BY tenant_1.lookup_groups.id;

CREATE TABLE tenant_1.lookup_types (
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

CREATE SEQUENCE tenant_1.lookup_types_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.lookup_types_id_seq OWNED BY tenant_1.lookup_types.id;

CREATE TABLE tenant_1.lookups (
    id integer NOT NULL,
    code character varying(10) NOT NULL,
    "lookupTypeId" integer NOT NULL,
    "parentLookupId" integer,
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

CREATE SEQUENCE tenant_1.lookups_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.lookups_id_seq OWNED BY tenant_1.lookups.id;

CREATE TABLE tenant_1.migrations (
    version bigint NOT NULL,
    name text NOT NULL,
    md5 text NOT NULL,
    run_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE tenant_1.permissions (
    id integer NOT NULL,
    "keyName" character varying(100) NOT NULL,
    name character varying(255) NOT NULL,
    "shortName" character varying(50),
    description text,
    type tenant_1.permission_type_enum NOT NULL,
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

CREATE SEQUENCE tenant_1.permissions_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.permissions_id_seq OWNED BY tenant_1.permissions.id;

CREATE TABLE tenant_1.role_permissions_xref (
    id integer NOT NULL,
    "roleId" integer NOT NULL,
    "permissionId" integer NOT NULL,
    "createdAt" timestamp with time zone DEFAULT now() NOT NULL,
    "createdBy" integer
);

CREATE SEQUENCE tenant_1.role_permissions_xref_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.role_permissions_xref_id_seq OWNED BY tenant_1.role_permissions_xref.id;

CREATE SEQUENCE tenant_1.roles_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.roles_id_seq OWNED BY tenant_1.roles.id;

CREATE SEQUENCE tenant_1.user_roles_xref_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE tenant_1.user_roles_xref_id_seq OWNED BY tenant_1.user_roles_xref.id;

ALTER TABLE ONLY tenant_1.audit_config_settings ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_config_settings_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_db_secrets ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_db_secrets_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_lookup_groups ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_lookup_groups_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_lookup_types ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_lookup_types_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_lookups ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_lookups_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_permissions ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_permissions_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_role_permissions_xref ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_role_permissions_xref_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_roles ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_roles_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.audit_user_roles_xref ALTER COLUMN "auditId" SET DEFAULT nextval('tenant_1."audit_user_roles_xref_auditId_seq"'::regclass);

ALTER TABLE ONLY tenant_1.config_settings ALTER COLUMN id SET DEFAULT nextval('tenant_1.config_settings_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.db_secrets ALTER COLUMN id SET DEFAULT nextval('tenant_1.db_secrets_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.lookup_groups ALTER COLUMN id SET DEFAULT nextval('tenant_1.lookup_groups_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.lookup_types ALTER COLUMN id SET DEFAULT nextval('tenant_1.lookup_types_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.lookups ALTER COLUMN id SET DEFAULT nextval('tenant_1.lookups_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.permissions ALTER COLUMN id SET DEFAULT nextval('tenant_1.permissions_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.role_permissions_xref ALTER COLUMN id SET DEFAULT nextval('tenant_1.role_permissions_xref_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.roles ALTER COLUMN id SET DEFAULT nextval('tenant_1.roles_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.user_roles_xref ALTER COLUMN id SET DEFAULT nextval('tenant_1.user_roles_xref_id_seq'::regclass);

ALTER TABLE ONLY tenant_1.audit_column_registry
    ADD CONSTRAINT audit_column_registry_pkey PRIMARY KEY ("tableName", attnum);

ALTER TABLE ONLY tenant_1.audit_config_settings
    ADD CONSTRAINT audit_config_settings_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_db_secrets
    ADD CONSTRAINT audit_db_secrets_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_lookup_groups
    ADD CONSTRAINT audit_lookup_groups_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_lookup_types
    ADD CONSTRAINT audit_lookup_types_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_lookups
    ADD CONSTRAINT audit_lookups_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_permissions
    ADD CONSTRAINT audit_permissions_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_role_permissions_xref
    ADD CONSTRAINT audit_role_permissions_xref_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_roles
    ADD CONSTRAINT audit_roles_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.audit_user_roles_xref
    ADD CONSTRAINT audit_user_roles_xref_pkey PRIMARY KEY ("auditId");

ALTER TABLE ONLY tenant_1.config_settings
    ADD CONSTRAINT config_settings_code_key UNIQUE (code);

ALTER TABLE ONLY tenant_1.config_settings
    ADD CONSTRAINT "config_settings_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY tenant_1.config_settings
    ADD CONSTRAINT config_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.db_secrets
    ADD CONSTRAINT "db_secrets_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY tenant_1.db_secrets
    ADD CONSTRAINT db_secrets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT lookup_groups_code_key UNIQUE (code);

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT "lookup_groups_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT lookup_groups_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.lookup_types
    ADD CONSTRAINT lookup_types_code_key UNIQUE (code);

ALTER TABLE ONLY tenant_1.lookup_types
    ADD CONSTRAINT "lookup_types_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY tenant_1.lookup_types
    ADD CONSTRAINT lookup_types_name_key UNIQUE (name);

ALTER TABLE ONLY tenant_1.lookup_types
    ADD CONSTRAINT lookup_types_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT lookups_code_key UNIQUE (code);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT lookups_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.migrations
    ADD CONSTRAINT migrations_pkey PRIMARY KEY (version);

ALTER TABLE ONLY tenant_1.permissions
    ADD CONSTRAINT "permissions_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY tenant_1.permissions
    ADD CONSTRAINT permissions_name_key UNIQUE (name);

ALTER TABLE ONLY tenant_1.permissions
    ADD CONSTRAINT permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.role_permissions_xref
    ADD CONSTRAINT role_permissions_xref_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_roleId_permissionId_key" UNIQUE ("roleId", "permissionId");

ALTER TABLE ONLY tenant_1.roles
    ADD CONSTRAINT roles_code_key UNIQUE (code);

ALTER TABLE ONLY tenant_1.roles
    ADD CONSTRAINT "roles_keyName_key" UNIQUE ("keyName");

ALTER TABLE ONLY tenant_1.roles
    ADD CONSTRAINT roles_name_key UNIQUE (name);

ALTER TABLE ONLY tenant_1.roles
    ADD CONSTRAINT roles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT "uniqueLookupGroupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName");

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT "uniqueLookupGroupNamePerType" UNIQUE ("lookupTypeId", name);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT "uniqueLookupKeyNamePerType" UNIQUE ("lookupTypeId", "keyName");

ALTER TABLE ONLY tenant_1.user_roles_xref
    ADD CONSTRAINT user_roles_xref_pkey PRIMARY KEY (id);

ALTER TABLE ONLY tenant_1.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_userId_roleId_key" UNIQUE ("userId", "roleId");

CREATE INDEX config_settings_configtypeid_isactive_idx ON tenant_1.config_settings USING btree ("configTypeId", "isActive");

CREATE TRIGGER "config_settingsAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.config_settings FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER "db_secretsAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.db_secrets FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER "lookup_groupsAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.lookup_groups FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER "lookup_typesAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.lookup_types FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER "lookupsAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.lookups FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER "permissionsAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.permissions FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER "role_permissions_xrefAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.role_permissions_xref FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER "rolesAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.roles FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER trg_permissions_grant_tenant_admin AFTER INSERT ON tenant_1.permissions FOR EACH ROW EXECUTE FUNCTION tenant_1.grant_permission_to_tenant_admin();

CREATE TRIGGER "user_roles_xrefAuditTrigger" AFTER DELETE OR UPDATE ON tenant_1.user_roles_xref FOR EACH ROW EXECUTE FUNCTION tenant_1."auditTriggerFn"('id');

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.config_settings FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.db_secrets FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.lookup_groups FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.lookup_types FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.lookups FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.permissions FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.roles FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

CREATE TRIGGER zz_skip_noop_update BEFORE UPDATE ON tenant_1.user_roles_xref FOR EACH ROW EXECUTE FUNCTION tenant_1."skipNoopUpdateFn"();

ALTER TABLE ONLY tenant_1.config_settings
    ADD CONSTRAINT "config_settings_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.config_settings
    ADD CONSTRAINT "config_settings_configTypeId_fkey" FOREIGN KEY ("configTypeId") REFERENCES tenant_1.lookups(id);

ALTER TABLE ONLY tenant_1.config_settings
    ADD CONSTRAINT "config_settings_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.config_settings
    ADD CONSTRAINT "config_settings_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.db_secrets
    ADD CONSTRAINT "db_secrets_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.db_secrets
    ADD CONSTRAINT "db_secrets_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.db_secrets
    ADD CONSTRAINT "db_secrets_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT "lookup_groups_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT "lookup_groups_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT "lookup_groups_lookupTypeId_fkey" FOREIGN KEY ("lookupTypeId") REFERENCES tenant_1.lookup_types(id);

ALTER TABLE ONLY tenant_1.lookup_groups
    ADD CONSTRAINT "lookup_groups_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookup_types
    ADD CONSTRAINT "lookup_types_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookup_types
    ADD CONSTRAINT "lookup_types_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookup_types
    ADD CONSTRAINT "lookup_types_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT "lookups_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT "lookups_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT "lookups_lookupGroupId_fkey" FOREIGN KEY ("lookupGroupId") REFERENCES tenant_1.lookup_groups(id);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT "lookups_lookupTypeId_fkey" FOREIGN KEY ("lookupTypeId") REFERENCES tenant_1.lookup_types(id);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT "lookups_parentLookupId_fkey" FOREIGN KEY ("parentLookupId") REFERENCES tenant_1.lookups(id);

ALTER TABLE ONLY tenant_1.lookups
    ADD CONSTRAINT "lookups_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.permissions
    ADD CONSTRAINT "permissions_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.permissions
    ADD CONSTRAINT "permissions_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.permissions
    ADD CONSTRAINT "permissions_parentPermissionId_fkey" FOREIGN KEY ("parentPermissionId") REFERENCES tenant_1.permissions(id);

ALTER TABLE ONLY tenant_1.permissions
    ADD CONSTRAINT "permissions_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_permissionId_fkey" FOREIGN KEY ("permissionId") REFERENCES tenant_1.permissions(id);

ALTER TABLE ONLY tenant_1.role_permissions_xref
    ADD CONSTRAINT "role_permissions_xref_roleId_fkey" FOREIGN KEY ("roleId") REFERENCES tenant_1.roles(id);

ALTER TABLE ONLY tenant_1.roles
    ADD CONSTRAINT "roles_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.roles
    ADD CONSTRAINT "roles_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.roles
    ADD CONSTRAINT "roles_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_archivedBy_fkey" FOREIGN KEY ("archivedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_createdBy_fkey" FOREIGN KEY ("createdBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_roleId_fkey" FOREIGN KEY ("roleId") REFERENCES tenant_1.roles(id);

ALTER TABLE ONLY tenant_1.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_updatedBy_fkey" FOREIGN KEY ("updatedBy") REFERENCES main.users(id);

ALTER TABLE ONLY tenant_1.user_roles_xref
    ADD CONSTRAINT "user_roles_xref_userId_fkey" FOREIGN KEY ("userId") REFERENCES main.users(id);
