# mac-hidpi-manager

<p align="center">
  <img src="docs/assets/hero-banner.png" alt="HiDPI Manager 效果预览" width="100%" />
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.md">English</a> ·
  <a href="https://github.com/xyizhan/mac-hidpi-manager/releases">下载 DMG 安装包</a> ·
  <a href="LICENSE">MIT 协议</a>
</p>

一款**零第三方依赖、完全开源免费**的 macOS 原生外接显示器 HiDPI（视网膜缩放）管理工具，提供**可视化原生桌面 App** 与 **轻量命令行工具（CLI）**。

<p align="center">
  <img src="docs/assets/before-after-comparison.png" alt="2K 显示器原生 LoDPI 与开启 HiDPI 2x 效果对比" width="100%" />
</p>

专为解决 **Mac 外接 2K（2560×1440）及带鱼屏显示器时“字体图标太小、发细锯齿，调低分辨率又整屏发糊”** 的痛点而构建。

---

## 核心特性

<p align="center">
  <img src="docs/assets/app-and-cli-overview.png" alt="原生桌面 App 与零依赖命令行总览" width="100%" />
</p>

- **纯原生 macOS 桌面应用（`HiDPI Manager.app`）**
  - 使用 Swift + SwiftUI + CoreGraphics 原生编写，支持 Apple Silicon（M1–M5）与 Intel 通用二进制（Universal Binary），体积极小、零第三方闭源依赖。
  - **显示器状态总览**：实时展示型号、Vendor/Product ID、物理尺寸、当前逻辑分辨率、渲染画布像素、`HiDPI 2x` 状态与系统原生 Override 状态。
  - **一键快捷档位 + 收藏当前档位**：快速切换常用 HiDPI 档位，支持把你最顺手的任意分辨率一键收藏固定到快捷按钮。
  - **HiDPI 精细调节滑块**：在所有桌面安全 HiDPI 档位之间平滑拖动调节（从“字更大”到“内容更多”）。
  - **原生系统 HiDPI 配置生成器**：
    - 支持 `16:9`、`16:10`、`21:9`（带鱼屏）、`32:9`（超宽屏）预设，并支持开启 **「精细多档平滑模式」**（自动按步进生成数十个中间 HiDPI 档位供滑块微调）或自定义分辨率列表。
    - 点击按钮后通过 macOS 原生管理员授权窗口写入系统目录，无需打开终端。
  - **完整后悔药**：支持一键「备份当前配置」、「从备份恢复」以及「移除系统配置（恢复 macOS 默认）」。
  - **顶部菜单栏常驻**：关闭主窗口后自动缩至屏幕右上角菜单栏显示器图标，随时点一下快速切分辨率；支持「开机自动启动」开关。
  - **脱离软件永久生效**：配置写入 macOS 原生 Display Overrides 目录后，**即使完全退出或卸载本软件，HiDPI 效果依然由系统永久保持**。
- **零依赖 Python 3 命令行（`cli/hidpi.py`）**
  - 仅使用 Python 3 标准库 + `CoreGraphics` / `CoreFoundation`，支持 `status / list / set / generate / backup / restore / remove / inspect`。

---

## 快速开始

### 方式一：下载预编译 DMG 安装包（Releases）
1. 在 [GitHub Releases](https://github.com/xyizhan/mac-hidpi-manager/releases) 下载 `HiDPI-Manager-v1.0.0-universal.dmg`。
2. 双击打开并将 **HiDPI Manager.app** 拖入 `Applications`（应用程序）。
3. 首次打开若 macOS 提示“无法验证开发者”（因为开源自编译包未付 Apple 年度公证费），请**右键点击 App → 打开**，或在「系统设置 → 隐私与安全性」中点击“仍要打开”。

### 方式二：从源码一键编译打包（需要 Xcode Command Line Tools）
```bash
# 如未安装命令行编译工具，先运行：
# xcode-select --install

git clone https://github.com/xyizhan/mac-hidpi-manager.git
cd mac-hidpi-manager

# 编译 Apple Silicon + Intel 通用原生 App 到 dist/HiDPI Manager.app
./scripts/build-app.sh --universal

# 可选：生成可发布的拖拽安装镜像 dist/HiDPI-Manager-universal.dmg 与 SHA256
./scripts/package-dmg.sh
```

### 方式三：直接使用零依赖命令行（CLI）
```bash
# 查看当前显示器信息与 HiDPI 状态
python3 cli/hidpi.py status

# 列出可用 HiDPI 分辨率
python3 cli/hidpi.py list

# 一键切换分辨率（持久化写入系统）
python3 cli/hidpi.py set 2048x1152
python3 cli/hidpi.py set 1712x963

# 为当前外接显示器生成并安装精细多档原生 HiDPI 配置（安装后重连显示器或重启 Mac 生效）
python3 cli/hidpi.py generate --smooth --install

# 备份 / 恢复 / 移除 / 解码检查系统 Override plist
python3 cli/hidpi.py backup
python3 cli/hidpi.py restore --apply
python3 cli/hidpi.py remove --apply
python3 cli/hidpi.py inspect /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<hex>/DisplayProductID-<hex>
```

---

## 工作原理

macOS 在启动和连接显示器时，会自动加载标准目录 `/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<hex>/DisplayProductID-<hex>` 中的 `scale-resolutions` 数组。

在 Apple Silicon Mac 上，对每个目标 HiDPI 逻辑分辨率 `(W, H)` 写入完整三元组：
1. 8 字节大端序 `(W, H)`
2. 8 字节大端序 `(2*W, 2*H)`
3. 16 字节大端序 `(2*W, 2*H, 0x00000009, 0x00200000)`

分辨率切换完全调用 macOS 公开 `CoreGraphics` API（`CGConfigureDisplayWithDisplayMode` + `kCGConfigurePermanently`），不注入内核扩展，不禁用 SIP。

---

## 常见问题

- **安装配置后为什么还没看到新分辨率？**  
  系统目录的 Display Override 需要在**重新插拔显示器线材**或**重启 Mac** 后才会被 macOS 重新加载。
- **备份与生成的文件存在哪里？**  
  - 桌面 App：`~/Library/Application Support/HiDPI Manager/`
  - 命令行 CLI：`~/.config/mac-hidpi-manager/`（可通过环境变量 `MAC_HIDPI_HOME` 自定义）
- **HDMI 接显示器画面发灰怎么办？**  
  部分显示器通过 HDMI 连接 Mac 会被误识别为电视信号（`YCbCr Limited`），建议优先使用 **USB-C 转 DisplayPort (DP)** 线直连以获得原生 `RGB Full` 输出。

---

## 开源协议

[MIT License](LICENSE)
