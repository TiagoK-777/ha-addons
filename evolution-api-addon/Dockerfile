# syntax=docker/dockerfile:1

# Evolution API v2.4.0 built from upstream source (pinned by commit) with the
# license-verification patch applied, running under HA's S6-Overlay + Bashio base.
ARG NODE_IMAGE="node:24.24.0-alpine3.25"
ARG BASE_IMAGE="ghcr.io/hassio-addons/base:22.0.1"

###############################################################################
# 1. Builder: clone pinned upstream commit, patch out licensing, compile dist
###############################################################################
FROM ${NODE_IMAGE} AS builder

ARG EVOLUTION_COMMIT="43079e426c8e2627d1d0317f07d40e0ca2d1894d"
ENV CI="true" \
    HUSKY="0" \
    DOCKER_ENV="true" \
    DATABASE_PROVIDER="postgresql" \
    DATABASE_CONNECTION_URI="postgresql://postgres:postgres@127.0.0.1:5432/evolution?schema=public"

RUN apk add --no-cache git bash

WORKDIR /evolution

# Exact commit of upstream tag 2.4.0 (evolution-foundation/evolution-api).
RUN git init \
    && git remote add origin https://github.com/evolution-foundation/evolution-api.git \
    && git fetch --depth 1 origin "${EVOLUTION_COMMIT}" \
    && git checkout --detach FETCH_HEAD

COPY patches/remove-license.patch /tmp/remove-license.patch
RUN git apply --check /tmp/remove-license.patch && \
    git apply /tmp/remove-license.patch

# Install dependencies and apply package.json patch-package patches.
# npm 11.21+ gates postinstall scripts behind allowScripts; Evolution dependencies
# such as Prisma engines, Baileys, sharp and esbuild require them to build correctly.
RUN --mount=type=cache,target=/root/.npm \
    npm ci --no-audit --no-fund --dangerously-allow-all-scripts && npx patch-package

# Generate Prisma client for PostgreSQL, just like upstream Dockerfile does.
RUN bash ./Docker/scripts/generate_database.sh && \
    NODE_OPTIONS="--max-old-space-size=3072" npm run build

###############################################################################
# 2. Final image: Home Assistant S6-Overlay + Bashio, embedded PG 17 & Redis 8
###############################################################################
ARG BASE_IMAGE
FROM ${BASE_IMAGE}

ENV DOCKER_ENV="true" \
    TZ="America/Sao_Paulo" \
    WORKDIR="/evolution" \
    PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

RUN apk add --no-cache \
    bash \
    curl \
    ffmpeg \
    jq \
    libstdc++ \
    openssl \
    postgresql17 \
    postgresql17-contrib \
    redis \
    rsync \
    su-exec \
    tzdata \
    && mkdir -p /data /run/postgresql /run/redis /evolution

# Bring Node.js 24 binary and npm/npx from the pinned builder (same Alpine 3.25 + musl).
COPY --from=builder /usr/local/bin/node /usr/local/bin/node
COPY --from=builder /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -sf /usr/local/lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -sf /usr/local/lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

WORKDIR /evolution

COPY --from=builder /evolution/package.json ./package.json
COPY --from=builder /evolution/package-lock.json ./package-lock.json
COPY --from=builder /evolution/prisma.config.ts ./prisma.config.ts
COPY --from=builder /evolution/runWithProvider.js ./runWithProvider.js
COPY --from=builder /evolution/node_modules ./node_modules
COPY --from=builder /evolution/prisma ./prisma
COPY --from=builder /evolution/dist ./dist
COPY --from=builder /evolution/manager ./manager
COPY --from=builder /evolution/public ./public

# Internal instances folder always points to persistent addon volume (/data/instances).
RUN rm -rf /evolution/instances && ln -snf /data/instances /evolution/instances

# Supervisor helper scripts (bashio) and custom component payload + S6 services.
COPY custom_component /usr/share/whatsapp-custom-component
COPY rootfs/ /
RUN chmod 0755 /usr/libexec/evolution-addon/*.sh \
    && find /etc/s6-overlay -type f -exec chmod 0644 {} + \
    && find /etc/s6-overlay/s6-rc.d -type f -name run -exec chmod 0755 {} + \
    && chmod 0644 /usr/libexec/evolution-addon/lib.sh

# S6-Overlay bundles-level metadata (set /init entrypoint inherited from base image).
ENV S6_BEHAVIOUR_IF_STAGE2_FAILS="2" \
    S6_KILL_FINISH_MAXTIME="20000" \
    S6_SERVICES_GRACETIME="20000"
