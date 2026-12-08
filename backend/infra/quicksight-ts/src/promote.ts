/* Copies QuickSight dashboards and all of their dependencies (analyses, datasets, */
/* data sources) from a source AWS account to a target AWS account, repointing the */
/* data sources at the target database and granting an owner on the result. */
/* */
/* Usage (from infra/quicksight-ts): */
/*   npm run promote */
/* */
/* Safe to re-run: the import overwrites assets with the same IDs in the target. */

import fs from "fs";
import path from "path";
import {
  StartAssetBundleExportJobCommand,
  DescribeAssetBundleExportJobCommand,
  StartAssetBundleImportJobCommand,
  DescribeAssetBundleImportJobCommand,
  CreateIngestionCommand,
  UpdateDashboardPermissionsCommand,
  UpdateAnalysisPermissionsCommand,
  UpdateDataSetPermissionsCommand,
  UpdateDataSourcePermissionsCommand,
  type AssetBundleImportJobDataSourceOverrideParameters,
} from "@aws-sdk/client-quicksight";
import JSZip from "jszip";
import {
  config,
  log,
  requirePromoteConfig,
  sleep,
  sourceClient,
  targetClient,
} from "./config";

const POLL_INTERVAL_MS = 5000;
const POLL_TIMEOUT_MS = 10 * 60 * 1000;

type BundleAssets = {
  dataSourceIds: string[];
  dataSetIds: string[];
  analysisIds: string[];
  dashboardIds: string[];
};

const OWNER_ACTIONS = {
  dashboard: [
    "quicksight:DescribeDashboard",
    "quicksight:ListDashboardVersions",
    "quicksight:UpdateDashboardPermissions",
    "quicksight:QueryDashboard",
    "quicksight:UpdateDashboard",
    "quicksight:DeleteDashboard",
    "quicksight:DescribeDashboardPermissions",
    "quicksight:UpdateDashboardPublishedVersion",
  ],
  analysis: [
    "quicksight:RestoreAnalysis",
    "quicksight:UpdateAnalysisPermissions",
    "quicksight:DeleteAnalysis",
    "quicksight:QueryAnalysis",
    "quicksight:DescribeAnalysisPermissions",
    "quicksight:DescribeAnalysis",
    "quicksight:UpdateAnalysis",
  ],
  dataSet: [
    "quicksight:UpdateDataSetPermissions",
    "quicksight:DescribeDataSet",
    "quicksight:DescribeDataSetPermissions",
    "quicksight:PassDataSet",
    "quicksight:DescribeIngestion",
    "quicksight:ListIngestions",
    "quicksight:UpdateDataSet",
    "quicksight:DeleteDataSet",
    "quicksight:CreateIngestion",
    "quicksight:CancelIngestion",
  ],
  dataSource: [
    "quicksight:UpdateDataSourcePermissions",
    "quicksight:DescribeDataSource",
    "quicksight:DescribeDataSourcePermissions",
    "quicksight:PassDataSource",
    "quicksight:UpdateDataSource",
    "quicksight:DeleteDataSource",
  ],
};

async function runExport(jobId: string): Promise<string> {
  const dashboardArns = config.source.dashboardIds.map(
    (dashboardId) =>
      `arn:aws:quicksight:${config.source.region}:${config.source.accountId}:dashboard/${dashboardId}`,
  );
  log(
    `Exporting ${dashboardArns.length} dashboard(s) from ${config.source.accountId}`,
  );

  await sourceClient.send(
    new StartAssetBundleExportJobCommand({
      AwsAccountId: config.source.accountId,
      AssetBundleExportJobId: jobId,
      ResourceArns: dashboardArns,
      IncludeAllDependencies: true,
      IncludePermissions: false,
      IncludeTags: false,
      ExportFormat: "QUICKSIGHT_JSON",
    }),
  );

  const deadline = Date.now() + POLL_TIMEOUT_MS;
  while (Date.now() < deadline) {
    const job = await sourceClient.send(
      new DescribeAssetBundleExportJobCommand({
        AwsAccountId: config.source.accountId,
        AssetBundleExportJobId: jobId,
      }),
    );

    if (job.JobStatus === "SUCCESSFUL") {
      if (!job.DownloadUrl) {
        throw new Error("Export succeeded but returned no download URL");
      }
      log("Export complete");
      return job.DownloadUrl;
    }

    if (job.JobStatus === "FAILED") {
      throw new Error(`Export failed: ${JSON.stringify(job.Errors, null, 2)}`);
    }

    log(`  export status: ${job.JobStatus}`);
    await sleep(POLL_INTERVAL_MS);
  }

  throw new Error("Export timed out");
}

