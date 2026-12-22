# WebDAV 测试服务器（Docker）

基于官方 `httpd:2.4-alpine`（Apache `mod_dav`）的只读本地测试容器，默认挂载 `./media`（由 `generate_fixtures.sh` 生成，覆盖无 NFO 番剧/电影刮削、多季目录回溯、本地 NFO 优先级、负缓存测试及外挂字幕），同时提供 **Basic**、**Digest** 和 **匿名** 三个端点。

## 生成测试素材并启动

```sh
# 1. 生成测试素材到 tool/webdav-test/media（优先硬链接已有测试视频，零额外磁盘占用）
bash tool/webdav-test/generate_fixtures.sh

# 2. 启动（默认挂载 ./media）
docker compose -f tool/webdav-test/compose.yaml up -d --force-recreate

# 如需改回挂载 Emby 测试目录或自定义目录
WEBDAV_MEDIA_DIR=../emby-test/media docker compose -f tool/webdav-test/compose.yaml up -d --force-recreate

# 停止并移除容器
docker compose -f tool/webdav-test/compose.yaml down
```

### 内置测试素材目录说明

- `Anime/`：无 NFO / 无封面，含字幕组命名（`葬送的芙莉莲 (2023)`、`孤独摇滚！ (2022)`）及多季数字集号目录（`進撃の巨人/Season 1/01.mkv`），用于验证 **Bangumi 开箱即用刮削 + TMDB 背景图补全 + 分集标题匹配**。
- `Movies/`：无 NFO 电影（`Dune.Part.Two.2024...`、`君の名は。 (2016)`、`Interstellar (2014)`），用于验证 **TMDB 影视路由 + 手动修正匹配**。
- `WithNFO/`：含本地 `tvshow.nfo` 与 `poster.png`，用于验证优先级（本地 NFO > 自动刮削，手动修正 > 本地 NFO）。
- `Misc/`：无法匹配的杂项目录（`2026_Family_Trip_Clip_9999`），用于验证 **负缓存（7 天 TTL）**。

## 连接信息

| 模式 | 服务器地址（Sakuga 中填入） | 用户名 | 密码 |
| --- | --- | --- | --- |
| Basic 认证 | `127.0.0.1:18080/dav` | `sakuga` | `sakuga123` |
| Digest 认证 | `127.0.0.1:18080/dav-digest` | `sakuga` | `sakuga123` |
| 匿名访问 | `127.0.0.1:18080/dav-anon` | *(留空)* | *(留空)* |

> 协议为 HTTP，在 Sakuga 添加服务器时请保持「安全连接」关闭（或直接填写 `http://127.0.0.1:18080/dav`）。

## 命令行快速验证

```sh
# Basic PROPFIND
curl -i -u sakuga:sakuga123 -X PROPFIND -H "Depth: 1" http://127.0.0.1:18080/dav/

# Digest PROPFIND
curl -i --digest -u sakuga:sakuga123 -X PROPFIND -H "Depth: 1" http://127.0.0.1:18080/dav-digest/

# 匿名 PROPFIND
curl -i -X PROPFIND -H "Depth: 1" http://127.0.0.1:18080/dav-anon/
```
