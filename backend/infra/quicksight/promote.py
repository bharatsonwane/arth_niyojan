"""Copies QuickSight dashboards and their dependencies to another AWS account.

Data sources are repointed at the target database and an owner is granted on the
result. Safe to re-run: assets with the same ids are overwritten.

python promote.py    (from infra/quicksight)
"""

import io
import json
import time
import urllib.request
import zipfile
from pathlib import PurePosixPath

from config import account, bundle_dir, optional, required

POLL_INTERVAL_SECONDS = 5
POLL_TIMEOUT_SECONDS = 10 * 60

# bundle folder: (permission method, id argument, actions an owner gets)
OWNERSHIP = {
    "datasource": (
        "update_data_source_permissions",
        "DataSourceId",
        [
            "UpdateDataSourcePermissions",
            "DescribeDataSource",
            "DescribeDataSourcePermissions",
            "PassDataSource",
            "UpdateDataSource",
            "DeleteDataSource",
        ],
    ),
    "dataset": (
        "update_data_set_permissions",
        "DataSetId",
        [
            "UpdateDataSetPermissions",
            "DescribeDataSet",
            "DescribeDataSetPermissions",
            "PassDataSet",
            "DescribeIngestion",
            "ListIngestions",
            "UpdateDataSet",
            "DeleteDataSet",
            "CreateIngestion",
            "CancelIngestion",
        ],
    ),
    "analysis": (
        "update_analysis_permissions",
        "AnalysisId",
        [
            "RestoreAnalysis",
            "UpdateAnalysisPermissions",
            "DeleteAnalysis",
            "QueryAnalysis",
            "DescribeAnalysisPermissions",
            "DescribeAnalysis",
            "UpdateAnalysis",
        ],
    ),
    "dashboard": (
        "update_dashboard_permissions",
        "DashboardId",
        [
            "DescribeDashboard",
            "ListDashboardVersions",
            "UpdateDashboardPermissions",
            "QueryDashboard",
            "UpdateDashboard",
            "DeleteDashboard",
            "DescribeDashboardPermissions",
            "UpdateDashboardPublishedVersion",
        ],
    ),
}


def wait_for(describe, label: str) -> dict:
    deadline = time.monotonic() + POLL_TIMEOUT_SECONDS
    while time.monotonic() < deadline:
        job = describe()
        status = job["JobStatus"]
        if status == "SUCCESSFUL":
            print(f"{label.capitalize()} complete")
            return job
        # FAILED_ROLLBACK_IN_PROGRESS is not final, but already means failure
        if status.startswith(("FAILED", "ROLLED_BACK")):
            errors = job.get("Errors") or job.get("RollbackErrors")
            raise SystemExit(
                f"{label.capitalize()} {status}: "
                f"{json.dumps(errors, indent=2, default=str)}"
            )
        print(f"  {label} status: {status}")
        time.sleep(POLL_INTERVAL_SECONDS)
    raise SystemExit(f"{label.capitalize()} timed out")


def export_bundle(client, source, dashboard_ids: list[str], job_id: str) -> str:
    arns = [
        f"arn:aws:quicksight:{source.region}:{source.account_id}:dashboard/{item}"
        for item in dashboard_ids
    ]
    print(f"Exporting {len(arns)} dashboard(s) from {source.account_id}")
    client.start_asset_bundle_export_job(
        AwsAccountId=source.account_id,
        AssetBundleExportJobId=job_id,
        ResourceArns=arns,
        IncludeAllDependencies=True,
        IncludePermissions=False,
        IncludeTags=False,
        ExportFormat="QUICKSIGHT_JSON",
    )
    job = wait_for(
        lambda: client.describe_asset_bundle_export_job(
            AwsAccountId=source.account_id, AssetBundleExportJobId=job_id
        ),
        "export",
    )
    return job["DownloadUrl"]


def download_bundle(url: str, job_id: str) -> bytes:
    """The URL is short-lived, so call this right after the export."""
    with urllib.request.urlopen(url, timeout=120) as response:
        data = response.read()
    directory = bundle_dir()
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / f"{job_id}.qs"
    path.write_bytes(data)
    print(f"Bundle saved to {path} ({len(data)} bytes)")
    return data


