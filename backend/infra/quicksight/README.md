# QuickSight promotion

Copies QuickSight dashboards — with their analyses, datasets and data sources — from one
AWS account to another, repointing the data sources at the target account's database.

Self-contained: its own `requirements.txt`, virtual environment and `.env`. It does not use the
backend's dependencies and is not part of the backend build.

## Setup

```bash
cd infra/quicksight
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
```

Fill in `.env`. For SSO logins, take the three credential values from the AWS access
portal (account -> AdministratorAccess -> Access keys -> "Environment variables"). They
expire after a few hours; refresh them before a run.

## Finding the values

```bash
python inspect_account.py
```

Lists the target account's dashboards, users and VPC connections, which is where
`QS_TARGET_OWNER_ARN` and `QS_TARGET_VPC_CONNECTION_ARN` come from.

Dashboard IDs come from the source account's console URLs:
`.../dashboards/<this-uuid>`. Only dashboards need listing — analyses, datasets and data
sources are pulled in as dependencies.

## Running

```bash
python promote.py
```

Steps performed:

1. Exports the listed dashboards with all dependencies, without permissions.
2. Downloads the bundle to `tmp/`.
3. Reads the resolved dependency ids from the bundle's entry paths.
4. Drops the source VPC connection when the target has its own.
5. Imports into the target account, overriding host, database, credentials and VPC
   connection. Rolls back on any failure.
6. Grants `QS_TARGET_OWNER_ARN` owner on everything imported.
7. Triggers SPICE ingestion; Direct Query datasets are skipped.

Re-running overwrites the same asset ids rather than duplicating them.

## Inspecting a bundle

```bash
python inspect_account.py tmp/promote-1234567890.qs
```

Prints the asset counts and each dataset's SQL. Useful when a copied dashboard renders
but its visuals error — the schema and table names travel across unchanged, so a query
referencing something that only exists in the source database will fail in the target.

## What this does not copy

Permissions are deliberately excluded, because the source account's users do not exist in
the target account. After a run, still done by hand in the target account:

- Register users. Usernames must match what the RLS dataset returns, which is normally
  the lower-case email — a case mismatch silently returns zero rows.
- Share the dashboards with those users.
- Add the frontend origin under Domains and embedding.
- Create the IAM embed policy and attach it to the backend role.
- Point the backend's `AWS_ACCOUNT_ID` at the target account.

Dashboard ids are preserved across accounts, so backend dashboard id config does not
change.

## Database objects are not copied either

Datasets reference database objects by name. If a dataset queries a view that was created
by hand in the source database, the copied dataset will fail in the target until that view
exists there too. Use `python inspect_account.py <bundle>` to see exactly what each dataset
queries.
