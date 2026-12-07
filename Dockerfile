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
RUN --mount=type=cache,target=/root/.pub-cache flutter pub get --enforce-lockfile
COPY assets/ assets/
COPY lib/ lib/
COPY web/ web/
COPY deploy/fetch-web-assets.sh deploy/
RUN --mount=type=cache,target=/root/.pub-cache \
    flutter build web --release --no-pub --no-web-resources-cdn --no-wasm-dry-run
RUN sh deploy/fetch-web-assets.sh build/web \
    && test -f build/web/main.dart.js \
    && test -f build/web/canvaskit/canvaskit.wasm \
    && test ! -e build/web/flutter_service_worker.js
COPY LICENSE THIRD_PARTY_NOTICES.md build/web/
RUN chmod -R u=rwX,go=rX build/web

FROM nginx:1.30-alpine AS web
COPY --chmod=0644 deploy/nginx.conf /etc/nginx/nginx.conf
COPY --chmod=0644 deploy/proxy.conf /etc/nginx/sakuga-proxy.conf
COPY --from=web-build /src/build/web/ /usr/share/nginx/html/
USER 101:101
EXPOSE 8080
# Bypass startup scripts that edit the image's configuration at runtime.
ENTRYPOINT ["nginx", "-g", "daemon off;"]
