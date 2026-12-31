<div align="center">

<img src="Assets/AppIcon-1024.png" width="128" alt="Clipin icon">

# Clipin

**轻量、原生的 macOS 截图、贴图与剪切板历史工具**

Screenshot · Pin to screen · Clipboard history — native, lightweight, local-only.

[官网 Website](https://wangx-wx.github.io/clipin/) · [下载 Releases](https://github.com/wangx-wx/clipin/releases)

[![CI](https://github.com/wangx-wx/clipin/actions/workflows/ci.yml/badge.svg)](https://github.com/wangx-wx/clipin/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)

</div>

Clipin 把三件每天都要用的小事装进一个菜单栏应用：**框选截图并标注**、**把图片或文字钉在屏幕上**、**随时找回复制过的内容**。它用 Swift 6 + AppKit 原生开发，单进程、零第三方依赖，数据只存本机、不联网，目标是资源占用越低越好——空闲常驻内存预算 45 MB 以内。

## 功能

### 截图

- **快速截图**：框选松开即复制到剪切板，框选时显示实际像素尺寸。
- **自定义截图**：悬停自动识别窗口，单击选整个窗口（如浏览器全窗），拖动自由框选；选定后原地编辑，四边/四角可拖动调整选区。
- **标注工具**：矩形、圆角矩形、椭圆、聚光灯、箭头、直线、波浪线、画笔、文字、编号、马赛克（像素/模糊/纯色），全部支持自定义颜色、撤销/重做；标注可选中移动、Delete 删除。
- 完成后可复制、贴图或保存 PNG；可选自动保存到指定目录。
- 截图与贴图像素逐像素一致，Retina 下不模糊、不缩放。

### 贴图

- 把剪切板图片、纯文本、编辑完成的截图或历史条目钉在屏幕上，截图贴图贴在选区原位。
- 多张独立窗口，全屏应用之上置顶；拖动、滚轮缩放、`⌘`+滚轮调透明度、双击关闭。
- 右键可再次编辑标注、开关窗口阴影、按原图实际像素保存 PNG。退出不恢复，不留痕迹。

### 剪切板历史

- 记录文字与图片（默认 50 条，可调），去重，密码管理器标记的敏感内容不记录。
- 屏幕居中面板，支持搜索与键盘流；选中默认自动粘贴回原输入框（需辅助功能授权，未授权时退回只复制）。

### 其他

- 四个全局快捷键全部可录制修改、清空、恢复默认，冲突有提示。
- 开机启动、权限状态查看（屏幕录制、辅助功能，权限按需索取）。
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
bash scripts/test.sh   # 运行单元测试
bash scripts/run.sh    # release 构建、打包 dist/Clipin.app 并启动
```

`scripts/build.sh` 只打包不启动；`scripts/setup-signing.sh` 可选，一次性创建本机自签名证书，让屏幕录制授权在重编后不失效。

## 默认快捷键

| 动作 | 快捷键 |
| --- | --- |
| 快速截图 | `⌥1` |
| 自定义截图 | `⌥2` |
| 贴出剪切板内容 | `⌥3` |
| 剪切板历史 | `⇧⌘V` |

编辑器内：`V` 选择、`R` 矩形、`O` 椭圆、`A` 箭头、`P` 画笔、`T` 文字、`N` 编号、`M` 马赛克，`Enter` 完成复制，`⌘Z`/`⇧⌘Z` 撤销/重做，`Esc` 分级退出。以上都可在设置里改。

## 隐私

- 所有数据只存本机 `~/Library/Application Support/Clipin/`，不联网、不上传、不含任何统计或追踪。
- 剪切板历史只记纯文字与图片；被标记为敏感/临时的内容（`ConcealedType`、`TransientType` 等）不记录。
- 截图排除 Clipin 自身窗口，贴图和工具栏不会被截进去。

## 资源预算

轻量是 Clipin 的核心指标，以下是验收上限（以实测为准）：

| 场景 | 上限 |
| --- | --- |
| 空闲常驻内存 | 45 MB（内部目标 25~35 MB） |
| 打开剪切板历史 | 55 MB |
| 贴一张普通截图 | 65 MB |
| 编辑普通截图 | 90 MB，关闭后回到空闲水平 |
| 安装包体积 | 5 MB |
| 空闲 CPU | 接近 0% |

实现要点：空闲只保留菜单栏入口、全局快捷键与剪切板 `changeCount` 轮询（500ms 只比整数）；编辑器/面板/设置按需创建、关闭释放；标注矢量保存、导出才合成；历史图片按哈希去重存磁盘，列表只加载可见行缩略图；搜索为无索引子串扫描。

## 架构

- `ClipinCore`：纯 Foundation/CoreGraphics 逻辑层（设置、快捷键与录制校验、剪切板历史模型与存储、选区与窗口识别几何、标注模型、工具栏定位、贴图状态），可独立单元测试。
- `Clipin`：AppKit 菜单栏应用本体（截图覆盖层、标注编辑器、贴图面板、历史面板、设置窗口）。
- 截图基于 ScreenCaptureKit，全局快捷键基于 Carbon `RegisterEventHotKey`，零第三方依赖。

## 不做什么

OCR/翻译/AI、长截图、录屏/GIF、账号与云同步、文件剪切板历史、自动更新、插件、Windows 版、贴图重启恢复。这些会把复杂度和内存拉上去，和 Clipin 的定位冲突。

## 参与贡献

欢迎提 Issue 和 Pull Request，详见 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [行为准则](CODE_OF_CONDUCT.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私密报告。版本变化见 [CHANGELOG.md](CHANGELOG.md)。

## 许可证

[MIT](LICENSE)
