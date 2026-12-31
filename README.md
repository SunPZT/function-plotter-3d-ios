# 三维函数绘图器 · iOS 16+

基于 **SwiftUI Canvas 3D 投影渲染** 的 iOS 3D 函数曲面绘图器，界面使用系统高斯模糊材质（`.ultraThinMaterial` / `.regularMaterial`）。

## 流畅度设计（加载与拖动不卡顿的关键）

- **后台异步生成几何**：添加函数或改设置时，粗采样估算高度范围后把网格构建放到后台线程，主线程不阻塞；过期结果按 generation 丢弃
- **单次求值 + 四边形合并**：每个采样点只求值一次表达式，用四边形代替两个三角形，Path 段数减半且无对角线接缝；按 4 档光照合并为最多 4 条 Path，每曲面只需 4 次 fill
- **高/低两级 LOD 缓存**：静止用精细网格，拖动与捏合缩放直接切换到预先缓存好的低精度网格（约 1/5 面数），不做逐面抽稀、不出现空洞，松手即恢复精细
- **全局面数预算**：按曲面数量自动限制每曲面网格精度，多曲面时也不会爆量
- **每帧只做矩阵投影**：拖动时零表达式求值、零几何重建；地面网格合并成一条 Path，每帧总提交次数约 10 次，交给系统 GPU 合成
- **绕开 Metal 驱动兼容问题**：iPhone X / A11 等设备的 Metal 驱动在 iOS 16 上存在缓冲创建崩溃与 GPU 挂起，故改用 Canvas 投影渲染

## 功能

- 输入 `z = f(x,y)`，支持 `z=` / `f(x,y)=` 前缀、省略乘号（`2x`、`xy`、`2(x+y)`）、`sin/cos/tan/cot/sec/csc/ln/log/sqrt/abs/exp` 等函数
- 多曲面彩色显示、右上角方程图例、眼睛显隐
- 左滑函数卡片或点 ✕ 删除
- 单指旋转、双指捏合缩放、双指拖动平移、双击复位
- 定义域 X/Y 范围、网格精度（24×24 ~ 72×72）、自动适配高度、地面网格、光照亮度设置
- 导出 PNG 图片（通过系统分享面板保存）
- 设置与函数自动保存在本机

## 编译 ipa

本工程自带 `.github/workflows/build-ipa.yml`，上传到 GitHub 后 Actions 会自动在云端 macOS 编译出未签名 ipa（Artifacts 下载 `FunctionPlotter3D-ipa`）。

本地有 Mac/Xcode 也可以直接：

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project FunctionPlotter3D.xcodeproj -target FunctionPlotter3D \
  -configuration Release -sdk iphoneos ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

## 装机

拿到未签名 `FunctionPlotter3D.ipa` 后，用 Sideloadly 等工具配合自己的 Apple ID 签名安装；首次打开需在「设置 → 通用 → VPN与设备管理」信任证书，iOS 16 还需开启「设置 → 隐私与安全性 → 开发者模式」。

Bundle ID：`com.opensource.functionplotter3d`，最低系统 iOS 16.0，仅 arm64。
