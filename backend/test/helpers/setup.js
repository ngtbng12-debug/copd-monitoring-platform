import { createApp } from "../../src/app.js";
import { loadConfig } from "../../src/config.js";
import { createMetrics } from "../../src/metrics.js";
import { createFakeRepo } from "./fakeRepo.js";

export const testEnv = {
  NODE_ENV: "test",
  DATABASE_URL: "postgres://unused",
  JWT_SECRET: "test-secret-that-is-at-least-32-characters-long",
  RATE_LIMIT_ENABLED: "false",
};

const silent = { info() {}, warn() {}, error() {} };

export function setup() {
  const config = loadConfig(testEnv);
  const repo = createFakeRepo();
  const metrics = createMetrics();
  const app = createApp({ repo, config, metrics, logger: silent });
  return { app, repo, config, metrics, silent };
}
