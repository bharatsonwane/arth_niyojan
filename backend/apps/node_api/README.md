# node_api

[← Backend README](../../README.md)

The main Arth Niyojan API: Node.js, Express and TypeScript.

Run the commands in this file from `apps/node_api/`.

## Getting started

```bash
nvm use
npm install
cp .env.sample .env
npm run dev            # http://localhost:5100
```

- Health check: http://localhost:5100/api/health

`python_api` is a separate FastAPI service. The frontend talks to `node_api`.

## Checks

```bash
npm run check
```

## Adding a route

1. Add a controller in `src/controllers/`.
2. Add a route module in `src/routes/`.
3. Mount it from `src/routes/routes.ts`.
