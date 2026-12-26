# syntax=docker/dockerfile:1

ARG PI_ROAM_CHANNEL=stable
ARG PI_ROAM_BUILD=""
ARG PI_ROAM_ALL_PI_ENV=false

FROM debian:bookworm-slim AS downloader

ARG TARGETARCH
ARG PI_ROAM_CHANNEL
ARG PI_ROAM_BUILD
ARG PI_ROAM_ALL_PI_ENV

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        jq \
        tar \
        gzip \
    && rm -rf /var/lib/apt/lists/*

COPY scripts/install-pi-roam.sh /tmp/install-pi-roam.sh
RUN chmod +x /tmp/install-pi-roam.sh \
    && /tmp/install-pi-roam.sh \
        "${PI_ROAM_CHANNEL}" \
        "${TARGETARCH}" \
        "/opt/pi-roam" \
        "${PI_ROAM_BUILD}" \
        "${PI_ROAM_ALL_PI_ENV}" \
    && rm /tmp/install-pi-roam.sh

FROM debian:bookworm-slim

LABEL org.opencontainers.image.title="Pi Roam" \
      org.opencontainers.image.description="Container image for Earendil Pi Roam server" \
      org.opencontainers.image.source="https://github.com/javierarrieta/pi-roam-image" \
      org.opencontainers.image.documentation="https://docs.earendil.com/pi/latest/roam"

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        openssh-client \
        procps \
        tini \
    && rm -rf /var/lib/apt/lists/*

ARG PI_UID=1000
ARG PI_GID=1000

RUN groupadd --gid "${PI_GID}" pi \
    && useradd --uid "${PI_UID}" --gid "${PI_GID}" --create-home --home-dir /home/pi --shell /bin/bash pi

COPY --from=downloader /opt/pi-roam /opt/pi-roam
RUN ln -s /opt/pi-roam/current/bin/pi-roam /usr/local/bin/pi-roam

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# Pre-create private XDG directories under /data and a default /workspace directory
# so new named volumes inherit ownership and 0700 permissions expected by Pi Roam.
RUN install -d -o pi -g pi -m 0700 \
        /data \
        /data/config \
        /data/config/pi \
        /data/config/pi/plugins \
        /data/config/pi/server \
        /data/config/pi/server/default \
        /data/config/pi/server/default/plugins \
        /data/share \
        /data/share/pi \
        /data/share/pi/pis \
        /data/share/pi/pis/default \
        /data/state \
        /data/state/pi \
        /data/state/pi/pis \
        /data/state/pi/pis/default \
        /data/cache \
        /data/cache/pi \
        /data/cache/pi/pis \
        /data/cache/pi/pis/default \
    && install -d -o pi -g pi -m 0755 /workspace

ENV HOME=/home/pi \
    XDG_CONFIG_HOME=/data/config \
    XDG_DATA_HOME=/data/share \
    XDG_STATE_HOME=/data/state \
    XDG_CACHE_HOME=/data/cache \
    PI_ROAM_PI=default \
    PI_ROAM_HOST=0.0.0.0 \
    PI_ROAM_PORT=8799

USER pi
WORKDIR /workspace

VOLUME ["/data"]
EXPOSE 8799

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD curl -fsS -H "Host: 127.0.0.1:${PI_ROAM_PORT}" "http://127.0.0.1:${PI_ROAM_PORT}/" >/dev/null || exit 1

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/docker-entrypoint.sh"]
CMD ["server"]
