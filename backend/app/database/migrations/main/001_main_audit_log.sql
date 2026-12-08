/* ============================================================
 GLOBAL AUDIT TRAIL SETUP (AUTO FOR FUTURE TABLES)
 ------------------------------------------------------------
 Strategy:
 - beforeSnapshot : full row BEFORE change
 - changeSet      : ONLY changed fields AFTER change
 - INSERT  → NOT audited. The row itself is the record (with createdAt and
             createdBy), and the first UPDATE or DELETE keeps the original row
             in beforeSnapshot, so an insert audit row would only duplicate it.
 - UPDATE  → beforeSnapshot = full row, changeSet = diff
 - DELETE  → beforeSnapshot = full row
 - A save that changes nothing (only "updatedAt" / "updatedBy" would differ)
   is turned into a true no-op by "skipNoopUpdateFn" (section 1b), so it
   writes no audit row and does not move "updatedAt" / "updatedBy".
 ============================================================ */
/* ============================================================
 1. UNIVERSAL AUDIT TRIGGER FUNCTION
 ============================================================ */
CREATE OR REPLACE FUNCTION "auditTriggerFn"() RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;
/* ============================================================
 1b. NO-OP UPDATE GUARD (BEFORE UPDATE)
 ------------------------------------------------------------
 The application sets "updatedAt" = NOW() and "updatedBy" on every save, so
 saving a form without changing anything still changed those two columns and
 produced an audit row that only said so. When no other column changed, this
 puts the old "updatedAt" / "updatedBy" back, so the row is unchanged and
 "auditTriggerFn" (which skips an empty diff) writes nothing.
 The row is returned rather than cancelled (RETURN NULL) so that
 UPDATE ... RETURNING still returns it.
 Attached by "createAuditForTable" as trigger zz_skip_noop_update on every
 audited table that has an "updatedAt" column. The name sorts last, so it
 compares the row after the other BEFORE triggers (search text, email
 sanitize) have run.
 ============================================================ */
CREATE OR REPLACE FUNCTION "skipNoopUpdateFn"() RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;
/* ============================================================
 2. FUNCTION: GET PRIMARY KEY COLUMN NAME FOR A TABLE
 ============================================================ */
CREATE OR REPLACE FUNCTION "getPrimaryKeyColumn"(schemaName TEXT, tableName TEXT) RETURNS TEXT AS $$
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
$$ LANGUAGE plpgsql;
/* ============================================================
 3. FUNCTION: CREATE AUDIT TABLE + TRIGGERS FOR ONE TABLE
 ============================================================ */
CREATE OR REPLACE FUNCTION "createAuditForTable"(
        schemaName TEXT,
        tableName TEXT,
        pkColumn TEXT DEFAULT NULL
    ) RETURNS VOID AS $$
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
$$ LANGUAGE plpgsql;
/* ============================================================
 3b. FUNCTION: FOLLOW A TABLE OR COLUMN RENAME INTO THE AUDIT TABLE
 ------------------------------------------------------------
 audit_column_registry remembers, per audited table, its OID and each column's
 (attnum, name). PostgreSQL does not tell an event trigger what a table or
 column used to be called, but the OID of a table and the attnum of a column
 do not change when they are renamed, so this function compares the registry
 with the table:
   - same table OID, different table name  = table rename: audit_<old>
     becomes audit_<new> (with its sequence and primary key), the
     <old>AuditTrigger is renamed, and the registry follows
   - same attnum, different column name    = column rename: that key is
     rewritten in "beforeSnapshot" and "changeSet" of audit_<table>. Only when
     the registry rows carry this table's current OID: after a dump restore
     (or a dropped and recreated table) the OIDs and the column numbers are
     different, so the registry is just re-registered, never compared.
   - then the registry is refreshed (this also records added / dropped columns)
   - if the renamed column is the primary key, the audit trigger carries the
     key column name as an argument, so it is recreated with the new name
 Only audited tables (those with an audit_<table>) are handled. An existing
 audit_<new> table is never overwritten (a warning is raised instead).
 ============================================================ */
