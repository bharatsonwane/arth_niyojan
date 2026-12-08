# Stage 1: Base image
ARG NODE_VERSION=24.16.0
FROM node:${NODE_VERSION}-alpine AS base
WORKDIR /app
COPY package*.json ./

# Stage 2: Dependencies
FROM base AS dependencies
RUN npm install

# Stage 3: Localdev environment
FROM dependencies AS localdev
COPY . .
ENV HOST=0.0.0.0
# We pass VITE_API_URL so the proxy knows how to reach the backend from inside Docker
ENV VITE_API_URL=http://host.docker.internal:5100

EXPOSE 5177
CMD ["npm", "run", "dev", "--", "--host"]

# Stage 4: Builder
FROM dependencies AS builder
COPY . .
RUN npm run build

# Stage 5: Prod environment
FROM nginx:alpine AS prod
# Copy built static assets
COPY --from=builder /app/dist /usr/share/nginx/html
# Copy custom Nginx configuration
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
