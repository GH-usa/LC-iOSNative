# LC原生插件（LC-iOSNative）

仓库：https://github.com/boshao1996/LC-iOSNative
构建记录：https://github.com/boshao1996/LC-iOSNative/actions

照 zContainer / iOS 原生效果做的 LiveContainer 插件：桌面、进应用、关闭应用，外加底部玻璃标签栏四页（桌面 / 源 / 模块 / 设置）。不带三合一的其他功能（没有悬浮球等）。

当前版本 v0.2，测试版：先出测试包真机验证，**暂不发 Release**。

## 功能

- **桌面**：分页桌面（左右滑翻页）+ 底部 Dock（在标签栏上方）+ 搜索，图标排布和翻页手感按 iOS 原生桌面来。
- **进应用**：点图标，图标位置的圆角矩形以弹簧曲线展开到全屏，图标图初期淡出、桌面同步轻微放大淡出（iOS 原生打开动画效果）；回桌面是反向同款。
- **关闭应用**：
  - 多任务模式下，在应用里上滑回桌面；
  - 长按关闭应用；
  - 经典模式下上滑回桌面。
- **标签栏四页**（iOS 原生风：悬浮液态玻璃标签栏、分组列表、系统字体）：
  - **源**：读 LC 已添加的软件源，点源看应用列表并可通过 LC 安装；读不到时有中文空状态和「打开 LC 原生源页」兜底。
  - **模块**：Tweaks 目录里的 dylib 列表（名称、大小、启用状态），可启用/停用（LC 的 `.disabled` 后缀机制，下次打开 LC 或进应用生效）。
  - **设置**：模块开关（桌面 / 进应用动画 / 关闭手势 / Dock / 搜索，默认全开、即时生效）、检查 LC-iOSNative 更新（GitHub Releases）、当前版本、仓库地址（点按复制）、回 LC 原生界面。
- **回 LC 原生界面**：设置页入口，或桌面长按空白处菜单；隐藏桌面后点浮动「桌面」按钮回来。

## 安装

1. 打开 LiveContainer，进 **Tweaks**，导入 `LC-iOSNative_v0.2.dylib`。
2. 点签名按钮重签（让 LC 给插件签名）。
3. 进 **Settings**，在底部连点版本号 **5 次**，解锁开发者设置。
4. 进 **Developer Settings**，打开 **Load Tweaks to LiveContainer Itself**（把插件加载到 LC 本身，这样桌面才能接管 LC 界面）。
5. **完全退出 LC 再重新打开**，桌面生效。

## 真机测试清单

装好后逐项测，记下哪项不对：

- [ ] 打开 LC 直接进桌面，图标、分页、Dock、搜索、底部标签栏都正常显示
- [ ] 左右滑翻页顺滑，页码指示点对得上
- [ ] 点图标进应用不闪退，打开动画是圆角矩形展开、不是图标图片放大
- [ ] 多任务模式：应用里上滑能回桌面，动画反向同款
- [ ] 长按能关闭应用
- [ ] 经典模式：上滑能回桌面
- [ ] 标签栏四页切换正常：源列表能打开看应用、模块列表能启用/停用、设置开关即时生效
- [ ] 设置里检查更新：无 Release 时提示暂无发布/已是最新，不闪退
- [ ] 桌面长按空白能进插件设置、能回 LC 原生界面
- [ ] 回原生界面后能再进桌面，来回切换不崩
- [ ] 完全退出 LC 重开，桌面还在、不闪退
- [ ] 横屏 / iPad（如有）桌面排布正常

## 已知限制

- **与三合一同时开会打架**：三合一也有自己的桌面，两个桌面同时接管会互相抢。测这个插件前，先关掉三合一（或在 Tweaks 里停用它），只留本插件。
- **未真机确认前为测试版**：v0.2 还没在真机上完整验过，可能有闪退、动画不对、手势冲突等问题，测出问题反馈具体哪一步。
- **不发 Release**：现阶段只出 GitHub Actions 的 artifact 测试包，真机确认没问题后再考虑正式发布。

## 构建

GitHub Actions 自动编译（`.github/workflows/build.yml`）：push 到 `main`（改 `Sources/**`、`scripts/**`、`VERSION` 或 workflow 本身）或手动触发都会跑，在 macOS runner 上用 clang 编 `Sources/*.m` 为 arm64 动态库（最低 iOS 16.0），校验 Mach-O（arm64 / MH_DYLIB / iOS 平台 / 无预置 LC_RPATH）后把 `LC-iOSNative_v<版本>.dylib`、SHA256 和构建日志打成 artifact。

下载：到 [Actions](https://github.com/boshao1996/LC-iOSNative/actions) 打开最新一次运行，在页面底部 Artifacts 里下载。

本地构建（需 macOS + Xcode）：

```bash
bash scripts/build.sh
python3 scripts/verify_macho.py dist/LC-iOSNative_v0.2.dylib
```

## 参考与许可

- 灵感与效果参考：zContainer、LiveContainer。
- 本项目以 **AGPL-3.0** 许可发布，见 [LICENSE](LICENSE)。
