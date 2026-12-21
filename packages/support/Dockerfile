# Образ Telegram-бота поддержки Backpeer (docs/ops/support.md).
# Сборка из корня репозитория:
#
#   docker build -f packages/support/Dockerfile -t backpeer-support .
#
# Настройки и токены монтируются в /etc/backpeer-support; база — том
# /var/lib/backpeer-support. Наружу API не публикуется: панель ходит по
# приватной сети compose.

ARG DART_VERSION=3.14.4

FROM dart:${DART_VERSION} AS build
# Хук пакета sodium собирает libsodium из исходников.
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY pubspec.yaml pubspec.lock ./
COPY packages ./packages
# Приложению Flutter и замерам нужен Flutter SDK, службе поддержки — нет.
RUN sed -i '/apps\/app/d; /apps\/control/d; /prototypes\/bench/d' pubspec.yaml \
 && dart pub get
WORKDIR /src/packages/support
RUN dart build cli -t bin/support.dart -o /out/support

FROM debian:bookworm-slim
# TLS к api.telegram.org.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && groupadd --gid 10007 fs-support \
 && useradd --uid 10007 --gid 10007 --no-create-home \
      --shell /usr/sbin/nologin fs-support \
 && install -d -o fs-support -g fs-support -m 0700 /var/lib/backpeer-support \
 && install -d -o root -g fs-support -m 0750 /etc/backpeer-support
COPY --from=build /out/support/bundle /opt/backpeer-support
ENV PATH=/opt/backpeer-support/bin:$PATH
USER fs-support
VOLUME /var/lib/backpeer-support
EXPOSE 8093
HEALTHCHECK --interval=30s --timeout=10s --start-period=20s --retries=5 \
  CMD ["support", "health", "--config", "/etc/backpeer-support/support.yaml"]
CMD ["support", "serve", "--config", "/etc/backpeer-support/support.yaml"]
