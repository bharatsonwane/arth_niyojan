import path from "path";
import { QuickSightClient } from "@aws-sdk/client-quicksight";
import dotenv from "dotenv";

dotenv.config({ path: path.resolve(__dirname, "..", ".env") });

function required(name: string): string {
  const value = process.env[name];
  if (!value) {
    throw new Error(`Missing required environment variable: ${name}`);
  }
  return value;
}

function optional(name: string, fallback: string): string {
  return process.env[name] || fallback;
}

export const config = {
  source: {
    accountId: required("QS_SOURCE_ACCOUNT_ID"),
    region: required("QS_SOURCE_REGION"),
    accessKeyId: required("QS_SOURCE_ACCESS_KEY_ID"),
    secretAccessKey: required("QS_SOURCE_SECRET_ACCESS_KEY"),
    sessionToken: process.env.QS_SOURCE_SESSION_TOKEN,
    dashboardIds: optional("QS_SOURCE_DASHBOARD_IDS", "")
      .split(",")
      .map((id) => id.trim())
      .filter(Boolean),
  },
  target: {
    accountId: required("QS_TARGET_ACCOUNT_ID"),
    region: required("QS_TARGET_REGION"),
    accessKeyId: required("QS_TARGET_ACCESS_KEY_ID"),
    secretAccessKey: required("QS_TARGET_SECRET_ACCESS_KEY"),
    sessionToken: process.env.QS_TARGET_SESSION_TOKEN,
    /* Only set when the target database is reached through a QuickSight VPC connection */
    vpcConnectionArn: process.env.QS_TARGET_VPC_CONNECTION_ARN,
    /* Imported assets carry no permissions, so nobody can see them until an owner is set */
    ownerArn: process.env.QS_TARGET_OWNER_ARN,
    dbHost: optional("QS_TARGET_DB_HOST", ""),
    dbPort: Number(optional("QS_TARGET_DB_PORT", "5432")),
    dbName: optional("QS_TARGET_DB_NAME", ""),
    dbUser: optional("QS_TARGET_DB_USER", ""),
    dbPassword: optional("QS_TARGET_DB_PASSWORD", ""),
  },
  bundleDir: optional("QS_BUNDLE_DIR", path.resolve(__dirname, "..", "tmp")),
};

/* Promotion needs these, inspection does not, so they are checked at the point of use */
export function requirePromoteConfig(): void {
  const missing = [
    ["QS_SOURCE_DASHBOARD_IDS", config.source.dashboardIds.length > 0],
    ["QS_TARGET_DB_HOST", config.target.dbHost],
    ["QS_TARGET_DB_NAME", config.target.dbName],
    ["QS_TARGET_DB_USER", config.target.dbUser],
    ["QS_TARGET_DB_PASSWORD", config.target.dbPassword],
  ]
    .filter(([, value]) => !value)
    .map(([name]) => name);

  if (missing.length > 0) {
    throw new Error(
      `Missing required environment variable(s): ${missing.join(", ")}`,
    );
  }
}

export const sourceClient = new QuickSightClient({
  region: config.source.region,
  credentials: {
    accessKeyId: config.source.accessKeyId,
    secretAccessKey: config.source.secretAccessKey,
    sessionToken: config.source.sessionToken,
  },
});

export const targetClient = new QuickSightClient({
  region: config.target.region,
  credentials: {
    accessKeyId: config.target.accessKeyId,
    secretAccessKey: config.target.secretAccessKey,
    sessionToken: config.target.sessionToken,
  },
});

export function log(message: string): void {
  process.stdout.write(`${message}\n`);
}

export function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
