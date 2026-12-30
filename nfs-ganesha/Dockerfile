# trixie-backports as it was at this date (snapshot.debian.org). It has since
# moved to Ganesha 15.13 and a libntirpc that 9.14 doesn't compile against. Only
# backports is held back: everything else, including Debian's security updates,
# comes from the live archive. Check backports for fixes before each release.
ARG BACKPORTS_SNAPSHOT=20261228T000000Z

# Ganesha comes from trixie-backports (9.x); trixie's own 6.5 returns
# "Remote I/O error" on the mount root after writes. Debian's 9.14 lacks
# upstream fixes from 9.15/9.16 and later, so this stage rebuilds Debian's own
# source package with them (patches/, one upstream commit each, named by its
# hash). Two fix bugs users hit: 6c076b4ea9 (it reads one byte past NFS
# owner/group strings, which breaks numeric group changes) and 4357cecdd6 (a
# listing that meets a file replaced outside Ganesha frees a cached directory
# chunk still in use, and crashes). 5ec52b7723 and 78fd44e022 (15.13) fix
# use-after-frees in NFSv4.1 SEQUENCE, which any host reaching port 2049 can
# send. fedb178a22 (15.12) stops READ replies being kept for replay after their
# buffer is freed (CVE-2026-123042). The rest harden request handling and fix
# leaks. Drop each one when moving to a Ganesha version that includes it.
# addon-*.patch are ours, not upstream's: addon-vfs-acl-enotsup lets FAT32 and
# NTFS drives be shared (without it every request on them fails: no ACL support).
FROM debian:trixie-20261218-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS ganesha
ARG GANESHA_VERSION=9.14-1~bpo13+1
ARG BACKPORTS_SNAPSHOT
RUN backports="[check-valid-until=no] http://snapshot.debian.org/archive/debian/${BACKPORTS_SNAPSHOT} trixie-backports main" \
    && printf '%s\n' "deb $backports" \
        'deb-src http://deb.debian.org/debian trixie main' \
        "deb-src $backports" \
        > /etc/apt/sources.list.d/backports.list \
    && apt-get update \
    && apt-get build-dep -y -t trixie-backports "nfs-ganesha=${GANESHA_VERSION}" \
    && apt-get install -y --no-install-recommends quilt
WORKDIR /build
RUN apt-get source "nfs-ganesha=${GANESHA_VERSION}" && mv nfs-ganesha-*/ src
COPY patches/ /build/src/debian/patches/addon/
WORKDIR /build/src
# apt-get source has already applied Debian's series, so quilt applies ours.
# The +addon1 version suffix marks the packages as rebuilt here.
# USE_NFSACL3=OFF leaves out the NFSv3 ACL service: this app is NFSv4 only, but
# Ganesha answers it even with NFSv3 off, to any host (CVE-2026-147502).
RUN for p in debian/patches/addon/*.patch; do echo "addon/${p##*/}" >> debian/patches/series; done \
    && QUILT_PATCHES=debian/patches quilt push -a \
    && sed -i 's/-DUSE_9P=ON/& -DUSE_NFSACL3=OFF/' debian/rules \
    && grep -q -e '-DUSE_NFSACL3=OFF' debian/rules \
    && sed -i '1s/(\([^)]*\))/(\1+addon1)/' debian/changelog \
    && if ! DEB_BUILD_OPTIONS="nocheck nodoc parallel=$(nproc)" \
            dpkg-buildpackage -B -uc -us > /build/build.log 2>&1; then \
        tail -50 /build/build.log; exit 1; \
    fi

# Debug symbols for the packages above, kept out of the app's image. The
# publish workflow exports them (scripts/export-dbgsym.sh) so a crash
# backtrace from the app log can be resolved to source lines.
FROM scratch AS dbgsym
COPY --from=ganesha /build/nfs-ganesha-dbgsym_*.deb /build/nfs-ganesha-vfs-dbgsym_*.deb /

FROM debian:trixie-20261218-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

ARG BACKPORTS_SNAPSHOT
# Install Ganesha (the packages built above; libntirpc from trixie-backports),
# utils, and dependencies. Everything else is trixie.
COPY --from=ganesha /build/nfs-ganesha_*.deb /build/nfs-ganesha-vfs_*.deb /tmp/debs/
RUN echo "deb [check-valid-until=no] http://snapshot.debian.org/archive/debian/${BACKPORTS_SNAPSHOT} trixie-backports main" \
        > /etc/apt/sources.list.d/backports.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends -t trixie-backports /tmp/debs/*.deb \
    && apt-get install -y --no-install-recommends \
        dbus \
        bash \
        jq \
        curl \
        iproute2 \
    && rm -rf /var/lib/apt/lists/* /tmp/debs

# The Supervisor (and HA's image builder) pass the app version; run.sh logs it.
ARG BUILD_VERSION=unknown
ENV ADDON_VERSION=${BUILD_VERSION}

# Create required directories
RUN mkdir -p /var/run/ganesha \
    && mkdir -p /var/run/dbus

# Copy the run script
COPY run.sh gen-config.sh migrate-options.sh healthcheck.sh /
RUN chmod a+x /run.sh /gen-config.sh /migrate-options.sh /healthcheck.sh

# With the Watchdog switch on, the Supervisor restarts the app when it turns
# unhealthy (NFS stops answering) or stops unexpectedly. The start period
# covers waiting for the network for authorized_ips "auto".
HEALTHCHECK --interval=30s --timeout=10s --start-period=90s --start-interval=5s --retries=3 \
    CMD ["/healthcheck.sh"]

# Run the script directly (We are not using S6 overlay in this base)
CMD [ "/run.sh" ]