/* The download URL is short-lived, so this must run immediately after the export poll */
async function downloadBundle(
  downloadUrl: string,
  jobId: string,
): Promise<Uint8Array> {
  const response = await fetch(downloadUrl);
  if (!response.ok) {
    throw new Error(`Bundle download failed with status ${response.status}`);
  }

  const bytes = new Uint8Array(await response.arrayBuffer());
  fs.mkdirSync(config.bundleDir, { recursive: true });
  const bundlePath = path.join(config.bundleDir, `${jobId}.qs`);
  fs.writeFileSync(bundlePath, bytes);
  log(`Bundle saved to ${bundlePath} (${bytes.byteLength} bytes)`);

  return bytes;
}

/* The export job only echoes back the dashboard ARNs that were requested, so the */
/* resolved dependency ids have to be read from the bundle's own entry paths, which */
/* are <assetType>/<assetId>.json. When the target has its own VPC connection, the */
/* source one is dropped so the import does not try to recreate it with subnets and */
/* security groups that do not exist in the target account. */
async function prepareBundle(
  bytes: Uint8Array,
): Promise<BundleAssets & { bundle: Uint8Array }> {
  const zip = await JSZip.loadAsync(bytes);
  const entryNames = Object.keys(zip.files).filter(
    (name) => !zip.files[name].dir,
  );

  const idsOfType = (assetType: string): string[] =>
    entryNames
      .filter(
        (name) => name.startsWith(`${assetType}/`) && name.endsWith(".json"),
      )
      .map((name) => path.basename(name, ".json"));

  const dataSourceIds = idsOfType("datasource");
  const dataSetIds = idsOfType("dataset");
  const analysisIds = idsOfType("analysis");
  const dashboardIds = idsOfType("dashboard");

  if (dataSourceIds.length === 0) {
    throw new Error("Bundle contained no data source to repoint");
  }

  log(
    `Bundle contents: ${dataSourceIds.length} data source(s), ${dataSetIds.length} dataset(s), ` +
      `${analysisIds.length} analysis(es), ${dashboardIds.length} dashboard(s)`,
  );

  if (config.target.vpcConnectionArn) {
    const droppedVpcConnections = idsOfType("vpcConnection");
    for (const vpcConnectionId of droppedVpcConnections) {
      zip.remove(`vpcConnection/${vpcConnectionId}.json`);
    }
    if (droppedVpcConnections.length > 0) {
      log(
        `Dropped ${droppedVpcConnections.length} source VPC connection(s) from the bundle`,
      );
    }
  }

  const bundle = await zip.generateAsync({ type: "uint8array" });
  return { bundle, dataSourceIds, dataSetIds, analysisIds, dashboardIds };
}

function buildDataSourceOverrides(
  dataSourceIds: string[],
): AssetBundleImportJobDataSourceOverrideParameters[] {
  return dataSourceIds.map((dataSourceId) => ({
    DataSourceId: dataSourceId,
    DataSourceParameters: {
      PostgreSqlParameters: {
        Host: config.target.dbHost,
        Port: config.target.dbPort,
        Database: config.target.dbName,
      },
    },
    ...(config.target.vpcConnectionArn
      ? {
          VpcConnectionProperties: {
            VpcConnectionArn: config.target.vpcConnectionArn,
          },
        }
      : {}),
    Credentials: {
      CredentialPair: {
        Username: config.target.dbUser,
        Password: config.target.dbPassword,
      },
    },
  }));
}

async function runImport(
  jobId: string,
  bundle: Uint8Array,
  dataSourceOverrides: AssetBundleImportJobDataSourceOverrideParameters[],
): Promise<void> {
  log(`Importing into account ${config.target.accountId}`);

  await targetClient.send(
    new StartAssetBundleImportJobCommand({
      AwsAccountId: config.target.accountId,
      AssetBundleImportJobId: jobId,
      AssetBundleImportSource: { Body: bundle },
      OverrideParameters: { DataSources: dataSourceOverrides },
      FailureAction: "ROLLBACK",
    }),
  );

  const deadline = Date.now() + POLL_TIMEOUT_MS;
  while (Date.now() < deadline) {
    const job = await targetClient.send(
      new DescribeAssetBundleImportJobCommand({
        AwsAccountId: config.target.accountId,
        AssetBundleImportJobId: jobId,
      }),
    );

    if (job.JobStatus === "SUCCESSFUL") {
      log("Import complete");
      return;
    }

    if (
      job.JobStatus?.startsWith("FAILED") ||
      job.JobStatus?.startsWith("ROLLED_BACK")
    ) {
      throw new Error(
        `Import ${job.JobStatus}: ${JSON.stringify(job.Errors ?? job.RollbackErrors, null, 2)}`,
      );
    }

    log(`  import status: ${job.JobStatus}`);
    await sleep(POLL_INTERVAL_MS);
  }

  throw new Error("Import timed out");
}

