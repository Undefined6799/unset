# The Postgres image (P1.29d): the official image (deployment/images/bases.lock.json), pulled from our GHCR mirror by
# its digest (P2.26b), one stage, run as its own postgres user (999:999, which already owns its data directories)
# with the official docker-entrypoint.sh unchanged.
# gosu exists only to drop root, so a server that never starts as root has no use for it; and if anything ever starts
# this image as root, the entrypoint's gosu call fails instead of running Postgres as root
# (docker-library/postgres 18/trixie/docker-entrypoint.sh, `exec gosu postgres`). The package managers go as in
# node-app.Dockerfile, apt, debconf, dpkg and libapt each through its own removal verb and dpkg last, then dpkg's
# maintainer scripts, keeping dpkg's database so scanners still see the OS packages; last, the eleven setuid and
# setgid files the Debian base ships, so the postgres kind's privilege list is empty (P1.29p).
# P1.11k: the base's ssl-cert package generates a "snakeoil" key pair at upstream build time, so every copy of the
# official image carries the same private key. Nothing here uses it (no server config in this repository sets `ssl`),
# so the pair goes, and the subject-hash link to the certificate with it; bases.lock.json lists the two files as
# stripped, and the mirror scan skips them (the link is not a secret, so it is not listed).

FROM ghcr.io/undefined6799/mirror/postgres@sha256:74935e72241653ca55e0414067e6d8763aceb8a810eb51b452253ec3dcfc4336
LABEL org.opencontainers.image.source="https://github.com/Undefined6799/unset"
LABEL org.opencontainers.image.licenses="AGPL-3.0-only AND PostgreSQL"
# Temporary (Alex, 2026-11-16, "yes zlib exception"; ZLIB_UPGRADE in images.test.ts, expires 2026-12-14): the
# base ships zlib1g 1:1.3.dfsg+really1.3.1-1+b1, and Debian fixed CVE-2026-76844 and CVE-2026-85091 in deb13u1, which
# no upstream index carries yet. Upgrade exactly that package to exactly that version while apt is still here.
RUN apt-get update && apt-get install -y --no-install-recommends --only-upgrade zlib1g=1:1.3.dfsg+really1.3.1-1+deb13u1 && rm -rf /var/lib/apt/lists/*
# Temporary (Alex, 2026-11-30, "Approve zlib and zstd to Dec 14"; ZSTD_UPGRADE in images.test.ts, expires 2026-12-14):
# the base ships zstd 1.5.7+dfsg-1, and Debian fixed CVE-2026-124851 in deb13u1, which no upstream index carries yet.
# Upgrade exactly libzstd1 and zstd to exactly that version while apt is still here.
RUN apt-get update && apt-get install -y --no-install-recommends --only-upgrade libzstd1=1.5.7+dfsg-1+deb13u1 zstd=1.5.7+dfsg-1+deb13u1 && rm -rf /var/lib/apt/lists/*
# Temporary (Alex, 2026-11-23 02:10Z, "Upgrade the four packages"; KRB5_UPGRADE in images.test.ts, expires
# 2026-12-07): the base ships krb5 1.21.3-5+deb13u1, whose client libraries carry 14 HIGH CVEs (CVE-2026-71199,
# CVE-2026-71200 and others; Trivy 0.76.1 on 2026-11-23) that Debian fixed in 1.21.3-5+deb13u2. No upstream
# postgres:18-trixie index ships it yet (the newest, pushed 2026-11-20, still has deb13u1). Upgrade exactly these
# four packages to exactly that version while apt is still here; remove this once the locked base ships deb13u2.
RUN apt-get update && apt-get install -y --no-install-recommends --only-upgrade libkrb5-3=1.21.3-5+deb13u2 libgssapi-krb5-2=1.21.3-5+deb13u2 libk5crypto3=1.21.3-5+deb13u2 libkrb5support0=1.21.3-5+deb13u2 && rm -rf /var/lib/apt/lists/*
RUN rm -rf /usr/local/bin/gosu /etc/ssl/private/ssl-cert-snakeoil.key /etc/ssl/certs/ssl-cert-snakeoil.pem \
    /etc/ssl/certs/ce275665.0 \
  && apt-get purge --allow-remove-essential -y apt \
  && dpkg --purge --force-remove-essential --force-depends debconf dpkg libapt-pkg7.0 \
  && rm -f /var/lib/dpkg/info/*.preinst /var/lib/dpkg/info/*.postinst /var/lib/dpkg/info/*.prerm \
    /var/lib/dpkg/info/*.postrm /var/lib/dpkg/info/*.config \
  && rm -f /usr/bin/chage /usr/bin/chfn /usr/bin/chsh /usr/bin/expiry /usr/bin/gpasswd /usr/bin/mount /usr/bin/newgrp \
    /usr/bin/passwd /usr/bin/su /usr/bin/umount /usr/sbin/unix_chkpwd
# Client authentication from our file alone (P1.11y; deployment/postgres/pg_hba.conf): the superuser by peer on the
# socket, every other role by SCRAM over TCP, no trust line. The official entrypoint passes the CMD's arguments to
# initdb's temporary server and to the real one (docker-entrypoint.sh in this base, `docker_temp_server_start "$@"` at
# line 360 and `exec "$@"`), so a new data directory and one initialised before both read it.
# P1.11z: the publish builder (pinned BuildKit v0.34.0 on a docker-container builder, publish-images.yml) gives the
# folder COPY creates the --chmod mode too, so 0444 left /etc/unset without its x bit and 999 could not open the file
# (staging, 2026-10-23); image-tests' own builder did not. 0555 is read-only for everyone on both builders, and the
# folder stays traversable. A final-stage RUN mkdir or chmod is refused by images.test.ts, so the mode is set here.
COPY --chmod=0555 deployment/postgres/pg_hba.conf /etc/unset/pg_hba.conf
USER 999:999
CMD ["postgres", "-c", "hba_file=/etc/unset/pg_hba.conf"]
# Ready once the server accepts connections on its own socket (P1.29; Compose's `depends_on: service_healthy` waits on
# it). Exec form, with the timings the other images use; pg_isready ships in the base (PostgreSQL 18 docs, pg_isready).
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=3 \
  CMD ["pg_isready", "-h", "/var/run/postgresql"]
