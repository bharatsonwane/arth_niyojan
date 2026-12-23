"""python -m app.database.management.db_migrate"""

import logging
import subprocess

from app.core.config import get_settings
from app.database.management.db_migration_manager import run_migrations
from app.database.management.db_snapshot import take_snapshots

logger = logging.getLogger(__name__)


def main() -> None:
    run_migrations()
    logger.info("All migrations completed")

    if get_settings().app_env == "dev":
        try:
            take_snapshots()
        except (OSError, subprocess.CalledProcessError) as error:
            logger.warning("Snapshot skipped (is pg_dump installed?): %s", error)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    main()
