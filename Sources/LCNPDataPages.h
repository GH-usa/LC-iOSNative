// LCNPDataPages.h
// 插件自绘的「存储管理 / 数据管理」页面。
// LC 原生这两页是 SwiftUI 的整页视图（不是独立 VC），没法摘出来浮到插件桌面上；
// 所以这里按同样的信息/动作在插件里重画一套，留在插件内完成。

#import <UIKit/UIKit.h>

/// 存储管理：总占用 / 可用空间 / 每个 App 的主程序、数据容器、临时文件明细。
UIViewController *LCNPStoragePageCreate(void);

/// 数据管理：临时文件、缓存清理与几个常用目录入口。
UIViewController *LCNPDataPageCreate(void);