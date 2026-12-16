# Sakuga 官网

独立静态产品官网，采用 **Cinematic Video Hero（电影视频首屏）** 风格。与 Flutter Web 客户端的 `web/` 目录分离，不需要 Node 或 Flutter 构建。

## 本地预览

在仓库根目录运行：

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory website
```

打开 http://127.0.0.1:8000 。

## 设计与性能约定

- **海报优先（LCP）**：首屏视频携带 `poster="assets/hero-poster.webp"` 与 `preload="none"`，通过 `IntersectionObserver` 在进入视口后再加载并静音循环播放（双格式 `hero-loop.webm` + `hero-loop.mp4`）。
- **渐进降级与无障碍**：尊重 `prefers-reduced-motion`、`Save-Data` 以及移动端节能策略（默认显示海报静帧），同时始终提供首屏背景影像的手动播放 / 暂停开关；关键信息全部位于文字层，文字与背景之间铺设可读性渐变暗罩。
- **暗场电影调色**：近黑底 `#05060A`、抬升面 `#141821`、暖纸白 `#F3EFE8`、唯一暖金强调 `#E4C063` 与钢蓝 `#9AA6B8`。

## 部署

官网地址：https://foliagesea.github.io/Sakuga/ 。GitHub Pages 使用 `.github/workflows/pages.yml` 发布静态资源，`master` 分支上的官网或部署流程变更会自动触发更新，也可手动运行 Website Pages 工作流。无需构建 Flutter。

也可将 `website/` 内容上传到其他静态网站托管服务，支持子路径部署。

首屏循环影像、画质对比与场景画廊均为原创概念示意，不代表实际超分着色器输出。平台下载链接统一指向 GitHub Releases，自托管链接指向项目文档。媒体服务器图标沿用应用资源，相关许可见仓库的 `THIRD_PARTY_NOTICES.md`。
