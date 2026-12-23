/* ============================================================
   ENABLE PG_TRGM EXTENSION (DATABASE LEVEL)
   ============================================================

   Purpose:
   - Enable trigram-based fuzzy text matching for tenant schemas
   - This extension is built into PostgreSQL, just needs activation

   Why in Main Migrations?
   - Extensions are DATABASE-level, not schema-level
   - Main migrations run FIRST, before any tenant schemas exist
   - This ensures pg_trgm is available when tenant migrations run
   - Tenant migrations depend on this (the location fuzzy search uses similarity())

   Important:
   - Extension created in PUBLIC schema (accessible to all schemas)
   - Main schema does NOT use this extension
   - All tenant schemas (tenant_1, tenant_2, etc.) use it for fuzzy search

   ============================================================ */

-- Create extension in public schema (accessible to all tenant schemas)
CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA public;

/* ============================================================
   VERIFY INSTALLATION
   ============================================================ */
DO $$
BEGIN
    -- Check if similarity function exists
    IF NOT EXISTS (
        SELECT 1 FROM pg_proc WHERE proname = 'similarity'
    ) THEN
        RAISE EXCEPTION 'pg_trgm extension not properly installed. similarity() function not found.';
    END IF;

    RAISE NOTICE 'pg_trgm extension enabled successfully.';
END;
$$;
