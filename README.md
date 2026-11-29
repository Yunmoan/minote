# MiNote

面向 Windows、macOS 和 Linux 的桌面笔记客户端。可以直接编辑本机富文本笔记，也可以将小米云笔记拉到本机离线阅读。

## 快速开始

1. Windows 解压便携包，双击 `mi_note.exe`。同目录下的 DLL 和 `data` 文件夹需要随程序保留。
2. 点击「新建笔记」开始编辑。工具栏支持标题、粗体、斜体、下划线、列表、引用和勾选清单。笔记自动保存在本机，也可以用 `Ctrl / ⌘ + S` 立即保存。
3. 点击「拉取小米云」→「打开小米登录」，在小米官方窗口扫码或登录。笔记页加载后会自动拉取，也可以回到 MiNote 手动开始。
4. 在「云端笔记」查看缓存，或点击笔记右上方的「复制到本机」图标继续编辑。列表和正文可离线搜索。更多菜单支持导入 UTF-8 文本，笔记工具栏支持导出带格式的 Markdown。

`Ctrl / ⌘ + N` 新建笔记，`Ctrl / ⌘ + K` 或 `Ctrl / ⌘ + F` 搜索。界面跟随系统浅色和深色设置。

## 数据与同步

- 当前版本从小米云单向拉取。云笔记在桌面端为只读，复制到本机后可以编辑。常见的文本样式和勾选状态会保留。私密和端到端加密笔记会跳过，图片和录音用占位提示显示。
- 每次成功拉取会更新此设备的云端缓存。网络中断、取消或解析失败会保留上一份可用缓存。「更多操作」可清除本机云端缓存。
- 小米登录窗口使用应用自己的系统 WebView 会话。它按需打开，拉取完成后关闭。用户密码在小米官方页面输入。应用代码通过该页面已登录的会话读取笔记，应用数据库保存笔记文字、文件夹和导入时间。数据库为应用数据目录下的普通 SQLite 文件。
- 中国大陆入口为 `i.mi.com`。小米[公开授权权限](https://dev.mi.com/docs/passport/scopes/)未列出云笔记，本应用的适配层使用[网页版笔记](https://i.mi.com/note#/)当前的读取接口。小米页面或接口变更时可以单独更新 `lib/cloud/`。

## 开发与构建

使用 Flutter 3.47 系列和 Dart 3.13。Windows 需要 Visual Studio C++ 桌面生成工具和 Microsoft Edge WebView2 运行时。macOS 需要 Xcode。Linux 需要 Flutter 桌面开发工具、GTK、WebKitGTK 4.1 和 libsoup 3 开发包。系统 WebView 的依赖说明见 [desktop_webview_window](https://pub.dev/packages/desktop_webview_window) 。

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

在对应系统上运行 `flutter build windows --release`、`flutter build macos --release` 或 `flutter build linux --release`。Windows 构建目录是 `build/windows/x64/runner/Release`，macOS 是 `build/macos/Build/Products/Release`，Linux x64 是 `build/linux/x64/release/bundle`。

GitHub Actions 中可手动运行 `Desktop builds`，在三个系统上执行分析、测试和 Release 构建，并上传各自的归档包。

`lib/ui/` 是 Flutter 主界面，`lib/notes/` 是笔记模型和 SQLite 仓库，`lib/cloud/` 管理网页登录会话、分页和内容转换。SQLite 使用后台 isolate 和全文索引，启动只读取首屏笔记摘要。`MINOTE_DATA_DIR` 可以为开发验证指定独立数据目录。

设计调研参考了独立登录会话、富媒体保护和 HyperOS 的视觉层次。 [MiNote Lite 源码](https://github.com/LweiH219/MiNote_Lite/tree/e43fdb7d087daf9e2bae020de837c766f35f399f/electron/main/micloud) · [小米 HyperOS](https://www.mi.com/global/hyperos)
