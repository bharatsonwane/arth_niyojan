# Temp scripts

One-off checks and scenario scripts.

## Regression

Run from `backend/apps/python_api/`:

```bash
uv run python ../../infra/tempScripts/regress.py                 # all scenarios, then tests
uv run python ../../infra/tempScripts/regress.py seed            # names containing "seed"
uv run python ../../infra/tempScripts/regress.py --no-unit       # skip the tests
```

Each `scripts/*_scenarios.py` gets its own new database, which is migrated,
seeded and dropped afterwards. Your own database and the reference snapshots are
not touched. It needs `APP_ENV=dev`, the `SEED_ADMIN_*` values in `.env` and a
database user that can create databases.

Logs go to a new temporary folder, or to `REGRESS_OUT` if set.

## Writing a scenario

Name it `scripts/<topic>_scenarios.py`, print one line per check and exit with a
non-zero code when a check fails. `scripts/seed_data_scenarios.py` is an example.

Do not commit passwords, tokens or real user data in this folder.
