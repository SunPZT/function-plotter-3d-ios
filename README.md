# 三维函数绘图器 · iOS 16+

基于 **Metal 原生渲染** 的 iOS 3D 函数曲面绘图器，全部界面使用系统高斯模糊材质（`.ultraThinMaterial` / `.regularMaterial`）。

## 流畅度设计（拖动不卡顿的关键）

- **几何只算一次**：曲面顶点、法线、索引在添加函数或修改设置时计算并写入 `MTLBuffer`；旋转、缩放、平移时**完全不重算几何、不重新采样表达式**
- **每帧只写 104 字节**：拖动时 CPU 仅更新 MVP 相机矩阵（三缓冲轮转 uniform），一次 draw call 完成全部曲面
- **绕开 SwiftUI 重组**：手势识别器直接操作 Metal 渲染器的相机标量，不触碰任何 `@State` / `@Published`，因此拖动时界面零重建
- **按需绘制**：`MTKView` 暂停自动渲染，静止时 GPU 完全空闲；手势中才逐帧绘制
- **4x MSAA + 双面 Blinn-Phong 光照**：边缘平滑，支持从背面观察曲面

## 功能

- 输入 `z = f(x,y)`，支持 `z=` / `f(x,y)=` 前缀、省略乘号（`2x`、`xy`、`2(x+y)`）、`sin/cos/tan/cot/sec/csc/ln/log/sqrt/abs/exp` 等函数
- 多曲面彩色显示、右上角方程图例、眼睛显隐
- 左滑函数卡片或点 ✕ 删除（右滑红底 → 高斯模糊变红 → 塌缩消失）
- 单指旋转、双指捏合缩放、双指拖动平移、双击复位
- 定义域 X/Y 范围、网格精度、自动适配高度、地面网格、光照亮度设置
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
