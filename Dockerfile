# Monorepo image — one app per build (auth | business | shelter | documents | agenda | bank | inventory | media).
# Build: docker build --build-arg APP_NAME=auth --build-arg APP_PORT=3001 -t lawless-auth .
#        docker build --build-arg APP_NAME=business --build-arg APP_PORT=3000 -t lawless-business .

ARG APP_NAME=business
ARG APP_PORT=3000

FROM node:22.24.0-alpine3.24@sha256:c61d3350ca158f233d0089b94230c2225bbad04cf25d7c7b9f7dd1a113ff8a75 AS base
RUN apk add --no-cache libc6-compat openssl
ENV PNPM_HOME="/pnpm"
ENV PATH="$PNPM_HOME:$PATH"
RUN corepack enable && corepack prepare pnpm@11.6.0 --activate

# --- Prune monorepo to this app + workspace deps (packages/*) ---
FROM base AS prune
ARG APP_NAME
WORKDIR /app
COPY . .
RUN pnpm dlx turbo@2.5.0 prune "${APP_NAME}" --docker

# --- Install (workspace deps of this app) ---
FROM base AS installer
WORKDIR /app
COPY --from=prune /app/out/json/ .
COPY --from=prune /app/out/pnpm-lock.yaml ./pnpm-lock.yaml
RUN --mount=type=cache,id=pnpm-store,target=/pnpm/store \
    pnpm config set store-dir /pnpm/store \
    && pnpm install --frozen-lockfile
COPY --from=prune /app/out/full/ .
# Configuration TypeScript commune (fichier racine, non repris par « turbo prune ») : vérification des types.
COPY --from=prune /app/tsconfig.base.json ./tsconfig.base.json

# --- Tests (CI Homelab: homelab-templates ci-node, target « test ») : types + vitest de l'application ---
# Adresse factice hors « localhost » : les tests d'intégration sur base locale sont ignorés.
FROM installer AS test
ARG APP_NAME
ENV DATABASE_URL="postgresql://build:build@db.invalid:5432/build"
RUN pnpm --filter "${APP_NAME}" --if-present run db:generate \
    && pnpm turbo typecheck --filter="${APP_NAME}" \
    && pnpm --filter "${APP_NAME}" --if-present run test

# --- Build ---
FROM installer AS builder
ARG APP_NAME
ARG NEXT_PUBLIC_AUTH_URL
ARG NEXT_PUBLIC_APP_URL
ARG NEXT_PUBLIC_DISPENSARY_URL
ARG NEXT_PUBLIC_SHELTER_URL
ARG BETTER_AUTH_URL
ARG DISPENSARY_URL
ARG SHELTER_URL
WORKDIR /app

ENV NEXT_TELEMETRY_DISABLED=1
# Dummy URL for `prisma generate` at build time only (no real DB connection).
ENV DATABASE_URL="postgresql://build:build@localhost:5432/build"
# NEXT_PUBLIC_* are inlined into client bundles at build time — pass via docker-compose build.args.
ENV NEXT_PUBLIC_AUTH_URL="${NEXT_PUBLIC_AUTH_URL}"
ENV NEXT_PUBLIC_APP_URL="${NEXT_PUBLIC_APP_URL}"
ENV NEXT_PUBLIC_DISPENSARY_URL="${NEXT_PUBLIC_DISPENSARY_URL}"
ENV NEXT_PUBLIC_SHELTER_URL="${NEXT_PUBLIC_SHELTER_URL}"
ENV BETTER_AUTH_URL="${BETTER_AUTH_URL}"
ENV DISPENSARY_URL="${DISPENSARY_URL}"
ENV SHELTER_URL="${SHELTER_URL}"

# Webpack build + standalone output (avoids turbopack hashed externals at runtime).
RUN DATABASE_URL="postgresql://build:build@localhost:5432/build" \
    pnpm turbo build --filter="${APP_NAME}"

# API-only apps (e.g. documents) may have no public/ — COPY in runner stage still expects the path.
RUN mkdir -p "/app/apps/${APP_NAME}/public"

# Self-contained Prisma CLI for runtime migrations (npm flat install).
# overrides : cross-spawn corrigé (CVE-2026-137199) dans les dépendances de la CLI Prisma.
RUN mkdir -p /prisma-tools \
    && echo '{"private":true,"overrides":{"cross-spawn":"^7.1.0"}}' > /prisma-tools/package.json \
    && npm install prisma@7.8.0 dotenv@17.2.3 --prefix /prisma-tools --omit=dev

# --- Runtime (Next.js standalone — traced node_modules) ---
FROM node:22.24.0-alpine3.24@sha256:c61d3350ca158f233d0089b94230c2225bbad04cf25d7c7b9f7dd1a113ff8a75 AS runner
ARG APP_NAME
ARG APP_PORT
# Correctifs Alpine ; npm, npx et corepack retirés de l'image finale (inutiles à l'exécution, et leur
# copie de cross-spawn porte une faille critique).
RUN apk upgrade --no-cache \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
       /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack

RUN apk add --no-cache libc6-compat openssl

WORKDIR /app

ENV NODE_ENV=production
ENV NEXT_TELEMETRY_DISABLED=1
ENV APP_NAME="${APP_NAME}"
ENV PORT="${APP_PORT}"
ENV HOSTNAME="0.0.0.0"

RUN addgroup --system --gid 1001 nodejs \
  && adduser --system --uid 1001 nextjs

COPY docker/docker-entrypoint.sh /docker-entrypoint.sh
RUN chmod +x /docker-entrypoint.sh

COPY --from=builder /prisma-tools /prisma-tools

# Standalone bundle (monorepo layout: apps/<name>/server.js)
COPY --from=builder --chown=nextjs:nodejs /app/apps/${APP_NAME}/.next/standalone ./
COPY --from=builder --chown=nextjs:nodejs /app/apps/${APP_NAME}/.next/static ./apps/${APP_NAME}/.next/static
COPY --from=builder --chown=nextjs:nodejs /app/apps/${APP_NAME}/public ./apps/${APP_NAME}/public
COPY --from=builder --chown=nextjs:nodejs /app/apps/${APP_NAME}/prisma ./apps/${APP_NAME}/prisma
COPY --from=builder --chown=nextjs:nodejs /app/apps/${APP_NAME}/prisma.config.mjs ./apps/${APP_NAME}/prisma.config.mjs

USER nextjs

ENTRYPOINT ["/docker-entrypoint.sh"]
