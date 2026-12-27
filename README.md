# LiveWallpaper for macOS

极简、零第三方依赖的 macOS 原生菜单栏动态壁纸小工具（纯 Swift + AppKit + AVFoundation）。

Ultra-lightweight native macOS menu-bar live wallpaper app built in pure Swift with hardware-accelerated video decoding.

## 特性 / Features

- **极低资源占用**：走系统原生 `AVPlayerLayer` 硬件解码，不依赖 Electron / WebView，稳态仅约 1%–2% CPU、~45 MB 内存，打包后 `.app` 不足 200 KB。
- **不遮挡桌面元素**：窗口精确置于系统静态壁纸之上、访达桌面图标与桌面小组件之下，支持多显示器与多桌面（Spaces）。
- **广泛格式支持**：原生无缝循环 `.mov` / `.mp4` / `.m4v` 视频；选择动态 `.webp` / `.gif` 时自动调用系统 `ImageIO` + `AVAssetWriter` 转码为硬件解码视频并自动管理缓存（最多保留 3 份）。
- **智能省电**：不阻止显示器自动息屏（`preventsDisplaySleepDuringVideoPlayback = false`），并在锁屏、息屏、休眠、切换用户、无外接屏合盖及低电量模式下自动暂停。
- **紧凑菜单栏控制**：支持暂停/恢复、填充模式（铺满屏幕 / 完整显示 / 拉伸填充）、播放速度（`0.5x`–`1.5x`）、选择壁纸、低电量暂停与开机自启（LaunchAgent）。

## 系统要求 / Requirements

- macOS 14.0+
- Xcode Command Line Tools (`swiftc`)

## 构建与运行 / Build & Run

```bash
git clone https://github.com/zephyrfan476-hub/macos-live-wallpaper.git
cd macos-live-wallpaper
./build.sh
open ~/Applications/LiveWallpaper.app
```

也可以直接传入视频或动态图片路径启动：

```bash
open -a ~/Applications/LiveWallpaper.app --args /path/to/wallpaper.mov
```

### 命令行单独转码动态 WebP / GIF 为 `.mov`

```bash
~/Applications/LiveWallpaper.app/Contents/MacOS/LiveWallpaper \
  --convert /path/to/animated.webp /path/to/output.mov
```

## 卸载 / Uninstall

1. 在菜单栏关闭 **开机自启** 并点击 **退出**。
2. 删除应用与缓存：

```bash
rm -rf ~/Applications/LiveWallpaper.app \
       ~/Library/LaunchAgents/com.zephyrfan.livewallpaper.plist \
       ~/Library/Caches/com.zephyrfan.livewallpaper
```

## License

MIT
