# scoop-hmos

用 Scoop 编写的 HarmonyOS 工程工具，面向 macOS、Linux 和 Windows。它创建 `native-app` 工程，通过 Hvigor 构建 HAP，用 HDC 安装并启动应用。模板嵌入可执行文件。默认计数器使用 ArkTS 和 NAPI。手机、平板与 2in1 桌面可使用 Scoop UI 宿主。

## 从源码运行

Scoop `0.1.0-alpha.7` 自带同名命令，会优先运行工具链内的版本，并拒绝安装同名子命令。在本仓库根目录执行以下命令，可以直接使用这里的实现。

```sh
scoop build . --release -o target/scoop-hmos
hmos="$PWD/target/scoop-hmos"
"$hmos" new ../counter --group dev.example
"$hmos" generate ../counter
```

在 Linux 上请使用 x86_64 工具链。当前 registry 中的 `scoop.cli` 和 `scoop.json` 0.1.1 均未声明 Linux ARM64 支持。这项限制只影响运行子命令的主机，应用仍构建为 HarmonyOS ARM64。

创建工程不需要 HarmonyOS SDK。若已安装 HarmonyOS Command Line Tools，准备好 Scoop 目标资源后即可构建。也可以在创建工程前设置 `SCOOP_HMOS_HOME`，让 IDE 读取记录在本机配置中的路径。

```sh
scoop-install target add aarch64-unknown-linux-ohos
export SCOOP_HMOS_HOME=/path/to/command-line-tools
"$hmos" build ../counter --profile release --no-sign
"$hmos" run ../counter --no-sign --device 127.0.0.1:5555
```

Windows 的主命令为 `sco`。在 PowerShell 中用 `sco build . --release -o target/scoop-hmos.exe` 构建，再用 `.\target\scoop-hmos.exe` 运行。工具目录可设置为 `$env:SCOOP_HMOS_HOME = 'E:\command-line-tools'`。

## 安装为子命令

使用未自带 `hmos` 的工具链时，在本仓库运行 `scoop install --path .`。子命令将安装在 `$SCOOP_HOME/commands`，默认是 `~/.scoop/commands`。运行 `scoop hmos --help` 查看用法，运行 `scoop uninstall scoop:scoop-hmos` 卸载。Windows 使用 `sco hmos`。

下文使用安装后的命令名。从源码运行时，将 `scoop hmos` 换成上面的 `"$hmos"`。

## 命令

| 命令 | 行为 |
| --- | --- |
| `new <path> --group <group> [--name <name>] [--bundle-id <id>] [--template counter\|ui\|desktop] [--label text] [--icon path]` | 在不存在的目录创建应用。默认用目录名作为 Cone 名，用 `<group>.<name>` 作为 bundleName。 |
| `generate [input] [--project-dir path]` | 调用 PM 选择唯一的 native-app 成员，仅更新 `scoop.generated.ts`。 |
| `build [input] [--profile debug\|release] [--no-sign]` | 默认 debug。运行 OHPM 和 Hvigor，成功后最后一行给出本次实际生成的 HAP 路径。 |
| `run [input] [--profile debug\|release] [--no-sign] [--device id]` | 先构建，再用 HDC 安装和启动。缺省时须有且仅有一台设备在线。 |

`input` 可用成员目录或 `Cone.toml` 路径，省略时从当前目录选择。后三个命令均支持 `--project-dir`，相对路径以成员目录为基准，默认 `hmos`。

HarmonyOS 的 bundleName 长度为 7 到 127 个 ASCII 字符，至少两段，每段以字母开头，只含字母、数字或下划线。Cone 名中可用连字符，遇到这种情况请显式给出 bundleName。

```sh
scoop hmos new hello-ui --group dev.example --bundle-id dev.example.hello --template ui
scoop hmos build hello-ui --profile release --no-sign
```

`--no-sign` 通过 Hvigor 的 `enableSignTask=false` 生成 unsigned HAP。普通构建沿用工程里的签名配置。真机请按 DevEco 的开发签名流程配置证书。HDC 安装或启动返回失败文本时，命令会报错退出，即使 HDC 进程的退出码为零。

## 工程和工具设置

模板使用 HarmonyOS API 26，`compatibleSdkVersion` 为 `26.0.0`，`targetSdkVersion` 为 `26.0.1`。命令行使用配套 Node 直接执行 OHPM 和 Hvigor 的 JS 入口。可用 `DEVECO_SDK_HOME` 覆盖工具根下的 `sdk`，用 `JAVA_HOME` 覆盖配套 JRE。部分 Hvigor 版本会拒绝非 ASCII 工程路径并报 `00306003`，构建时建议选择纯英文路径。

`new` 将工具位置写入 Git 忽略的 `hmos/scoop.local.json`，共享文件只记录到清单的相对路径。环境变量优先于本机配置。换机器或移动工具后可以更新该文件。

