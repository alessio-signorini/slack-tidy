# syntax=docker/dockerfile:1
FROM ruby:3.4-slim AS build

ENV BUNDLE_WITHOUT="development:test" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_APP_CONFIG="/usr/local/bundle"

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential libsqlite3-dev ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs 4 \
    && find /usr/local/bundle -name "*.o" -delete \
    && rm -rf /usr/local/bundle/cache

FROM ruby:3.4-slim

# Pass a corporate CA certificate (PEM text) to bake it in:
#   docker build --build-arg CA_BUNDLE="$(cat corp-ca.crt)" .
ARG CA_BUNDLE=""

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libsqlite3-0 \
    && if [ -n "$CA_BUNDLE" ]; then \
         printf '%s\n' "$CA_BUNDLE" > /usr/local/share/ca-certificates/corp-ca.crt && update-ca-certificates; \
       fi \
    && rm -rf /var/lib/apt/lists/*

ENV BUNDLE_WITHOUT="development:test" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_APP_CONFIG="/usr/local/bundle" \
    BUNDLE_GEMFILE="/app/Gemfile" \
    SLACK_TIDY_DATA_DIR=/data \
    SLACK_TIDY_REPORTS_DIR=/data/reports \
    SLACK_TIDY_EXPORTS_DIR=/data/exports \
    HOME=/tmp

COPY --from=build /usr/local/bundle /usr/local/bundle

WORKDIR /app
COPY Gemfile Gemfile.lock ./
COPY exe ./exe
COPY lib ./lib

# Runs as a non-root user. The root filesystem can be read-only: the tool writes only to /data and /tmp.
RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin slacktidy \
    && mkdir -p /data \
    && chown 10001:10001 /data \
    && printf '#!/bin/sh\nexec bundle exec /app/exe/slack-tidy "$@"\n' > /usr/local/bin/slack-tidy \
    && chmod +x /usr/local/bin/slack-tidy

USER 10001
VOLUME /data
HEALTHCHECK NONE
ENTRYPOINT ["slack-tidy"]
CMD ["doctor"]
