"""Read-only helper for promote.py.

python inspect_account.py              list target dashboards, users, VPC connections
python inspect_account.py <bundle.qs>  list a bundle's assets and each dataset's SQL
"""

import json
import sys
import zipfile
from pathlib import Path

from config import account

ASSET_TYPES = ["datasource", "dataset", "analysis", "dashboard", "vpcConnection"]


def inspect_account() -> None:
    target = account("TARGET")
    client = target.client()
    print(f"Target account {target.account_id} ({target.region})\n")

    dashboards = client.list_dashboards(AwsAccountId=target.account_id)
    items = dashboards.get("DashboardSummaryList", [])
    print(f"Dashboards ({len(items)}):")
    for item in items:
        print(f"  {item['DashboardId']}  {item['Name']}")

    print("\nUsers (use one of these ARNs for QS_TARGET_OWNER_ARN):")
    try:
        users = client.list_users(AwsAccountId=target.account_id, Namespace="default")
        for user in users.get("UserList", []):
            print(f"  [{user['Role']}] {user['UserName']}\n    {user['Arn']}")
    except client.exceptions.ClientError as error:
        print(f"  unavailable: {error}")

    print("\nVPC connections (use the AVAILABLE one):")
    try:
        found = client.list_vpc_connections(AwsAccountId=target.account_id)
        for item in found.get("VPCConnectionSummaries", []):
            print(f"  [{item['Status']}] {item['Name']}\n    {item['Arn']}")
    except client.exceptions.ClientError as error:
        print(f"  unavailable: {error}")


def inspect_bundle(path: Path) -> None:
    """Dataset SQL is the usual reason a copied dashboard renders but errors."""
    if not path.exists():
        raise SystemExit(f"Bundle not found: {path.resolve()}")

    with zipfile.ZipFile(path) as bundle:
        names = [name for name in bundle.namelist() if not name.endswith("/")]
        for asset_type in ASSET_TYPES:
            count = sum(name.startswith(f"{asset_type}/") for name in names)
            print(f"{asset_type}: {count}")

        print("\nDataset queries:")
        for name in names:
            if not name.startswith("dataset/"):
                continue
            asset = json.loads(bundle.read(name))
            print(f"\n  {asset.get('name')} [{asset.get('importMode')}]  ({name})")
            for table in (asset.get("physicalTableMap") or {}).values():
                query = (table.get("customSql") or {}).get("sqlQuery")
                relation = table.get("relationalTable")
                if query:
                    print("    " + query.replace("\n", "\n    "))
                elif relation:
                    print(f"    TABLE {relation.get('schema')}.{relation.get('name')}")


if __name__ == "__main__":
    if len(sys.argv) > 1:
        inspect_bundle(Path(sys.argv[1]))
    else:
        inspect_account()