| 字段 | 环境变量 | 用途 |
| --- | --- | --- |
| `scoopExecutable` | `SCOOP_EXECUTABLE` | Scoop 驱动，主命令也会传入 `SCOOP_DRIVER` |
| `scoopSysroot` | `SCOOP_SYSROOT` | 目标资源和公开头文件 |
| `scoopHmosExecutable` | `SCOOP_HMOS_EXECUTABLE` | Hvigor 回调的子命令 |
| `commandLineTools` | `SCOOP_HMOS_HOME` | Command Line Tools 根目录 |
| `llvmPrefix` | `LLVM_SYS_221_PREFIX` | 开发安装的 LLVM |

应用源码、宿主、资源、签名和 Hvigor 接入文件由开发者维护。已有工程需提供 `default` product 与 target、`entry` 模块、`AppScope/app.json5`、构建清单、模块清单、`AppApi.h` 和 CMake 脚本。参考 [模块插件入口](templates/common/hmos/entry/hvigorfile.ts)。

每次构建都会先运行 `default@BuildScoop`，通过内部命令 `hvigor-library` 将实际 SDK 的 native sysroot 传给 `scoop build`。产物按模式存放在 `entry/.scoop/<profile>`，动态库输出到 `entry/libs/arm64-v8a/libscoop_app.so`。Scoop 负责增量构建。失败会中断 Hvigor，阻止打包或安装旧产物。

## 模板和桌面宿主

| 模板 | 设备 | 应用入口 |
| --- | --- | --- |
| [counter](templates/counter) | phone、tablet | ArkTS 计数器通过 NAPI 调用 Scoop 共享库。 |
| [ui](templates/ui) | phone、tablet | Scoop UI、shadcn 主题和 XComponent。默认保留触摸接触事件。 |
| `desktop` | 2in1 | 复用 UI 宿主，支持浮窗、分屏、全屏和系统标题栏。显式启用单点触摸转鼠标。 |

```sh
scoop hmos new notes --group dev.example --template desktop --label "我的笔记"
scoop hmos build notes --profile release --no-sign
```

`--label` 默认使用 Cone 名，`--icon path/to/icon.png` 接受 PNG 或 SVG。模板默认不申请权限。需要系统打印、联网、触觉反馈时，分别在 `new` 命令中添加 `--print`、`--internet`、`--vibrate`。已有工程可修改 `entry/src/main/module.json5`。后续启用打印时，还需用 [系统打印实现](templates/ui/hmos/entry/src/main/ets/HostPrint.ets) 替换 `entry/src/main/ets/HostPrint.ets`。打开或保存单个文件可通过系统选择器完成，无需为父目录申请写入权限。

`--extended-title` 仅用于 `desktop`，在页面加载完成后隐藏系统标题栏，保留系统按钮、拖动和双击手势。运行期间可用 `Window.setFrame` 切换。通过 `Window.frameMetrics` 读取逻辑坐标中的 `systemButtonArea`，并在 `WindowEvent.FrameChanged` 后更新布局。设备暂未返回按钮尺寸时该区域为 `None`，应用应保留适当的初始间距。放映用 `Window.requestFullscreen(true)`，退出放映用 `false`。宿主只还原自身改变的窗口状态，实际状态由 `Window.isFullscreen` 报告。

### 复用 UI 宿主

`ui` 和 `desktop` 使用同一套 [ArkTS、C++](templates/ui/hmos/entry/src/main) 和 [Scoop 宿主](templates/ui/src/host.scoop.in)。保留生成的 `hmos/` 与 `src/host.scoop`，用自己的 [AppScene](templates/ui/src/app.scoop.in) 替换 `src/app.scoop`。现有项目也可在构建目录用 `new` 生成这些文件再叠加应用资源，`--group` 对应 Scoop 包名。不要单独混用旧版 `AppApi.h` 或 `host.scoop`。

- `AppScene()` 在连接时创建。提供 `content` 作为 `ApplicationHandler`（示例使用 `UiHost`），实现 `configure(language: String, dark: Boolean, rtl: Boolean)` 处理配置变化，在 `close()` 中关闭 UI、字体等资源。
- `SceneConnected` 提供系统交付的 `Window`。宿主事先安装服务，随后绑定可替换的原生表面。窗口的实际关闭由 UIAbility 管理。收到 `WindowEvent.CloseRequested` 或 `ApplicationEvent.ExitRequested` 后，应用可确认是否保存。取消时保留窗口，接受时调用 `active.requestExit()`。
- 与 XComponent 同尺寸、同原点的外层 Stack 接收鼠标和滚轮事件。原生 XComponent 可能跳过自身的 ArkTS 鼠标回调。宿主按 ArkUI 枚举名称转换动作和按键编号，直接传递组件内的 vp 坐标。迁移已有项目时请同时更新这两个事件绑定和枚举转换函数。
- Ctrl 加字母或数字在输入法前处理，其余按键由输入法先处理。不要在应用内再合成触摸鼠标事件或重复提交键盘文本。
- 事件处理已经位于 `attachHarmonyWindow` 管理的异步根中。用 `currentApplicationScope().launch` 启动子任务，并在关闭时取消。嵌套运行 `eventLoop().run` 会导致启动失败。
- 异步启动、事件循环及清理失败会在页面显示占位提示。使用 `hdc shell hilog -T ScoopScene` 查看阶段、错误类别及可用的系统错误码。宿主不把异常原文、文档数据或文件路径放入公共日志。

