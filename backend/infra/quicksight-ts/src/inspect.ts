/* Read-only helper for finding the values promote.ts needs, and for seeing what is */
/* actually inside an exported bundle. */
/* */
/* Usage (from infra/quicksight-ts): */
/*   npm run inspect                 list target account dashboards, users, VPC connections */
/*   npm run inspect -- <bundle.qs>  list a bundle's assets and print each dataset's SQL */

import fs from "fs";
import path from "path";
import {
  ListDashboardsCommand,
  ListUsersCommand,
  ListVPCConnectionsCommand,
} from "@aws-sdk/client-quicksight";
import JSZip from "jszip";
import { config, log, targetClient } from "./config";

type PhysicalTable = {
  customSql?: { sqlQuery?: string };
  relationalTable?: { schema?: string; name?: string };
};

async function inspectAccount(): Promise<void> {
  log(`Target account ${config.target.accountId} (${config.target.region})\n`);

  const dashboards = await targetClient.send(
    new ListDashboardsCommand({ AwsAccountId: config.target.accountId }),
  );
  log(`Dashboards (${dashboards.DashboardSummaryList?.length ?? 0}):`);
  for (const dashboard of dashboards.DashboardSummaryList ?? []) {
    log(`  ${dashboard.DashboardId}  ${dashboard.Name}`);
  }

  log("\nUsers (use one of these ARNs for QS_TARGET_OWNER_ARN):");
  try {
    const users = await targetClient.send(
      new ListUsersCommand({
        AwsAccountId: config.target.accountId,
        Namespace: "default",
      }),
    );
    for (const user of users.UserList ?? []) {
      log(`  [${user.Role}] ${user.UserName}`);
      log(`    ${user.Arn}`);
    }
  } catch (error) {
    log(`  unavailable: ${(error as Error).message}`);
  }

  log(
    "\nVPC connections (use the AVAILABLE one for QS_TARGET_VPC_CONNECTION_ARN):",
  );
  try {
    const connections = await targetClient.send(
      new ListVPCConnectionsCommand({ AwsAccountId: config.target.accountId }),
    );
    for (const connection of connections.VPCConnectionSummaries ?? []) {
      log(`  [${connection.Status}] ${connection.Name}`);
      log(`    ${connection.Arn}`);
    }
  } catch (error) {
    log(`  unavailable: ${(error as Error).message}`);
  }
}

/* Dataset SQL is the usual culprit when a copied dashboard renders but errors, since */
/* schema and table names travel across unchanged and may not exist in the target */
async function inspectBundle(bundlePath: string): Promise<void> {
  const resolved = path.resolve(bundlePath);
  if (!fs.existsSync(resolved)) {
    throw new Error(`Bundle not found: ${resolved}`);
  }

  const zip = await JSZip.loadAsync(fs.readFileSync(resolved));
  const entryNames = Object.keys(zip.files).filter(
    (name) => !zip.files[name].dir,
  );

  log(`${resolved}\n`);
  for (const assetType of [
    "datasource",
    "dataset",
    "analysis",
    "dashboard",
    "vpcConnection",
  ]) {
    const matching = entryNames.filter((name) =>
      name.startsWith(`${assetType}/`),
    );
    log(`${assetType}: ${matching.length}`);
  }

  log("\nDataset queries:");
  for (const name of entryNames.filter((entry) =>
    entry.startsWith("dataset/"),
  )) {
    const asset = JSON.parse(await zip.files[name].async("string"));
    log(
      `\n  ${asset.name} [${asset.importMode}]  (${path.basename(name, ".json")})`,
    );
    for (const table of Object.values<PhysicalTable>(
      asset.physicalTableMap ?? {},
    )) {
      if (table.customSql?.sqlQuery) {
        log(`    ${table.customSql.sqlQuery.replace(/\n/g, "\n    ")}`);
      } else if (table.relationalTable) {
        log(
          `    TABLE ${table.relationalTable.schema}.${table.relationalTable.name}`,
        );
      }
    }
  }
}

async function main(): Promise<void> {
  const bundlePath = process.argv[2];
  if (bundlePath) {
    await inspectBundle(bundlePath);
    return;
  }
  await inspectAccount();
}

main().catch((error: Error) => {
  process.stderr.write(`${error.message}\n`);
  process.exit(1);
});