CREATE OR REPLACE FUNCTION "syncAuditColumnNames"(schemaName TEXT, tableName TEXT) RETURNS VOID AS $$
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
$$ LANGUAGE plpgsql;
/* ============================================================
 3c. FUNCTION: REBUILD THE COLUMN REGISTRY OF A SCHEMA
 ------------------------------------------------------------
 Run after restoring a database from a dump (table OIDs and column numbers
 change on restore), so the next rename is followed again:
   SELECT "rebuildAuditColumnRegistry"('<schema>');
 Re-registers every audited table; it never rewrites audit history.
 ============================================================ */
CREATE OR REPLACE FUNCTION "rebuildAuditColumnRegistry"(schemaName TEXT) RETURNS VOID AS $$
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
$$ LANGUAGE plpgsql;
/* ============================================================
 4. EVENT TRIGGER FUNCTION: AUTO-AUDIT FUTURE TABLES
 ============================================================ */
CREATE OR REPLACE FUNCTION "autoAuditOnCreateTable"() RETURNS EVENT_TRIGGER AS $$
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
$$ LANGUAGE plpgsql;
/* Drop event trigger if it exists (for idempotency) */
DROP EVENT TRIGGER IF EXISTS "autoAuditCreateTable";
/* ============================================================
 5. EVENT TRIGGER: AUTO-AUDIT FUTURE TABLES
 ============================================================ */
CREATE EVENT TRIGGER "autoAuditCreateTable" ON ddl_command_end
WHEN TAG IN ('CREATE TABLE') EXECUTE FUNCTION "autoAuditOnCreateTable"();
/* ============================================================
 5b. EVENT TRIGGER: FOLLOW TABLE AND COLUMN RENAMES INTO THE AUDIT TABLE
 ------------------------------------------------------------
 After any ALTER TABLE (a migration or a statement typed by hand) on an
 audited table, "syncAuditColumnNames" renames the audit table (table
 rename) or the key in the audit history (column rename).
 A failure here only logs a warning: it must never block the ALTER TABLE.
 ============================================================ */
CREATE OR REPLACE FUNCTION "autoAuditOnAlterTable"() RETURNS EVENT_TRIGGER AS $$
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
$$ LANGUAGE plpgsql;
DROP EVENT TRIGGER IF EXISTS "autoAuditAlterTable";
CREATE EVENT TRIGGER "autoAuditAlterTable" ON ddl_command_end
WHEN TAG IN ('ALTER TABLE') EXECUTE FUNCTION "autoAuditOnAlterTable"();
/* ============================================================
 5c. COLUMN REGISTRY (attnum -> column name per audited table)
 "tableOid" survives ALTER TABLE ... RENAME TO, which is how a table rename is
 recognised. Named audit_*, so the create-table event trigger does not audit it.
 Created before any audited table so every table is registered.
 ============================================================ */
CREATE TABLE audit_column_registry (
    "tableName" TEXT NOT NULL,
    "tableOid" OID NOT NULL,
    "attnum" INT NOT NULL,
    "columnName" TEXT NOT NULL,
    PRIMARY KEY ("tableName", "attnum")
);
/* ============================================================
 6. SCHEMA MIGRATION STATES
 Created after the event trigger so auto-audit attaches.
 One row per schema. "viewsMd5" is the combined MD5 of the repeatable view
 scripts (migrations/<folder>-views) the schema was last built with; NULL means
 the views must be rebuilt (see DbMigrationManager.runMigrationForSchema).
 ============================================================ */
CREATE TABLE schema_migration_states (
    "schemaName" VARCHAR(255) NOT NULL PRIMARY KEY,
    "lastMigrationStartedAt" TIMESTAMPTZ,
    "lastMigrationEndedAt" TIMESTAMPTZ,
    "lastMigrationError" TEXT,
    "viewsMd5" TEXT,
    "updatedAt" TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
