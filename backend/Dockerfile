# syntax=docker/dockerfile:1.7
# ---- deps: chỉ cài dependency production, tận dụng cache layer ----
FROM node:26-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund

# ---- runtime: image nhỏ, chạy user không phải root ----
FROM node:26-alpine AS runtime
ARG APP_VERSION=dev
ENV NODE_ENV=production \
    APP_VERSION=${APP_VERSION} \
    PORT=3000
WORKDIR /app
# Gỡ npm/npx/corepack khỏi image chạy: runtime không cần, và chúng kéo theo
# dependency có CVE (cross-spawn, brace-expansion).
RUN apk add --no-cache tini \
 && rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack
COPY --from=deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json ./
COPY --chown=node:node src ./src
COPY --chown=node:node migrations ./migrations
USER node
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://127.0.0.1:3000/health > /dev/null || exit 1
# tini làm PID 1 -> chuyển SIGTERM đúng cách cho graceful shutdown
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "src/server.js"]
LABEL org.opencontainers.image.source="https://github.com/ngtbng12-debug/copd-monitoring-platform" \
      org.opencontainers.image.title="copd-backend"
