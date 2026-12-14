#!/bin/sh
# Stage the small, pinned browser runtime dependencies into build/web.
set -eu
output="${1:?Usage: sh deploy/fetch-web-assets.sh BUILD_OUTPUT}"
test -f "$output/main.dart.js"
# Flutter 3.47.6 emits a legacy service-worker cleanup stub even for JS builds.
rm -f -- "$output/flutter_service_worker.js" "$output/.last_build_id"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT HUP INT TERM

hls_version=1.7.4
hls="$output/vendor/hls.js/$hls_version"
anime4k_version=1.0.0
anime4k="$output/vendor/anime4k-webgpu/$anime4k_version"
font_root="$output/vendor/flutter-fonts"
font="$font_root/roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2"
mkdir -p "$hls" "$anime4k" "$(dirname "$font")"
curl -fLsS --retry 3 "https://registry.npmjs.org/hls.js/-/hls.js-$hls_version.tgz" -o "$work/hls.js.tgz"
printf '%s  %s\n' dc697119d3ef4f6607bd060eb7ec8ecd3fc3122a2bfea255348ca51c0efb9207a805375042a8bbd06c1e7cd11498741e346ca30bc53adbe6ebbaa5bf4e99beb6 "$work/hls.js.tgz" | sha512sum -c - > /dev/null
tar -xOzf "$work/hls.js.tgz" package/dist/hls.min.js > "$hls/hls.min.js"
tar -xOzf "$work/hls.js.tgz" package/LICENSE > "$hls/LICENSE"

curl -fLsS --retry 3 "https://registry.npmjs.org/anime4k-webgpu/-/anime4k-webgpu-$anime4k_version.tgz" -o "$work/anime4k-webgpu.tgz"
printf '%s  %s\n' b32659c8344762e9059c32f17444b802e307ccac3196ee4ba39db284411cd61c0a426bf36bc0c60badbf5433ebad63aee0a02b5398e1ff4c852500707ad1aec6 "$work/anime4k-webgpu.tgz" | sha512sum -c - > /dev/null
tar -xOzf "$work/anime4k-webgpu.tgz" package/lib/index.js > "$anime4k/index.js"
tar -xOzf "$work/anime4k-webgpu.tgz" package/LICENSE.md > "$anime4k/LICENSE.md"

# CanvasKit requires this default fallback even though MiSans covers the UI.
curl -fLsS --retry 3 https://fonts.gstatic.com/s/roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2 -o "$work/Roboto.woff2"
printf '%s  %s\n' 35b02ca266b79eb4996590f15817425a1ce9ebf48f84471843233ff614656bf2 "$work/Roboto.woff2" | sha256sum -c - > /dev/null
cp "$work/Roboto.woff2" "$font"
curl -fLsS --retry 3 https://raw.githubusercontent.com/googlefonts/roboto/38062f4b4a0be4346d07a928408da21602545e9e/LICENSE -o "$font_root/Roboto-LICENSE"