def prepare_bundle(data: bytes, drop_vpc: bool) -> tuple[bytes, dict[str, list[str]]]:
    """Reads asset ids from the <type>/<id>.json entry names.

    The export job only echoes back the requested dashboards, so dependencies have
    to be found this way. With drop_vpc, the source VPC connection is removed so
    the import does not try to recreate it in the target account.
    """
    assets = {asset_type: [] for asset_type in OWNERSHIP}
    output = io.BytesIO()
    with (
        zipfile.ZipFile(io.BytesIO(data)) as source,
        zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as result,
    ):
        for entry in source.infolist():
            if entry.is_dir():
                continue
            path = PurePosixPath(entry.filename)
            asset_type = path.parts[0]
            if drop_vpc and asset_type == "vpcConnection":
                print(f"Dropped source VPC connection {path.stem}")
                continue
            if asset_type in assets and path.suffix == ".json":
                assets[asset_type].append(path.stem)
            result.writestr(entry.filename, source.read(entry))

    if not assets["datasource"]:
        raise SystemExit("Bundle contained no data source to repoint")
    print(
        "Bundle contents: "
        + ", ".join(f"{len(ids)} {name}" for name, ids in assets.items())
    )
    return output.getvalue(), assets


def data_source_overrides(data_source_ids: list[str]) -> list[dict]:
    vpc_arn = optional("QS_TARGET_VPC_CONNECTION_ARN")
    overrides = []
    for data_source_id in data_source_ids:
        override = {
            "DataSourceId": data_source_id,
            "DataSourceParameters": {
                "PostgreSqlParameters": {
                    "Host": required("QS_TARGET_DB_HOST"),
                    "Port": int(optional("QS_TARGET_DB_PORT", "5432")),
                    "Database": required("QS_TARGET_DB_NAME"),
                }
            },
            "Credentials": {
                "CredentialPair": {
                    "Username": required("QS_TARGET_DB_USER"),
                    "Password": required("QS_TARGET_DB_PASSWORD"),
                }
            },
        }
        if vpc_arn:
            override["VpcConnectionProperties"] = {"VpcConnectionArn": vpc_arn}
        overrides.append(override)
    return overrides


def import_bundle(client, account_id: str, job_id: str, bundle: bytes, overrides):
    print(f"Importing into account {account_id}")
    client.start_asset_bundle_import_job(
        AwsAccountId=account_id,
        AssetBundleImportJobId=job_id,
        AssetBundleImportSource={"Body": bundle},
        OverrideParameters={"DataSources": overrides},
        FailureAction="ROLLBACK",
    )
    wait_for(
        lambda: client.describe_asset_bundle_import_job(
            AwsAccountId=account_id, AssetBundleImportJobId=job_id
        ),
        "import",
    )


def grant_ownership(client, account_id: str, assets: dict[str, list[str]]) -> None:
    """Imported assets have no permissions, so they are invisible until granted."""
    owner = optional("QS_TARGET_OWNER_ARN")
    if not owner:
        print("QS_TARGET_OWNER_ARN not set, skipping permission grant")
        print("  imported assets stay invisible in the console until one is granted")
        return

    print(f"Granting ownership to {owner}")
    for asset_type, (method, id_argument, actions) in OWNERSHIP.items():
        grant = {
            "Principal": owner,
            "Actions": [f"quicksight:{action}" for action in actions],
        }
        for asset_id in assets[asset_type]:
            getattr(client, method)(
                AwsAccountId=account_id,
                GrantPermissions=[grant],
                **{id_argument: asset_id},
            )


def refresh_datasets(client, account_id: str, ids: list[str], job_id: str) -> None:
    for data_set_id in ids:
        try:
            client.create_ingestion(
                AwsAccountId=account_id,
                DataSetId=data_set_id,
                IngestionId=f"{job_id}-{data_set_id}"[:128],
            )
            print(f"  SPICE refresh started for {data_set_id}")
        except client.exceptions.ClientError as error:
            # Direct Query datasets reject ingestion
            print(f"  skipped {data_set_id}: {error}")


def main() -> None:
    source, target = account("SOURCE"), account("TARGET")
    dashboard_ids = [
        item.strip()
        for item in required("QS_SOURCE_DASHBOARD_IDS").split(",")
        if item.strip()
    ]
    # Fail on missing database settings before anything is exported
    for name in ("HOST", "NAME", "USER", "PASSWORD"):
        required(f"QS_TARGET_DB_{name}")

    job_id = f"promote-{int(time.time() * 1000)}"
    source_client, target_client = source.client(), target.client()

    url = export_bundle(source_client, source, dashboard_ids, job_id)
    bundle, assets = prepare_bundle(
        download_bundle(url, job_id),
        drop_vpc=bool(optional("QS_TARGET_VPC_CONNECTION_ARN")),
    )
    import_bundle(
        target_client,
        target.account_id,
        job_id,
        bundle,
        data_source_overrides(assets["datasource"]),
    )
    grant_ownership(target_client, target.account_id, assets)
    refresh_datasets(target_client, target.account_id, assets["dataset"], job_id)
    print("Done. Check the dashboards in the target account, then share them.")


if __name__ == "__main__":
    main()
