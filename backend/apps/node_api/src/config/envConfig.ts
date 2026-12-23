import dotenv from "dotenv";
import { z } from "zod";

dotenv.config();

/**
 * Single source of truth for environment variables.
 * `process.env` may only be read here and in src/utils/logger.ts.
 */
const envConfigSchema = z.object({
  server: z.object({
    APP_ENV: z.enum(["dev", "qa", "uat", "prod"]),
    NODE_ENV: z.enum(["dev", "prod", "test"]),
    API_PORT: z.number().int().positive(),
    FRONTEND_URL: z.string().url(),
  }),
});

const parsed = envConfigSchema.parse({
  server: {
    APP_ENV: process.env.APP_ENV || "dev",
    NODE_ENV: process.env.NODE_ENV || "dev",
    API_PORT: Number(process.env.API_PORT || 5100),
    FRONTEND_URL: process.env.FRONTEND_URL || "http://localhost:5177",
  },
});

export const envConfig = parsed;
