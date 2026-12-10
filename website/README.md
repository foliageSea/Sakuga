# Sakuga 官网

独立静态产品官网，采用 Launch Keynote 风格。与 Flutter Web 客户端的 `web/` 目录分离，不需要 Node 或 Flutter 构建。

## 本地预览

在仓库根目录运行：

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory website
```

打开 http://127.0.0.1:8000 。也可以直接在浏览器打开 `index.html`。

## 部署

官网地址：https://foliagesea.github.io/Sakuga/ 。GitHub Pages 使用 `.github/workflows/pages.yml` 发布静态资源，`master` 分支上的官网或部署流程变更会自动触发更新，也可手动运行 Website Pages 工作流。无需构建 Flutter。

也可将 `website/` 内容上传到其他静态网站托管服务，支持子路径部署。

播放器和画质对比均为概念示意，场景使用原创 SVG；不代表实际 Anime4K 输出。平台下载链接统一指向 GitHub Releases，自托管链接指向项目文档。媒体服务器图标沿用应用资源，相关许可见仓库的 THIRD_PARTY_NOTICES.md。
