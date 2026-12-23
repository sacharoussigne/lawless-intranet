import 'dotenv/config';
import { defineConfig, env } from 'prisma/config';

export default defineConfig({
  schema: 'prisma/schema.prisma',
  migrations: {
    path: 'prisma/migrations',
  },
  datasource: {
    // MIGRATE_DATABASE_URL (Homelab PROD) : options TLS lues par le moteur de migrations (sslcert, sslaccept=strict).
    url: process.env.MIGRATE_DATABASE_URL ?? env('DATABASE_URL'),
  },
});