/* Imported assets arrive with no permissions, which makes them invisible in the console */
/* even though they exist, so an owner has to be granted explicitly afterwards */
async function grantOwnership(assets: BundleAssets): Promise<void> {
  const ownerArn = config.target.ownerArn;
  if (!ownerArn) {
    log("QS_TARGET_OWNER_ARN not set, skipping permission grant");
    log(
      "  the imported assets will not be visible in the console until an owner is granted",
    );
    return;
  }

  log(`Granting ownership to ${ownerArn}`);

  for (const dataSourceId of assets.dataSourceIds) {
    await targetClient.send(
      new UpdateDataSourcePermissionsCommand({
        AwsAccountId: config.target.accountId,
        DataSourceId: dataSourceId,
        GrantPermissions: [
          { Principal: ownerArn, Actions: OWNER_ACTIONS.dataSource },
        ],
      }),
    );
  }

  for (const dataSetId of assets.dataSetIds) {
    await targetClient.send(
      new UpdateDataSetPermissionsCommand({
        AwsAccountId: config.target.accountId,
        DataSetId: dataSetId,
        GrantPermissions: [
          { Principal: ownerArn, Actions: OWNER_ACTIONS.dataSet },
        ],
      }),
    );
  }

  for (const analysisId of assets.analysisIds) {
    await targetClient.send(
      new UpdateAnalysisPermissionsCommand({
        AwsAccountId: config.target.accountId,
        AnalysisId: analysisId,
        GrantPermissions: [
          { Principal: ownerArn, Actions: OWNER_ACTIONS.analysis },
        ],
      }),
    );
  }

  for (const dashboardId of assets.dashboardIds) {
    await targetClient.send(
      new UpdateDashboardPermissionsCommand({
        AwsAccountId: config.target.accountId,
        DashboardId: dashboardId,
        GrantPermissions: [
          { Principal: ownerArn, Actions: OWNER_ACTIONS.dashboard },
        ],
      }),
    );
  }

  log(
    `  granted on ${assets.dataSourceIds.length} data source(s), ${assets.dataSetIds.length} dataset(s), ` +
      `${assets.analysisIds.length} analysis(es), ${assets.dashboardIds.length} dashboard(s)`,
  );
}

/* Direct Query datasets reject ingestion, so a failure here is skipped rather than fatal */
async function refreshDatasets(
  dataSetIds: string[],
  jobId: string,
): Promise<void> {
  for (const dataSetId of dataSetIds) {
    try {
      await targetClient.send(
        new CreateIngestionCommand({
          AwsAccountId: config.target.accountId,
          DataSetId: dataSetId,
          IngestionId: `${jobId}-${dataSetId}`.slice(0, 128),
        }),
      );
      log(`  SPICE refresh started for ${dataSetId}`);
    } catch (error) {
      log(`  skipped ${dataSetId}: ${(error as Error).message}`);
    }
  }
}

async function main(): Promise<void> {
  requirePromoteConfig();

  const jobId = `promote-${Date.now()}`;

  const downloadUrl = await runExport(jobId);
  const downloaded = await downloadBundle(downloadUrl, jobId);
  const { bundle, ...assets } = await prepareBundle(downloaded);

  log(
    `Repointing data source(s) at ${config.target.dbHost}/${config.target.dbName}`,
  );
  await runImport(
    jobId,
    bundle,
    buildDataSourceOverrides(assets.dataSourceIds),
  );
  await grantOwnership(assets);
  await refreshDatasets(assets.dataSetIds, jobId);

  log(
    "Done. Verify the dashboards in the target account, then share them with users.",
  );
}

main().catch((error: Error) => {
  process.stderr.write(`${error.message}\n`);
  process.exit(1);
});
