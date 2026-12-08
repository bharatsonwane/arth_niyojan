# Infra

Tooling that supports the backend but is not part of the running app. It is left
out of the Docker image.

| Folder           | Holds                                                     |
| ---------------- | --------------------------------------------------------- |
| `lambdas/`       | AWS Lambda functions (none yet)                           |
| `quicksight/`    | Copies QuickSight dashboards between AWS accounts, Python |
| `quicksight-ts/` | The same tool in TypeScript                               |
| `temp_scripts/`  | Scenario scripts and the regression runner                |

The two QuickSight tools do the same job and read the same variables. Keep both
in step, or delete the one you do not use.
