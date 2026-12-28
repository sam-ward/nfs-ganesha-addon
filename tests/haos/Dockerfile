# HAOS test VM tools: QEMU/KVM with UEFI firmware, plus what haos-vm.sh uses
# to drive Home Assistant's API. Runs in a container, so the host only needs
# Docker and /dev/kvm.
FROM debian:trixie-20261218-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        jq \
        ovmf \
        python3 \
        qemu-system-x86 \
        qemu-utils \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*
