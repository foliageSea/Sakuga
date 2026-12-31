# syntax=docker/dockerfile:1

# The build platform's SDK compiles architecture-independent JavaScript.
FROM --platform=$BUILDPLATFORM debian:bookworm-slim AS flutter
ENV CI=true \
    FLUTTER_SUPPRESS_ANALYTICS=true \
    PATH=/opt/flutter/bin:$PATH
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils python3 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY .fvmrc ./
RUN version="$(python3 -c 'import json; print(json.load(open(".fvmrc"))["flutter"])')" \
    && git clone --depth 1 --branch "$version" https://github.com/flutter/flutter.git /opt/flutter \
    && test "$(git -C /opt/flutter describe --exact-match --tags)" = "$version" \
    && flutter precache --web

FROM flutter AS web-build
COPY pubspec.yaml pubspec.lock l10n.yaml ./
COPY packages/ packages/
COPY lib/l10n/ lib/l10n/
# Keep the pub cache in the intermediate layer so metadata and dependencies
# are restored together on cached builds, including CI's fresh builders.
RUN flutter pub get --enforce-lockfile
COPY assets/ assets/
COPY lib/ lib/
COPY web/ web/
RUN flutter build web --release --no-pub --no-web-resources-cdn --no-wasm-dry-run
COPY deploy/fetch-web-assets.sh deploy/
RUN sh deploy/fetch-web-assets.sh build/web \
    && test -s build/web/index.html \
    && test -s build/web/flutter_bootstrap.js \
    && test -s build/web/main.dart.js \
    && test -s build/web/canvaskit/canvaskit.wasm \
    && test -s build/web/vendor/hls.js/1.7.4/hls.min.js \
    && test -s build/web/vendor/anime4k-webgpu/1.0.0/index.js \
    && test -s build/web/vendor/jassub/1.8.8/jassub.umd.js \
    && test -s build/web/vendor/jassub/1.8.8/jassub-worker.js \
    && test -s build/web/vendor/jassub/1.8.8/jassub-worker.wasm \
    && test -s build/web/vendor/jassub/1.8.8/jassub-worker-modern.wasm \
    && test -s build/web/sakuga_upscaler.js \
    && test -s build/web/sakuga_ass_renderer.js \
    && test -s build/web/vendor/flutter-fonts/roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2 \
    && test ! -e build/web/flutter_service_worker.js
COPY LICENSE THIRD_PARTY_NOTICES.md build/web/
RUN chmod -R u=rwX,go=rX build/web

# Compile the native Dart executable for each target architecture.
FROM dart:3.13.5-sdk AS backend-build
WORKDIR /src
COPY packages/ packages/
WORKDIR /src/backend
COPY backend/pubspec.yaml backend/pubspec.lock ./
RUN dart pub get --enforce-lockfile
COPY backend/bin/ bin/
COPY backend/lib/ lib/
RUN mkdir /out && dart compile exe bin/server.dart -o /out/sakuga-gateway

# Match the Dart SDK image's glibc generation. The gateway serves both web
# assets and the API; only the Dart executable is used at runtime.
FROM debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libsqlite3-0 ffmpeg \
    && rm -rf /var/lib/apt/lists/* \
    && install -d -m 0700 -o 10001 -g 10001 /var/lib/sakuga
COPY --from=backend-build --chmod=0555 /out/sakuga-gateway /usr/local/bin/sakuga-gateway
COPY --from=web-build /src/build/web/ /opt/sakuga/web/
ENV SAKUGA_WEB_ROOT=/opt/sakuga/web
USER 10001:10001
EXPOSE 8080
HEALTHCHECK --interval=5s --timeout=3s --retries=10 CMD ["/usr/local/bin/sakuga-gateway", "--healthcheck"]
ENTRYPOINT ["/usr/local/bin/sakuga-gateway"]
