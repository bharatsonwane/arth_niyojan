# Arth Niyojan — Frontend

React 19 + TypeScript + Vite application.

## Getting started

```bash
nvm use
npm install
cp .env.example .env
npm run dev            # http://localhost:5173
```

The dev server proxies `/api` and `/uploads` to `VITE_API_URL` (default `http://localhost:5100`).

## Scripts

| Script             | Description                          |
| ------------------ | ------------------------------------ |
| `npm run dev`      | Start Vite dev server                |
| `npm run build`    | Lint, format check, production build |
| `npm run check`    | Lint + format check                  |
| `npm run test:e2e` | Playwright tests                     |

For first-time Playwright setup, run `npx playwright install chromium`.

Conventions for working in this folder are in [CLAUDE.md](./CLAUDE.md).
