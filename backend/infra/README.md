# Infra

Tooling that supports the backend but is not part of the running apps. It is
left out of the Docker images.

| Folder | Holds |
| --- | --- |
| `lambdas/` | AWS Lambda functions (none yet) |
| `quicksight/` | Copies QuickSight dashboards between AWS accounts, Python |
| `quicksight-ts/` | The same tool in TypeScript |
| `stock_screen/` | Screens Nifty companies and writes a CSV |
| `tempScripts/` | Scenario scripts and the regression runner |
| `terraform/` | AWS infrastructure (none yet) |

The two QuickSight tools do the same job and read the same variables. Keep both
in step, or delete the one you do not use.
