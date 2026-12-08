/* ============================================================
 FUNCTION: grant_permission_to_tenant_admin
 Auto-grant every new permission to the admin role
 ============================================================ */
CREATE OR REPLACE FUNCTION grant_permission_to_tenant_admin()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  INSERT INTO role_permissions_xref ("roleId", "permissionId", "createdAt")
  SELECT r.id, NEW.id, NOW()
  FROM roles r
  WHERE r."keyName" = 'admin'
    AND r."isArchived" = false
  ON CONFLICT ("roleId", "permissionId") DO NOTHING;
  RETURN NEW;
END;
$function$;
DO $$
BEGIN
  EXECUTE format('ALTER FUNCTION grant_permission_to_tenant_admin() SET search_path = %I, main, public', current_schema());
END
$$;

/* ============================================================
 FUNCTION: validate_tenant_lookup_type
 Check that a lookup id belongs to the expected lookup type
 ============================================================ */
CREATE OR REPLACE FUNCTION validate_tenant_lookup_type(p_lookup_id integer, p_expected_key text)
 RETURNS boolean
 LANGUAGE plpgsql
AS $function$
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
$function$;
DO $$
BEGIN
  EXECUTE format('ALTER FUNCTION validate_tenant_lookup_type(p_lookup_id integer, p_expected_key text) SET search_path = %I, main, public', current_schema());
END
$$;

/* ============================================================
 FUNCTION: tenant_lookup_key
 The keyName of a lookup id, for CHECK constraints that depend on which value a lookup column holds
 ============================================================ */
CREATE OR REPLACE FUNCTION tenant_lookup_key(p_lookup_id integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE v_key text;
BEGIN
  SELECT l."keyName"::text INTO v_key FROM lookups l WHERE l.id = p_lookup_id;
  RETURN v_key;
END;
$function$;
DO $$
BEGIN
  EXECUTE format('ALTER FUNCTION tenant_lookup_key(p_lookup_id integer) SET search_path = %I, main, public', current_schema());
END
$$;
