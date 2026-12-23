#!/bin/sh
set -e

APP_DIR="/app/apps/${APP_NAME}"

# RUN_MIGRATIONS_ON_START=false : migrations lancées à part (ex. Job Kubernetes avant le déploiement).
if [ "${RUN_MIGRATIONS_ON_START:-true}" != "false" ] && [ -n "$DATABASE_URL" ] && [ -f "${APP_DIR}/prisma/schema.prisma" ]; then
  echo "Running prisma migrate deploy..."
  cd "${APP_DIR}"
  # prisma.config.mjs imports dotenv — not bundled in Next standalone output.
  NODE_PATH="/prisma-tools/node_modules${NODE_PATH:+:$NODE_PATH}" \
    /prisma-tools/node_modules/.bin/prisma migrate deploy
fi

echo "Starting Next.js on port ${PORT:-3000}..."
cd "${APP_DIR}"
exec node server.js
