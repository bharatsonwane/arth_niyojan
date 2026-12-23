"""Runs every scenario script on its own new database, then the tests.

uv run python ../../infra/tempScripts/regress.py [--no-unit] [name filter ...]
"""

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[2]
PYTHON_API = BACKEND / "apps" / "python_api"
SCRIPTS = Path(__file__).resolve().parent / "scripts"
sys.path.insert(0, str(PYTHON_API))
# .env is read from the working directory
os.chdir(PYTHON_API)

import psycopg  # noqa: E402
from psycopg import sql  # noqa: E402

from app.core.config import get_settings  # noqa: E402
from app.database.management.db_manager import connection_params  # noqa: E402

SETUP_MODULES = [
    "app.database.management.db_migrate",
    "app.database.seed.main_seed",
    "app.database.seed.tenant_seed",
]


def _database(statement: str, name: str) -> None:
    params = {**connection_params(), "dbname": "postgres"}
    with psycopg.connect(**params, autocommit=True) as connection:
        connection.execute(sql.SQL(statement).format(sql.Identifier(name)))


def _run(args: list[str], log: Path, env: dict[str, str]) -> bool:
    with log.open("a") as output:
        result = subprocess.run(
            [sys.executable, *args],
            cwd=PYTHON_API,
            env=env,
            stdout=output,
            stderr=subprocess.STDOUT,
        )
    return result.returncode == 0


def _run_scenario(script: Path, database: str, log: Path) -> bool:
    env = {
        **os.environ,
        "DB_NAME": database,
        # Not "dev", so migrating does not rewrite the reference snapshots
        "APP_ENV": "test",
        "PYTHONPATH": str(PYTHON_API),
    }
    _database("CREATE DATABASE {}", database)
    try:
        for module in SETUP_MODULES:
            if not _run(["-m", module], log, env):
                return False
        return _run([str(script)], log, env)
    finally:
        _database("DROP DATABASE {} WITH (FORCE)", database)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("filters", nargs="*", help="run scripts containing this")
    parser.add_argument("--no-unit", action="store_true", help="skip the tests")
    args = parser.parse_args()

    if get_settings().app_env != "dev":
        raise SystemExit("Regression is only allowed when APP_ENV=dev")

    scripts = [
        path
        for path in sorted(SCRIPTS.glob("*_scenarios.py"))
        if not args.filters or any(text in path.stem for text in args.filters)
    ]
    if args.filters and not scripts:
        raise SystemExit(f"No scenario matches: {' '.join(args.filters)}")

    output = Path(os.environ.get("REGRESS_OUT") or tempfile.mkdtemp())
    output.mkdir(parents=True, exist_ok=True)
    print(f"logs: {output}")

    failed = []
    for number, script in enumerate(scripts, start=1):
        log = output / f"{script.stem}.log"
        log.write_text("")
        passed = _run_scenario(script, f"zz_regress_{os.getpid()}_{number}", log)
        print(f"=== {script.stem}: {'ok' if passed else f'FAILED (see {log})'}")
        if not passed:
            failed.append(script.stem)

    if not args.no_unit:
        log = output / "unit.log"
        log.write_text("")
        passed = _run(["-m", "pytest", "-q"], log, dict(os.environ))
        print(f"=== unit tests: {'ok' if passed else f'FAILED (see {log})'}")
        if not passed:
            failed.append("unit")

    print(f"scripts run: {len(scripts)}   failed: {len(failed)}")
    if failed:
        print(f"failed: {' '.join(failed)}")
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
