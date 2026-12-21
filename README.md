# LC原生插件（LC-iOSNative）

仓库：https://github.com/boshao1996/LC-iOSNative
构建记录：https://github.com/boshao1996/LC-iOSNative/actions

照 zContainer / iOS 原生效果做的 LiveContainer 插件，**只做三块：桌面、进应用、关闭应用**。不带三合一的其他功能（没有悬浮球、没有源管理、没有更新检测）。

当前版本 v0.1，测试版：先出测试包真机验证，**暂不发 Release**。

## 功能

- **桌面**：分页桌面（左右滑翻页）+ 底部 Dock + 搜索，图标排布和翻页手感按 iOS 原生桌面来。
- **进应用**：点图标，图标放大展开进入应用（原生打开动画效果）。
- **关闭应用**：
  - 多任务模式下，在应用里上滑回桌面；
  - 长按关闭应用；
  - 经典模式下上滑回桌面。
- **回 LC 原生界面**：在桌面长按空白处，回到 LiveContainer 原生界面（方便进设置、导入新包等）。

## 安装

1. 打开 LiveContainer，进 **Tweaks**，导入 `LC-iOSNative_v0.1.dylib`。
2. 点签名按钮重签（让 LC 给插件签名）。
3. 进 **Settings**，在底部连点版本号 **5 次**，解锁开发者设置。
4. 进 **Developer Settings**，打开 **Load Tweaks to LiveContainer Itself**（把插件加载到 LC 本身，这样桌面才能接管 LC 界面）。
5. **完全退出 LC 再重新打开**，桌面生效。

## 真机测试清单

装好后逐项测，记下哪项不对：

- [ ] 打开 LC 直接进桌面，图标、分页、Dock、搜索都正常显示
- [ ] 左右滑翻页顺滑，页码指示点对得上
- [ ] 点图标放大进应用，动画不卡、不闪
- [ ] 多任务模式：应用里上滑能回桌面
- [ ] 长按能关闭应用
- [ ] 经典模式：上滑能回桌面
- [ ] 桌面长按空白能回 LC 原生界面
- [ ] 回原生界面后能再进桌面，来回切换不崩
- [ ] 完全退出 LC 重开，桌面还在、不闪退
- [ ] 横屏 / iPad（如有）桌面排布正常

## 已知限制

- **与三合一同时开会打架**：三合一也有自己的桌面，两个桌面同时接管会互相抢。测这个插件前，先关掉三合一（或在 Tweaks 里停用它），只留本插件。
- **未真机确认前为测试版**：v0.1 还没在真机上完整验过，可能有闪退、动画不对、手势冲突等问题，测出问题反馈具体哪一步。
- **不发 Release**：现阶段只出 GitHub Actions 的 artifact 测试包，真机确认没问题后再考虑正式发布。

## 构建

GitHub Actions 自动编译（`.github/workflows/build.yml`）：push 到 `main`（改 `Sources/**`、`scripts/**`、`VERSION` 或 workflow 本身）或手动触发都会跑，在 macOS runner 上用 clang 编 `Sources/*.m` 为 arm64 动态库（最低 iOS 16.0），校验 Mach-O（arm64 / MH_DYLIB / iOS 平台 / 无预置 LC_RPATH）后把 `LC-iOSNative_v<版本>.dylib`、SHA256 和构建日志打成 artifact。

下载：到 [Actions](https://github.com/boshao1996/LC-iOSNative/actions) 打开最新一次运行，在页面底部 Artifacts 里下载。

本地构建（需 macOS + Xcode）：

```bash
bash scripts/build.sh
python3 scripts/verify_macho.py dist/LC-iOSNative_v0.1.dylib
```

## 参考与许可

- 灵感与效果参考：zContainer、LiveContainer。
- 本项目以 **AGPL-3.0** 许可发布，见 [LICENSE](LICENSE)。
