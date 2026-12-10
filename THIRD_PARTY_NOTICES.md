# QQ 音乐协议参考

`lib/core/network/qq_*.dart` 根据 [Kanade](https://github.com/LuckyLxi/kanade) 的 Rust 实现移植协议、字段及行为。Kanade 使用 GPL-3.0-only，原始许可证保留于 [Kanade GPL-3.0 原文](third_party/licenses/kanade-GPL-3.0.txt)；本应用根目录许可证为 AGPL-3.0。参考实现的版权与许可证声明保留。

来源文件：`rust/src/qq/{client,login,mqtt,music,parse,library,detail,social,quality}.rs`。微信扫码和 App 授权推送协议亦参考上述 login/mqtt 实现；Dart MQTT 子集保留来源注释。

# qmweb-sign

The QQ Music `zzc` / `ag-1` protocol in `src/qq/sign.rs` is based on:
https://github.com/jixunmoe/qmweb-sign/tree/15305a3cc39f80eb1646ab2bae46468231765736

MIT License

Copyright (c) 2024 Jixun Wu

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.


# LX 音源协议

LX host contract and song identifier mapping reference [lx-music-mobile](https://github.com/lyswhut/lx-music-mobile), licensed under Apache License 2.0. The original [Apache-2.0 license](third_party/licenses/lx-music-mobile-Apache-2.0.txt) is retained in this workspace. The user-supplied source script retains its original metadata and is not relicensed by this notice.

# quickjs_runtime / QuickJS

Vendored quickjs_runtime 0.4.9: Copyright (c) 2026 YoLoIT contributors, MIT. Full license: [third_party/quickjs_runtime/LICENSE](third_party/quickjs_runtime/LICENSE). Android linker adjustment: [FUTUREMUSIC_PATCH.md](third_party/quickjs_runtime/FUTUREMUSIC_PATCH.md).

Bundled QuickJS 2024-01-13: Copyright (c) 2017–2021 Fabrice Bellard and Charlie Gordon, MIT. Original copyright and permission notices are preserved in the bundled native source headers, including [quickjs.c](third_party/quickjs_runtime/native/quickjs/quickjs.c).

# 可选的本地音乐源

`assets/music_sources/` 中的脚本由使用者自行提供，该目录的脚本不随公开仓库分发，也不受本项目许可证重新授权。项目仅提供 LX 协议兼容运行时与导入、切换能力。

任何第三方音乐源脚本均需由使用者自行获取并核实其授权范围，本公开仓库不内置、不提供下载链接，也不对第三方脚本进行再分发。

自行内置脚本时，应保留原脚本的作者、许可和头部声明，取得必要的使用与分发授权，并为实际分发的脚本补充相应声明。脚本内的 API Key 等配置会随安装包公开，不能将 Flutter assets 当作密钥存储。

# Windows 音频插件

`just_audio_windows` 0.2.3 与 `audio_service_win` 0.0.3 来自 pub.dev；分别用于 Windows 音频解码和系统媒体控制，均为 MIT 许可。许可证原文如下。

## just_audio_windows-0.2.3

MIT License

Copyright (c) 2022 Bruno D'Luka and the project contributors.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## audio_service_win-0.0.3

MIT License

Copyright (c) 2025 Hemant KArya

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
