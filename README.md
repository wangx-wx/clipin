<div align="center">

<img src="Assets/AppIcon-1024.png" width="128" alt="Clipin icon">

# Clipin

**轻量、原生的 macOS 截图、贴图与剪切板历史工具**

Screenshot · Pin to screen · Clipboard history — native, lightweight, local-only.

[官网 Website](https://wangx-wx.github.io/clipin/) · [下载 v1.0.0 Releases](https://github.com/wangx-wx/clipin/releases)

[![CI](https://github.com/wangx-wx/clipin/actions/workflows/ci.yml/badge.svg)](https://github.com/wangx-wx/clipin/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)

</div>

Clipin 把三件每天都要用的小事装进一个菜单栏应用：**框选截图并标注**、**把图片或文字钉在屏幕上**、**随时找回复制过的内容**。它用 Swift 6 + AppKit 原生开发，单进程、零第三方依赖，数据只存本机、平时零后台联网，实测空载启动内存仅约 **8 MB**。

## 功能

### 截图

- **快速截图（`⌥1`）**：框选松开即复制到剪切板，框选时实时显示实际像素尺寸。
- **自定义截图（`⌥2`）**：悬停自动识别窗口，单击选整个窗口，拖动自由框选；后台预截实现松开即进编辑器，四边/四角可拖动调整选区。
- **标注工具**：矩形、圆角矩形、多聚光灯（统一压暗蒙版，马赛克之上、矢量标注之下）、多样式箭头/直线/波浪线、画笔、文字、自动递增编号、马赛克（像素 / `vImage` 高斯模糊 / 纯色），全部支持自定义颜色与撤销/重做（上限 50 步）；标注可选中移动、Delete 删除。
- 完成后支持复制、原位贴图或保存 PNG（记住上次目录），也可开启自动保存到指定目录。
- 截图与贴图像素逐像素一致，Retina 下不模糊、不缩放。

### 贴图

- 把剪切板图片、纯文本、编辑完成的截图或历史条目钉在屏幕上，截图贴图贴在选区原位；同内容按 SHA-256 自动防重，连按 `⌥3` 直接置顶已有贴图。
- 多张独立悬浮窗口（默认上限 20 张防内存膨胀），全屏应用之上置顶；拖动、滚轮缩放、`⌘`+滚轮调透明度、双击关闭。
- 右键可再次编辑标注（编辑期自动释放隐藏解码图）、开关窗口阴影、按原图实际像素保存 PNG。退出不恢复，不留痕迹。

### 剪切板历史

- 记录文字与图片（默认 50 条，10~2000 可调），去重置顶，密码管理器标记的敏感内容不记录。
- 固定 `620×450` 双栏实时预览面板，支持实时搜索与全键盘流（`↑↓` 切换、`↵` 确认、`⌘⌫` 删除、`Esc` 关闭，兼容中文输入法组字）；图片采用 `ImageIO` 流式降采样预览，超长文本自动截断预览。
- 选中默认自动粘贴回原输入框（需辅助功能授权，未授权时退回只复制并温和引导）。

### 其他

- 四个全局快捷键全部可录制修改（支持 `F1`–`F12` 单键）、清空或恢复默认，冲突有提示。
- 支持菜单栏与设置页「检查更新」，校验 GitHub Release SHA-256 摘要并自动挂载安装 DMG。
- 开机启动、权限状态查看（屏幕录制、辅助功能按需索取）、256 KB 轮转本地诊断日志。
- 外观跟随系统深浅色，固定品牌蓝。

## 安装

### 下载 DMG（推荐）

到 [Releases](https://github.com/wangx-wx/clipin/releases) 下载最新 `.dmg`，打开后把 `Clipin.app` 拖入 `Applications`。

> 本版本未经过 Apple 公证。首次打开如提示「已损坏」或「无法验证开发者」，在终端执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/Clipin.app
> ```

首次截图时按引导授予「屏幕录制」权限；剪切板自动粘贴需要「辅助功能」权限。

### 从源码构建

需要 macOS 14+ 与 Swift 6 工具链。工程是 Swift Package，无 Xcode 工程文件；测试用 Swift Testing，只装 Command Line Tools 即可构建与跑测试，不需要完整 Xcode。

```bash
git clone https://github.com/wangx-wx/clipin.git
cd clipin
bash scripts/test.sh                 # 运行 142 个单元测试
bash scripts/run.sh                  # Release 构建、打包 dist/Clipin.app 并启动
bash scripts/stress-test.sh --audit  # 运行真实 App 压测与 heap/leaks 检测
```

`scripts/build.sh` 只打包不启动；`scripts/setup-signing.sh` 可选，一次性创建本机自签名证书，让屏幕录制授权在重编后不失效。

## 默认快捷键

| 动作 | 快捷键 |
| --- | --- |
| 快速截图 | `⌥1` |
| 自定义截图 | `⌥2` |
| 贴出剪切板内容 | `⌥3` |
| 剪切板历史 | `⇧⌘V` |

编辑器内：`V` 选择、`R` 矩形、`O` 聚光灯、`A` 箭头、`P` 画笔、`T` 文字、`N` 编号、`M` 马赛克，`Enter` 完成复制，`⌘Z` / `⇧⌘Z` 撤销/重做，`Esc` 分级退出。

## 隐私与本机数据

- **配置**：`~/Library/Preferences/com.wangx.clipin.plist`（重置可执行 `defaults delete com.wangx.clipin`）
- **剪切板历史**：`~/Library/Application Support/Clipin/`（目录权限 `0700`）
- **诊断日志**：`~/Library/Logs/Clipin/clipin.log`（上限 256 KB，自动轮转保留 1 份备份）
- 平时零后台联网（仅在你主动点击「检查更新」时访问 GitHub Releases API），不上传剪切板内容，不含任何统计或追踪；密码管理器标记的敏感/临时类型（`ConcealedType`、`TransientType` 等）直接跳过。

## 实测性能（Mac mini M4 · Release）

轻量是 Clipin 的核心指标，以下为 `scripts/stress-test.sh --audit` 真实 App 压测实测数据：

| 场景 | 实测结果 |
| --- | --- |
| 空载启动内存 | **~7.9 MB** |
| 剪贴板 30 张 1080p/2K/4K 混合图（3 轮） | **29 ~ 32 MB**（`IOAccelerator` 80 KB） |
| 100 条笔迹 + 50 次撤销/重做（3 轮） | **99.7 → 98.8 MB**（三轮走平） |
| 4K 底图 + 50 马赛克/模糊 + PNG 导出 | **125.8 MB**（单轮 ~620 ms） |
| Apple `leaks` / `heap` 泄漏检测 | **0 leaks / 0 bytes**，业务控制器全部释放归零 |
| 空闲 CPU | **接近 0%** |

实现要点：空闲仅保留菜单栏入口、全局快捷键与 500ms `NSPasteboard.changeCount` 整数轮询；窗口/面板/工具栏按需创建、关闭即 `releaseSurface()` + `close()`；使用 `Accelerate vImage` 替代 `CoreImage` 模糊、`CGContext` + `ImageIO` 零拷贝流式编解码与降采样、关窗后错峰后台 PNG 编码。

## 架构

- `ClipinCore`：纯 Foundation/CoreGraphics 逻辑层（设置、快捷键与录制校验、剪切板历史模型与存储、选区与窗口识别几何、标注模型、工具栏定位、贴图状态、压测配置与日志轮转），可独立单元测试。
- `Clipin`：AppKit 菜单栏应用本体（截图覆盖层、标注编辑器、贴图面板、双栏历史面板、设置窗口、应用内更新）。
- 截图基于 ScreenCaptureKit，全局快捷键基于 Carbon `RegisterEventHotKey`，模糊基于 Accelerate `vImage`，编解码基于 `ImageIO`，零第三方依赖。

## 不做什么

OCR/翻译/AI、长截图、录屏/GIF、账号与云同步、文件剪切板历史、插件、Windows 版、贴图重启恢复。这些会把复杂度和内存拉上去，和 Clipin 的轻量定位冲突。

## 参与贡献

欢迎提 Issue 和 Pull Request，详见 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [行为准则](CODE_OF_CONDUCT.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私密报告。版本变化见 [CHANGELOG.md](CHANGELOG.md)。

## 许可证

[MIT](LICENSE)
