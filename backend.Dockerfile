# syntax=docker/dockerfile:1

FROM dart:3.13.5-sdk AS build
WORKDIR /src
COPY packages/ packages/
WORKDIR /src/backend
COPY backend/pubspec.yaml backend/pubspec.lock ./
RUN --mount=type=cache,target=/root/.pub-cache dart pub get --enforce-lockfile
COPY backend/bin/ bin/
COPY backend/lib/ lib/
RUN --mount=type=cache,target=/root/.pub-cache \
    mkdir /out && dart compile exe bin/server.dart -o /out/sakuga-gateway

# Match the Dart SDK image's glibc generation.
FROM debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl libsqlite3-0 \
    && rm -rf /var/lib/apt/lists/* \
    && install -d -m 0700 -o 10001 -g 10001 /var/lib/sakuga
COPY --from=build /out/sakuga-gateway /usr/local/bin/sakuga-gateway
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/sakuga-gateway"]
