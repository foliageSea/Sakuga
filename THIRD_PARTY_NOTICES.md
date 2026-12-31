# 第三方许可与署名

Sakuga 原创代码采用 [Apache License 2.0](LICENSE)。第三方代码、依赖、字体、着色器、图标及其他素材不因此改用 Apache-2.0；它们继续适用各自的许可和使用条款。

## 代码与资源

| 组件 | 许可、署名与来源 |
| --- | --- |
| Anime4K GLSL 着色器 | MIT，Copyright © 2019 bloc97。见[随附的许可全文](assets/shaders/LICENSE)与各着色器文件中的声明。 |
| ArtCNN GLSL 着色器 | MIT，Copyright © 2024 Joao Chrisostomo, Kacper Michajłow。来源 [Artoriuz/ArtCNN](https://github.com/Artoriuz/ArtCNN)，见[随附的许可全文](assets/shaders/LICENSE-ArtCNN)与各着色器文件中的声明。 |
| FSRCNNX GLSL 着色器 | LGPL-3.0-or-later，Copyright © 2017-2021 igv。来源 [igv/FSRCNN-TensorFlow v1.1](https://github.com/igv/FSRCNN-TensorFlow/releases/tag/1.1)，各着色器文件顶部保留原始许可声明。 |
| MiSans Regular | 小米科技有限责任公司。见[小米 MiSans 官方下载页及字体许可](https://hyperos.mi.com/font/download)。本仓库包含字体文件，应用也会将其打包；公开仓库前须核对当前字体文件的来源、许可版本、原文件再分发和应用嵌入条件。免费使用不等于已确认这两种再分发权利。 |
| media_kit / media_kit_video | MIT。当前锁定 [Predidit/media-kit 的提交 83b7ca6](https://github.com/Predidit/media-kit/tree/83b7ca63772856e1ea0158916177e136f7b7b0be)，见其[许可证](https://github.com/Predidit/media-kit/blob/83b7ca63772856e1ea0158916177e136f7b7b0be/LICENSE)。Dart 包的 MIT 许可不覆盖构建时下载的原生库。 |
| Flutter、Forui 等依赖 | 依赖和版本见 [pubspec.yaml](pubspec.yaml) 与 [pubspec.lock](pubspec.lock)；分发时保留各依赖随附的许可和版权声明。 |
| 媒体服务图标 | 仅用于标识所支持的服务。Sakuga 不是这些服务的官方客户端，项目许可证不授予第三方标识的使用权；公开分发前应核对各图标的来源和品牌使用条款。 |

## Web 镜像中的浏览器资源

- [hls.js 1.7.4](https://github.com/video-dev/hls.js/tree/v1.7.4)：Apache 2.0；镜像随版本化脚本提供原始许可证。
- [anime4k-webgpu 1.0.0](https://github.com/Anime4KWebBoost/Anime4K-WebGPU)：MIT；按需懒加载，镜像随版本化脚本提供原始许可证。
- [JASSUB 1.8.8](https://github.com/ThaUnknown/jassub/tree/v1.8.8)：`LGPL-2.1-or-later AND (FTL OR GPL-2.0-or-later) AND MIT AND MIT-Modern-Variant AND ISC AND NTP AND Zlib AND BSL-1.0`（封装 libass、FreeType、HarfBuzz、FriBidi 等 WASM 构建）；按需懒加载，镜像随版本化脚本提供原始 `LICENSE` 与 `COPYRIGHT`。
- [Roboto](https://github.com/googlefonts/roboto)：CanvasKit 的默认字体回退；所使用的字体文件和 Apache 2.0 许可随 Web 镜像提供。
- CanvasKit 随 [.fvmrc](.fvmrc) 锁定的 Flutter Web SDK 本地分发；Flutter 应用的依赖许可随 Flutter 资源打包。

## Web 镜像中的后端依赖

后端依赖和版本见 [pubspec.lock](backend/pubspec.lock)。`logging`、`shelf` 和 `stack_trace` 使用下列相同的 BSD-3-Clause 许可条款。

```text
logging
Copyright 2013, the Dart project authors.

Shelf and stack_trace
Copyright 2014, the Dart project authors.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above
      copyright notice, this list of conditions and the following
      disclaimer in the documentation and/or other materials provided
      with the distribution.
    * Neither the name of Google LLC nor the names of its
      contributors may be used to endorse or promote products derived
      from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

## 实现参考

超分辨率实现参考了 [Kazumi](https://github.com/Predidit/Kazumi) 的做法，感谢其开发者与贡献者。Kazumi 自身采用 GPL-3.0，本致谢不替代其许可证，也不对 Kazumi 代码重新授权。

## APK、DMG 与 Windows 安装包和便携包中的原生库

[锁定的原生资源清单](https://github.com/Predidit/media-kit/blob/83b7ca63772856e1ea0158916177e136f7b7b0be/media_kit/hook/native_bundles.json)指向以下构建：

| 平台 | 固定的上游构建 | 已核对 |
| --- | --- | --- |
| Android arm64 | [Predidit/libmpv-android-video-build v1.3.1](https://github.com/Predidit/libmpv-android-video-build/tree/v1.3.1) | [mpv 构建配方](https://github.com/Predidit/libmpv-android-video-build/blob/v1.3.1/buildscripts/scripts/mpv.sh)指定 `-Dgpl=false`。 |
| macOS Apple Silicon | [Predidit/libmpv-darwin-build 0.6.8](https://github.com/Predidit/libmpv-darwin-build/tree/0.6.8) | [mpv 构建配方](https://github.com/Predidit/libmpv-darwin-build/blob/0.6.8/nix/packages/mk-pkg-mpv/default.nix)指定 `-Dgpl=false`。 |
| Windows x64 | [Predidit/libmpv-win32-video-cmake 202609151348](https://github.com/Predidit/libmpv-win32-video-cmake/releases/tag/202609151348) | 锁定的归档为 `mpv-dev-x86_64-20260915-git-0b7ed67.7z`，随包提供 `libmpv-2.dll`；需按实际二进制核对许可和构建选项。 |

Android 和 macOS 的旗标仅说明 mpv 的构建配置，不能证明整套原生库的许可证或二进制分发合规。公开分发安装包前，按实际 APK、DMG、Windows 安装包及便携 ZIP 核对 FFmpeg、libmpv 及随附库的具体版本、构建选项、补丁和适用许可；随包提供所需声明和许可全文，并按适用条款提供对应源码、构建材料及满足替换或重新链接的要求。本清单不代替随包声明或对应源码。