### 系统交互

通过 `scoop.window.*` 使用下列接口。每个 UIAbility 同时接受一个系统请求。保存返回的会话，按 ID 匹配完成事件，收到事件后再发起下一次操作。窗口关闭和用户取消都会结束待处理的会话，迟到的答复会被忽略。

| 操作 | 完成事件和结果 |
| --- | --- |
| `active.openFile`、`openFiles`、`saveFile`、`selectDirectory` | `FileDialogCompleted(id)`，读会话的 `result` 区分 `Accepted`、`Cancelled`、`Failed`。支持扩展名、初始目录和建议文件名。选择器不支持自定义标题。 |
| `active.createMenu()`、`window.showPopup(menu, placement)` | `PopupCompleted(id, result)`，支持指针或矩形锚点、普通动作、单选和复选标记。禁用项不可选。仅支持平面菜单。使用完毕调用 `menu.close()`。 |
| `window.printPdf(bytes)` | `PrintCompleted(id, result)`，`Presented` 表示系统已接收 PDF 并打开预览。实际打印由系统管理，任务结束后释放缓存文件。需要 `ohos.permission.PRINT`。 |

```scoop
val dialog = active.openFile(
    DialogTarget.Owner(window),
    OpenFileOptions(types = FileTypes.Extensions(["txt", "md"]))
)
```

选择器返回获授权的路径，授权不延伸到父目录。保存选择器可能先创建空文件，应用仍须写入内容。对单文件授权的目标应先完成序列化，再用 `scoop.platform.fs` 的 `Path.replaceInPlace`，设定可接受的备份上限并处理恢复失败。这种写入不具备原子性。在应用自己可写的目录，可根据文件系统能力使用 `Path.writeAtomically`。手动取消会话后，系统选择器可能仍需用户关闭。

## 验证

```sh
scoop fmt . --check
scoop check . --release
scoop check . --tests --release
scoop test . --release
scoop build . --release -o target/scoop-hmos
python3 tests/cli.py
node --test tests/services.mjs
scoop pm package . --check
```

Cone 测试使用真实 PM。Node 26 测试用模拟系统接口执行模板中的 ArkTS 服务代码，覆盖选择器、取消、窗口还原和打印缓存清理。Python 测试在 macOS 和 Linux 用本地子进程模拟 SDK 及 HDC，检查参数、失败退出和安装顺序。实际打包与设备运行使用前面的 `build` 和 `run` 命令。

## CI 与发布

推送到 `main` 或提交 PR 时，[CI](.github/workflows/ci.yml) 使用最新正式提供的 Scoop 工具链检查格式、编译、运行测试并验证源码包。在 Linux、macOS 和 Windows 上运行 Cone 测试，并用新编译的 `scoop-hmos` 生成和更新三种模板。Linux 与 macOS 还会用模拟工具检查 OHPM、Hvigor 和 HDC 的调用。

[Release](.github/workflows/release.yml) 复用 CI，校验标签与 `Cone.toml` 的组、包名及版本一致，并使用同一次构建的 `registry-candidate` 发布到 Scoop Registry。

1. 在 [Actions 的 Release 页面](https://github.com/scoop-lang/scoop-hmos/actions/workflows/release.yml) 选择分支并手动输入 `scoop/scoop-hmos/v0.1.1` 这样的标签。手动运行只在模拟 S3 中预演上传和重试，不写入 R2。
2. 确认 [Actions 变量](https://github.com/scoop-lang/scoop-hmos/settings/variables/actions) 中的 `R2_ENDPOINT_URL`、`R2_BUCKET_NAME` 指向 Registry，并在 [Actions secrets](https://github.com/scoop-lang/scoop-hmos/settings/secrets/actions) 中填写 `R2_ACCESS_KEY_ID` 和 `R2_SECRET_ACCESS_KEY`。空值或 `REPLACE_ME` 会阻止发布。
3. 仅在准备正式发布时，给验证过的提交打上与清单匹配的标签并推送。推送标签会触发实际上传，更新包索引和搜索目录。

```sh
git tag scoop/scoop-hmos/v0.1.1
git push origin refs/tags/scoop/scoop-hmos/v0.1.1
```
