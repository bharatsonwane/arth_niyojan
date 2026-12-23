ARG NODE_VERSION=26.14.0
FROM node:${NODE_VERSION}-bookworm-slim AS base
WORKDIR /app

FROM base AS dependencies
COPY package*.json ./
RUN npm ci

FROM dependencies AS localdev
COPY . .
EXPOSE 5100
EXPOSE 9230
CMD ["npm", "run", "dev"]

FROM dependencies AS builder
COPY . .
RUN rm -rf dist && npm run build

FROM base AS prod
COPY package*.json ./
RUN npm ci --omit=dev
COPY --from=builder /app/dist ./dist
COPY public ./public
EXPOSE 5100
CMD ["npm", "run", "start"]
