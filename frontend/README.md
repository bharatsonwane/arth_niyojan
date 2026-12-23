# Arth Niyojan — Frontend

[← Project README](../README.md)

**Arth Niyojan** (this app) manages **personal finance**. Company finance will
be handled by a separate app, **Arth Prabandhan**.

React 19 + TypeScript + Vite application.

## Getting started

```bash
nvm use
npm install
cp .env.example .env
npm run dev            # http://localhost:5177
```

The dev server proxies `/api` and `/uploads` to `VITE_API_URL` (default `http://localhost:5100`). Start [node_api](../backend/apps/node_api/README.md) to serve them.

## Scripts

| Script             | Description                          |
| ------------------ | ------------------------------------ |
| `npm run dev`      | Start Vite dev server                |
| `npm run build`    | Lint, format check, production build |
| `npm run check`    | Lint + format check                  |
| `npm run test:e2e` | Playwright tests                     |

For first-time Playwright setup, run `npx playwright install chromium`.

Conventions for working in this folder are in [CLAUDE.md](./CLAUDE.md).
