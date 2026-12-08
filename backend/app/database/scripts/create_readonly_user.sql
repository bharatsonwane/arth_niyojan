-- Read-only user for reporting tools. Run as a PostgreSQL superuser:
--   psql -d arth_niyojan -v password="'choose-a-password'" \
--        -f app/database/scripts/create_readonly_user.sql
-- Requires PostgreSQL 14+ (pg_read_all_data).
SELECT format('CREATE USER readonly_user WITH PASSWORD %L', :password)
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'readonly_user') \gexec

SELECT format('GRANT CONNECT ON DATABASE %I TO readonly_user', current_database()) \gexec

GRANT pg_read_all_data TO readonly_user;
