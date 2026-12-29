# Test toolbox: every tool `make lint|unit|functional` needs, so the host only
# needs Docker and make. CI uses the same image.
FROM hadolint/hadolint:v2.17.0-debian@sha256:60a367c4f6679361127a2ab02bf783bbcea8f08bc6abc244416824423861c92b AS hadolint
FROM docker:29-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439 AS docker-cli

FROM debian:trixie-20261218-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

# nfs-common: mount.nfs4 for the functional tests (run in a privileged container).
# python3 comes with yamllint and is used to hold port 2049 in one test.
# apparmor: apparmor_parser loads the add-on's custom profile for the tests.
# iproute2: gen-config.sh validates IPv6 entries with ip.
# e2fsprogs, dosfstools, ntfs-3g: ext4, FAT32 and NTFS images for the
# drive-inside-a-shared-folder tests.
RUN apt-get update && apt-get install -y --no-install-recommends \
        apparmor \
        bats \
        bats-assert \
        bats-support \
        dosfstools \
        e2fsprogs \
        iproute2 \
        jq \
        make \
        ntfs-3g \
        nfs-common \
        shellcheck \
        yamllint \
    && rm -rf /var/lib/apt/lists/*

COPY --from=hadolint /bin/hadolint /usr/local/bin/hadolint
COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker

# Where bats_load_library finds bats-support / bats-assert.
ENV BATS_LIB_PATH=/usr/lib/bats \
    IN_TOOLBOX=1
