#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$SCRIPT_DIR/compose.yaml"
CONTAINER_NAME="sakuga-openlist-test"
BASE_URL="http://127.0.0.1:15244"
ADMIN_USER="admin"
ADMIN_PASS="${OPENLIST_ADMIN_PASSWORD:-sakuga123}"

if [[ ! -d "$SCRIPT_DIR/media" ]] || [[ -z "$(ls -A "$SCRIPT_DIR/media" 2>/dev/null)" ]]; then
  bash "$SCRIPT_DIR/generate_fixtures.sh"
fi

echo "Starting OpenList container..."
mkdir -p "$SCRIPT_DIR/data"
OPENLIST_UID="$(id -u)" OPENLIST_GID="$(id -g)" docker compose -f "$COMPOSE_FILE" up -d --force-recreate

echo "Waiting for OpenList at $BASE_URL ..."
for _ in $(seq 1 40); do
  if curl -sf "$BASE_URL/api/public/settings" >/dev/null 2>&1; then
    break
  fi
  sleep 0.5
done
curl -sf "$BASE_URL/api/public/settings" >/dev/null

echo "Setting admin password..."
docker exec "$CONTAINER_NAME" ./openlist admin set "$ADMIN_PASS" >/dev/null

echo "Logging in as $ADMIN_USER..."
TOKEN="$(curl -sf -X POST "$BASE_URL/api/auth/login" \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"$ADMIN_USER\",\"password\":\"$ADMIN_PASS\"}" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d.get("code")==200, d; print(d["data"]["token"])')"

# 1. Mount /srv/media at /media (or / if no storage exists yet)
EXISTING_MOUNTS="$(curl -sf "$BASE_URL/api/admin/storage/list" \
  -H "Authorization: $TOKEN" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("\n".join(x["mount_path"] for x in (d.get("data",{}).get("content") or [])))')"

if ! grep -qx '/local' <<<"$EXISTING_MOUNTS"; then
  echo "Mounting /srv/media at /local (Local driver, web_proxy enabled)..."
  curl -sf -X POST "$BASE_URL/api/admin/storage/create" \
    -H "Authorization: $TOKEN" \
    -H 'Content-Type: application/json' \
    -d '{
      "mount_path": "/local",
      "order": 0,
      "driver": "Local",
      "cache_expiration": 30,
      "remark": "Sakuga test fixtures",
      "addition": "{\"root_folder_path\":\"/srv/media\",\"thumbnail\":false,\"thumb_cache_folder\":\"\",\"show_hidden\":false,\"mkdir_perm\":\"777\"}",
      "web_proxy": true,
      "webdav_policy": "native_proxy",
      "enable_sign": false
    }' | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d.get("code")==200, d'
else
  echo "Storage /local already mounted."
fi

# 2. Enable Guest user so anonymous mode works out of the box
GUEST_JSON="$(curl -sf "$BASE_URL/api/admin/user/list" \
  -H "Authorization: $TOKEN" \
  | python3 -c '
import json, sys
d = json.load(sys.stdin)
for u in (d.get("data", {}).get("content") or []):
    if u.get("username") == "guest" or u.get("id") == 2:
        u["disabled"] = False
        u["base_path"] = "/"
        print(json.dumps(u))
        break
')"
if [[ -n "$GUEST_JSON" ]]; then
  echo "Enabling guest user..."
  curl -sf -X POST "$BASE_URL/api/admin/user/update" \
    -H "Authorization: $TOKEN" \
    -H 'Content-Type: application/json' \
    -d "$GUEST_JSON" >/dev/null
fi

# 3. Enable database search index and trigger build
echo "Enabling search index and building..."
curl -sf -X POST "$BASE_URL/api/admin/setting/save" \
  -H "Authorization: $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '[{"key":"search_index","value":"database"}]' >/dev/null || true
curl -sf -X POST "$BASE_URL/api/admin/index/build" \
  -H "Authorization: $TOKEN" >/dev/null || true

# 4. Read permanent static API token
STATIC_TOKEN="$(curl -sf "$BASE_URL/api/admin/setting/get?key=token" \
  -H "Authorization: $TOKEN" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print((d.get("data") or {}).get("value",""))')"

echo ""
echo "=========================================================="
echo " OpenList / AList 测试容器已就绪"
echo "=========================================================="
echo " 地址 (Sakuga):  127.0.0.1:15244 (关闭安全连接 / HTTP)"
echo " 账号密码模式:   $ADMIN_USER / $ADMIN_PASS"
echo " 游客匿名模式:   用户名与密码均留空 (已启用 Guest)"
echo " 静态令牌模式:   $STATIC_TOKEN"
echo " 挂载目录:       /local -> ./media"
echo "=========================================================="
