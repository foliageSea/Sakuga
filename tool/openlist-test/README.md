# OpenList / AList 测试服务器（Docker）

基于官方 `openlistteam/openlist:latest` 的本地测试容器，自动挂载测试素材（覆盖无 NFO 番剧/电影刮削、多季目录回溯、本地 NFO 优先级、负缓存测试及 `.srt`/`.vtt` 外挂字幕），并一键配置 **账号密码**、**游客匿名**、**静态令牌（Token）** 三种认证模式以及服务端搜索索引。

## 一键生成素材并初始化

```sh
# 1. 生成素材、启动容器、设置密码、挂载 /local、开启游客并构建搜索索引
bash tool/openlist-test/setup.sh

# 仅重新生成测试素材（优先硬链接 emby-test 已有测试视频，零额外磁盘占用）
bash tool/openlist-test/generate_fixtures.sh

# 停止并移除容器（保留 ./data）
docker compose -f tool/openlist-test/compose.yaml down

# 彻底重置（停止容器并清空 ./data）
docker compose -f tool/openlist-test/compose.yaml down && rm -rf tool/openlist-test/data
```

### 内置测试素材目录说明（挂载于 `/local`）

- `/local/Anime/`：无 NFO / 无封面，含字幕组命名（`葬送的芙莉莲 (2023)` 附 `.zh.srt` 与 `.en.vtt` 双字幕、`孤独摇滚！ (2022)`）及多季数字集号目录（`進撃の巨人/Season 1/01.mkv`），用于验证 **Bangumi 开箱即用刮削 + TMDB 背景图补全 + 分集标题匹配 + 原生/Web 外挂字幕**。
- `/local/Movies/`：无 NFO 电影（`Dune.Part.Two.2024...`、`君の名は。 (2016)`、`Interstellar (2014)`），用于验证 **TMDB 影视路由 + 手动修正匹配**。
- `/local/WithNFO/`：含本地 `tvshow.nfo` 与 `poster.png`，用于验证优先级（本地 NFO > 自动刮削，手动修正 > 本地 NFO）。
- `/local/Misc/`：无法匹配的杂项目录（`2026_Family_Trip_Clip_9999`），用于验证 **负缓存（7 天 TTL）**。

## 连接信息

| 模式 | 服务器地址（Sakuga 中填入） | 认证方式 | 凭据 |
| --- | --- | --- | --- |
| 账号密码 | `127.0.0.1:15244` | 账号与密码 | `admin` / `sakuga123` |
| 游客匿名 | `127.0.0.1:15244` | 账号与密码 | 用户名与密码均留空 |
| 静态令牌 | `127.0.0.1:15244` | 静态令牌（Token） | 运行 `setup.sh` 末尾输出的永久 Token |

> 协议为 HTTP，在 Sakuga 原生端添加服务器时请保持「安全连接」关闭（或直接填写 `http://127.0.0.1:15244`）。Web 版测试请将 `http://127.0.0.1:15244` 加入网关允许来源。

## 命令行快速验证

```sh
# 1. 游客身份检查
curl -s http://127.0.0.1:15244/api/me

# 2. 账号登录获取 JWT
TOKEN=$(curl -s -X POST http://127.0.0.1:15244/api/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"sakuga123"}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"]["token"])')

# 3. 列出 /local 目录
curl -s -X POST http://127.0.0.1:15244/api/fs/list \
  -H "Authorization: $TOKEN" -H 'Content-Type: application/json' \
  -d '{"path":"/local","page":1,"per_page":0}'

# 4. 服务端原生搜索
curl -s -X POST http://127.0.0.1:15244/api/fs/search \
  -H "Authorization: $TOKEN" -H 'Content-Type: application/json' \
  -d '{"parent":"/","keywords":"芙莉莲","scope":0,"page":1,"per_page":20}'
```
