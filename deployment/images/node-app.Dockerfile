# The web server image (P1.27; SvelteKit since P1.20j, ADR 0054). Three stages on one base: build the SvelteKit server,
# install production dependencies, then copy only what `node interfaces/web/server.ts` loads into a runtime stage that
# runs as 65532 with no shell work after.
# Node runs the TypeScript sources directly (type stripping, Node 26). The base is the official Node Debian slim image,
# trixie (Alex, 2026-10-07 01:29Z, P1.27d; the glibc builds of rolldown and lightningcss are in the lockfile), pinned by
# its multi-arch index digest, recorded in deployment/images/bases.lock.json, and pulled from our GHCR mirror by that
# digest (P2.26b; mirror.yml copies and signs it, ADR 0033); images.test.ts holds every FROM to that lock through
# deployment/mirror.list.json. The stages install no OS packages.

FROM ghcr.io/undefined6799/mirror/node@sha256:930557a230abacbc3f4fd9b8648abf8f4bee1e17cb72195dcdfb2f709bc85b33 AS build
# Only the web app has an image so far; any other APP fails the build instead of producing a mislabelled image.
ARG APP=web
WORKDIR /app
COPY . .
RUN test "$APP" = web && npm ci --ignore-scripts
# .dockerignore leaves the test-only routes out of the context, so neither this bundle nor the route table server.ts
# reads at start holds them (images.test.ts prod_image_has_ssr_build_only).
RUN npm run build -w @unset/interfaces-web

FROM ghcr.io/undefined6799/mirror/node@sha256:930557a230abacbc3f4fd9b8648abf8f4bee1e17cb72195dcdfb2f709bc85b33 AS deps
WORKDIR /app
COPY . .
RUN npm ci --ignore-scripts --omit=dev

FROM ghcr.io/undefined6799/mirror/node@sha256:930557a230abacbc3f4fd9b8648abf8f4bee1e17cb72195dcdfb2f709bc85b33 AS runtime
LABEL org.opencontainers.image.source="https://github.com/Undefined6799/unset"
LABEL org.opencontainers.image.licenses="AGPL-3.0-only"
ENV NODE_ENV=production
WORKDIR /app
COPY --from=deps /app/package.json /app/package.json
COPY --from=deps /app/node_modules /app/node_modules
COPY --from=deps /app/shared /app/shared
# The OAuth client the server composes (P2.04c) and what it stands on: the identity domain, the atproto adapter,
# Postgres, sealing and net-guard, the session store sign-in writes to (P2.06), the audit writer the age gate
# calls (P2.12), the profile domain the profile page and save route call (P2.20s), the notifications domain the
# bell and its page call (P2.27), and the record validator.
# web_image_copies_every_workspace_the_server_reaches fails when one of them is missing.
COPY --from=deps /app/domains/content /app/domains/content
COPY --from=deps /app/domains/identity /app/domains/identity
COPY --from=deps /app/domains/notifications /app/domains/notifications
COPY --from=deps /app/domains/profile /app/domains/profile
COPY --from=deps /app/infrastructure/audit /app/infrastructure/audit
COPY --from=deps /app/infrastructure/email /app/infrastructure/email
COPY --from=deps /app/infrastructure/image /app/infrastructure/image
COPY --from=deps /app/infrastructure/net-guard /app/infrastructure/net-guard
COPY --from=deps /app/infrastructure/pds /app/infrastructure/pds
COPY --from=deps /app/infrastructure/postgres /app/infrastructure/postgres
COPY --from=deps /app/infrastructure/seal /app/infrastructure/seal
COPY --from=deps /app/infrastructure/session /app/infrastructure/session
COPY --from=deps /app/infrastructure/storage /app/infrastructure/storage
# The web process: its entry, its package manifest, the built server, and its sources from the build stage, without
# the test-only routes. server.ts imports its config and every route's policy.ts from src at start (body-cap.ts);
# SvelteKit's bundle in build/ holds the pages, the components from apps/web and the svelte runtime.
COPY --from=build /app/interfaces/web/package.json /app/interfaces/web/package.json
COPY --from=build /app/interfaces/web/server.ts /app/interfaces/web/server.ts
COPY --from=build /app/interfaces/web/src /app/interfaces/web/src
COPY --from=build /app/interfaces/web/build /app/interfaces/web/build
# Temporary (Alex, 2026-11-16, "yes zlib exception"; ZLIB_UPGRADE in images.test.ts, expires 2026-12-14): the
# base ships zlib1g 1:1.3.dfsg+really1.3.1-1+b1, and Debian fixed CVE-2026-76844 and CVE-2026-85091 in deb13u1, which
# no upstream index carries yet. Upgrade exactly that package to exactly that version while apt is still here.
RUN apt-get update && apt-get install -y --no-install-recommends --only-upgrade zlib1g=1:1.3.dfsg+really1.3.1-1+deb13u1 && rm -rf /var/lib/apt/lists/*
# Temporary (Alex, 2026-11-30, "Approve zlib and zstd to Dec 14"; ZSTD_UPGRADE in images.test.ts, expires 2026-12-14):
# the base ships zstd 1.5.7+dfsg-1, and Debian fixed CVE-2026-124851 in deb13u1, which no upstream index carries yet.
# Upgrade exactly libzstd1 to exactly that version while apt is still here.
RUN apt-get update && apt-get install -y --no-install-recommends --only-upgrade libzstd1=1.5.7+dfsg-1+deb13u1 && rm -rf /var/lib/apt/lists/*
# The server needs node only, so every package manager the base may ship leaves the runtime: the bundled npm (whose
# own dependencies Trivy flags) and any yarn, corepack or pnpm, then the OS's own apt, debconf, dpkg and libapt, each
# through its own removal verb and dpkg last, then dpkg's maintainer scripts. dpkg's database stays, without a script,
# so image scanners still see the OS packages (P1.29n; package-manager.image.test.ts proves it on disk). The build and
# deps stages keep npm. Last, every setuid and setgid file the Debian base ships goes too: the server runs as 65532 and
# needs none, so the node kind's privilege list is empty (P1.29p).
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack /opt/yarn-* \
  /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg \
  /usr/local/bin/pnpm /usr/local/bin/pnpx \
  && apt-get purge --allow-remove-essential -y apt \
  && dpkg --purge --force-remove-essential --force-depends debconf dpkg libapt-pkg7.0 \
  && rm -f /var/lib/dpkg/info/*.preinst /var/lib/dpkg/info/*.postinst /var/lib/dpkg/info/*.prerm \
    /var/lib/dpkg/info/*.postrm /var/lib/dpkg/info/*.config \
  && rm -f /usr/bin/chage /usr/bin/chfn /usr/bin/chsh /usr/bin/expiry /usr/bin/gpasswd /usr/bin/mount /usr/bin/newgrp \
    /usr/bin/passwd /usr/bin/su /usr/bin/umount /usr/sbin/unix_chkpwd
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=3 \
  CMD ["node", "-e", "fetch(`http://127.0.0.1:${process.env.LISTEN_PORT}/health`).then((r) => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
ENTRYPOINT ["node", "interfaces/web/server.ts"]
