FROM docker:29.10.2-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439 AS docker-cli
FROM docker:29.10.2-dind@sha256:2e5afaf0dca61bfd7da2939d4d446772b9fdcd2f9da0d18a4613d4a454dfb30c AS docker-daemon
FROM ghcr.io/jqlang/jq:1.8.2@sha256:b9c68867e5766576263a222e91db3de422d802069c7af70440e667a95344e486 AS jq
FROM node:26.15.1-trixie-slim@sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e AS node
FROM debian:13-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS contracts

COPY --from=docker-cli /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
RUN sed -i 's|http://deb.debian.org|https://deb.debian.org|g' /etc/apt/sources.list.d/debian.sources \
    && apt-get -o Acquire::Retries=3 -o Acquire::https::CAInfo=/etc/ssl/certs/ca-certificates.crt update \
    && DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 -o Acquire::https::CAInfo=/etc/ssl/certs/ca-certificates.crt install -y --no-install-recommends \
    age bash caddy ca-certificates coreutils cron curl diffutils findutils gawk git grep gzip iproute2 iptables \
    fail2ban gcc jq libc6-dev nftables nginx openssl procps python3 python-is-python3 \
    python3-h2 python3-jsonschema python3-yaml sed shellcheck tar tcpdump tshark \
    unzip util-linux wget wireguard-tools xz-utils \
    && rm -rf /var/lib/apt/lists/*
COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker-cli /usr/local/libexec/docker/cli-plugins/ /usr/local/libexec/docker/cli-plugins/
COPY --from=jq /jq /usr/local/bin/jq
COPY --from=node /usr/local/ /usr/local/
COPY --chmod=0755 entrypoint.sh /usr/local/bin/padm-regression

WORKDIR /work
ENV HOME=/tmp/padm-regression-home TMPDIR=/tmp/padm-regression-tmp
ENTRYPOINT ["bash", "/usr/local/bin/padm-regression"]
CMD ["fast"]

FROM contracts AS full
# 官方 DinD 使用 dockerd 内嵌的 containerd。
COPY --from=docker-daemon /usr/local/bin/dockerd /usr/local/bin/containerd-shim-runc-v2 /usr/local/bin/ctr /usr/local/bin/runc /usr/local/bin/docker-init /usr/local/bin/docker-proxy /usr/local/bin/
RUN npm install --global --no-audit --no-fund wrangler@4.177.0
RUN npm cache add --cache /opt/padm-npm-cache qr-image@3.2.0 jsqr@1.4.0 pngjs@7.0.0
ENV NPM_CONFIG_CACHE=/opt/padm-npm-cache
