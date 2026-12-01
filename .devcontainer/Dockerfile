FROM mcr.microsoft.com/devcontainers/ruby:3.4

# Proxy args are predefined build args; pass them with --build-arg (see devcontainer.json).
ARG HTTP_PROXY
ARG HTTPS_PROXY
ARG NO_PROXY
ARG http_proxy
ARG https_proxy
ARG no_proxy

# Optional corporate CA certificates (any *.crt in .devcontainer/certs/).
COPY certs/ /tmp/certs/
RUN set -e; \
    if ls /tmp/certs/*.crt >/dev/null 2>&1; then \
      cp /tmp/certs/*.crt /usr/local/share/ca-certificates/; \
    fi; \
    rm -rf /tmp/certs

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       build-essential \
       ca-certificates \
       curl \
       git \
       libsqlite3-dev \
       sqlite3 \
    && update-ca-certificates \
    && rm -rf /var/lib/apt/lists/*
