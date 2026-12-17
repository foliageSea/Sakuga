# WebDAV 测试服务器（Docker）

基于官方 `httpd:2.4-alpine`（Apache `mod_dav`）的只读本地测试容器，默认挂载 `../emby-test/media`（包含电影、剧集、`movie.nfo` / `tvshow.nfo` / 分集 `.nfo`、封面图与中英外挂字幕），同时提供 **Basic**、**Digest** 和 **匿名** 三个端点。

## 启动与停止

```sh
# 启动（默认挂载 ../emby-test/media）
docker compose -f tool/webdav-test/compose.yaml up -d

# 如需挂载自定义媒体目录
WEBDAV_MEDIA_DIR=/path/to/your/media docker compose -f tool/webdav-test/compose.yaml up -d

# 停止并移除容器
docker compose -f tool/webdav-test/compose.yaml down
```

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
