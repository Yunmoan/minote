# MiNote Workshop

面向 Windows、macOS 和 Linux 的桌面笔记客户端。支持本机富文本笔记和待办，以及与小米云双向同步。

[下载桌面版](https://github.com/Yunmoan/minote-workshop/releases)

## 快速开始

1. Windows 解压便携包，双击 `minote_workshop.exe`。同目录下的 DLL 和 `data` 文件夹需要随程序保留。macOS 打开 `MiNote Workshop.app`，Linux 运行 `minote_workshop`。
2. 点击「新建笔记」开始编辑。工具栏支持撤销、重做、标题、列表、引用和勾选清单。「更多格式」提供删除线、高亮、链接和代码。停留在编辑区时，修改按约 3 秒合并保存。离开编辑区、切换笔记或按 `Ctrl / ⌘ + S` 时立即保存。
3. 点击「连接小米云」→「打开小米登录」，在小米官方窗口扫码或登录。笔记页加载后会自动同步，也可以回到 MiNote Workshop 手动开始。
4. 在「云端笔记」打开支持编辑的笔记，修改后会同步回同一条笔记。排版预览保留标题层级、勾选状态、高亮、引用和表格。更多菜单支持预览和导入 UTF-8 的 Markdown、HTML 和纯文本文件。
5. 侧栏的「待办」提供「未完成」和「已完成」列表。可以编辑待办和子任务。连接小米云后，待办的新增、编辑、完成和删除会上云。
6. 在「设置」选择主题、强调色、正文字号和同步间隔，也能选择新笔记的默认保存位置。

`Ctrl / ⌘ + N` 在当前页面新建笔记或待办，`Ctrl / ⌘ + K` 或 `Ctrl / ⌘ + F` 搜索。拖动标题栏的应用标识或搜索框周围的留白可移动窗口，双击可切换最大化。

## 数据与同步

- 连接后，可编辑的云笔记支持自动双向同步。每次同步先核对云端版本，断网时待同步修改会保留在 SQLite。新建笔记的保存位置由设置决定，导入文件和「复制到本机」会创建本机笔记。
- 如果两边都改过同一份笔记，本机修改会进入「同步冲突」。待办冲突也可以在对应条目逐行对比。可保留两份或选定同步版本。删除云笔记后，它会进入小米云最近删除。
- 常见文本样式和勾选状态会保留。含有未缓存附件的云笔记可离线阅览文字。图片和录音使用占位提示，私密和端到端加密笔记由小米官方应用管理。
- 登录和同步使用应用自己的系统 WebView 会话。会话按需打开，用完关闭。账号密码在小米官方页面输入，应用数据库保存在本机应用数据目录。「断开小米云」会保留待同步修改为本机笔记。
- 中国大陆入口为 `i.mi.com`。小米公开授权权限未列出云笔记，本应用的适配层使用网页版当前的接口。小米页面或接口变更时可以单独更新 `lib/cloud/`。 [小米开放权限](https://dev.mi.com/docs/passport/scopes/) · [网页版笔记](https://i.mi.com/note#/)
- 从 **MiNote** 升级到 **MiNote Workshop** 时，应用会沿用原来的笔记库、设置和登录会话。

### 小米云日历

手机在「小米日历」账户下创建的日程可通过小米云同步。第三方应用接入日历需要单独申请并获得 `2001` 权限。本应用当前使用笔记网页登录，同步笔记和待办。 [小米云服务手册](https://i.mi.com/guide/zh-CN/xiaomicloud/overview) · [开放数据接口权限](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1518) · [接入指南](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1512)

## 开发与构建

使用 Flutter 3.47 系列和 Dart 3.13。Windows 需要 Visual Studio C++ 桌面生成工具和 Microsoft Edge WebView2 运行时。macOS 需要 Xcode。Linux 需要 Flutter 桌面开发工具、GTK、WebKitGTK 4.1 和 libsoup 3 开发包。系统 WebView 的依赖说明见 [desktop_webview_window](https://pub.dev/packages/desktop_webview_window) 。

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

在对应系统上运行 `flutter build windows --release`、`flutter build macos --release` 或 `flutter build linux --release`。Windows 构建目录是 `build/windows/x64/runner/Release`，macOS 是 `build/macos/Build/Products/Release`，Linux x64 是 `build/linux/x64/release/bundle`。

GitHub Actions 中可手动运行 `MiNote Workshop desktop builds`，在三个系统上执行分析、测试和 Release 构建，并上传各自的归档包。

`lib/ui/` 是 Flutter 主界面，组件使用 Forui，正文使用 Flutter Quill。`lib/notes/` 管理 SQLite 笔记、偏好和同步队列，`lib/cloud/` 管理会话、云端版本和格式转换。SQLite 查询使用后台 isolate 和全文索引。`MINOTE_DATA_DIR` 可以为开发验证指定独立数据目录。 [Forui](https://forui.dev/) · [Flutter Quill](https://pub.dev/packages/flutter_quill)

设计调研参考了独立登录会话、富媒体保护和 HyperOS 的视觉层次。 [MiNote Lite 源码](https://github.com/LweiH219/MiNote_Lite/tree/e43fdb7d087daf9e2bae020de837c766f35f399f/electron/main/micloud) · [小米 HyperOS](https://www.mi.com/global/hyperos)
