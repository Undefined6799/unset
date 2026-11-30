# The migrate image (P1.29k; architecture record 2026-10-07-p129-migrate-image-and-run-only-images, point 1): the
# one-shot Compose `migrate` service, `node infrastructure/postgres/migrate-cli.ts`, holding the migrator credentials
# only. Two stages on the locked Node base (deployment/images/bases.lock.json), the same digest and GHCR mirror as the
# web image (P2.26b): install production dependencies, then copy only what the CLI loads into a runtime stage that
# runs as 65532. Node runs the TypeScript sources directly, so there is no build stage. The stages install no OS
# packages.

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
# config.ts checks PG_HOST through net-guard's address classes (its `classifyAddress`), so net-guard ships too.
COPY --from=deps /app/infrastructure/net-guard /app/infrastructure/net-guard
COPY --from=deps /app/infrastructure/postgres /app/infrastructure/postgres
# Temporary (Alex, 2026-11-16, "yes zlib exception"; ZLIB_UPGRADE in images.test.ts, expires 2026-12-14): the
# base ships zlib1g 1:1.3.dfsg+really1.3.1-1+b1, and Debian fixed CVE-2026-76844 and CVE-2026-85091 in deb13u1, which
# no upstream index carries yet. Upgrade exactly that package to exactly that version while apt is still here.
RUN apt-get update && apt-get install -y --no-install-recommends --only-upgrade zlib1g=1:1.3.dfsg+really1.3.1-1+deb13u1 && rm -rf /var/lib/apt/lists/*
# Temporary (Alex, 2026-11-30, "Approve zlib and zstd to Dec 14"; ZSTD_UPGRADE in images.test.ts, expires 2026-12-14):
# the base ships zstd 1.5.7+dfsg-1, and Debian fixed CVE-2026-124851 in deb13u1, which no upstream index carries yet.
# Upgrade exactly libzstd1 to exactly that version while apt is still here.
RUN apt-get update && apt-get install -y --no-install-recommends --only-upgrade libzstd1=1.5.7+dfsg-1+deb13u1 && rm -rf /var/lib/apt/lists/*
# The CLI needs node only, so every package manager the base may ship leaves the runtime, apt and dpkg included, and
# dpkg's maintainer scripts with them, then the base's setuid and setgid files, as in node-app.Dockerfile.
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
ENTRYPOINT ["node", "infrastructure/postgres/migrate-cli.ts"]
