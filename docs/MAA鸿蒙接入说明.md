# MAA 接入鸿蒙（hdc + uinput）：改动与 Windows ARM64 构建

## 一、这次改了什么

MAA 里原本就有 `MaaFwController`（`src/MaaCore/Controller/`），通过 `LibraryHolder` 在运行时用 `dlopen/LoadLibrary` 加载 MaaFramework 的控制单元 DLL。所以接鸿蒙不是新写一套控制器，而是把鸿蒙这一个控制单元挂到已有分支上。

总共 11 个文件、约 75 行（core 侧 3 个，界面侧 8 个）：

| 文件 | 改动 |
|---|---|
| `Controller/MaaFwController.h` | `ControlUnitType` 枚举增加 `MaaHarmonyOSControlUnit` |
| `Controller/MaaFwController.cpp` | 新增 case，按 **6 参签名** 调用 `MaaHarmonyOSControlUnitCreate` |
| `Config/GeneralConfig.cpp` | `config.json` 的 `connection` 项支持 `extras` 字段 |
| `Constants/Enums/TouchMode.cs` | 枚举补 `MaaFw = 7` |
| `Extensions/TouchModeExtensions.cs` | 映射到 core 认的字符串 `"MaaFw"` |
| `ViewModels/UserControl/Settings/ConnectSettingsUserControlModel.cs` | 触控模式下拉增加一项 |
| `Res/Localizations/*.xaml` ×5 | `Connection.TouchMode.MaaFw` 文案 |

三个点值得说明：

1. **枚举名必须叫 `MaaHarmonyOSControlUnit`。** 库名不是写死的，而是 `json::value(control_unit_type).as_string()` 序列化出来的，然后拼成 `MaaHarmonyOSControlUnit.dll` 去加载。名字差一个字母就 `LoadLibrary failed`。

2. **鸿蒙的 Create 是 6 个参数，Linux/AndroidNative 是 1 个。** 签名取自 `MaaFramework/include/MaaControlUnit/HarmonyOSControlUnitAPI.h`：

   ```cpp
   MaaHarmonyOSControlUnitCreate(
       const char* hdc_path,        // hdc.exe 路径
       const char* hdc_serial,      // 设备序列号或 ip:port
       MaaHarmonyOSScreencapMethod, // 截图方式位掩码，1 = SnapshotDisplayAndRecv
       MaaHarmonyOSInputMethod,     // 输入方式位掩码，1 = HdcShell
       const char* config,          // 整个 extras 的 JSON 串
       const char* agent_path);     // 端侧 Agent 路径，纯 hdc 方案留空
   ```

3. **原版 MAA 只能靠 `AsstSetConnectionExtras()` 传控制单元参数，而 GUI 里只有 MuMu / 雷电两个写死的调用点。** 所以顺手让 `resource/config.json` 也能读 `extras`，否则普通用户没有任何入口能指定 `control_unit`。

4. **界面原本连 `MaaFw` 这个选项都没有。** core 的 `Assistant::set_instance_option` 早就能认字符串 `"MaaFw"`，
   但 GUI 的 `TouchMode` 枚举里只有 MiniTouch / MaaTouch / Adb / ModAvd / WSA，下拉列表也没有这一项，
   所以改完 core 也只能靠手改 JSON 才用得上。补上枚举值、`ToCustomString` 映射和下拉项之后，
   界面上「触控模式」里会多出一个 `MaaFw 控制单元（鸿蒙 HDC + uinput）`。

补丁：`0001-feat-harmonyos-MaaHarmonyOSControlUnit-config.json-e.patch`、`0002-feat-gui-MaaFw-touch-mode.patch`，基于 MAA 当前 `dev` 分支，`git am` 即可。

## 二、构建环境：为什么必须是 VS 2026

`CMakePresets.json` 里 Windows 预设的生成器写死为：

```json
"generator": "Visual Studio 18 2026"
```

VS 2022 是 17，装它会在 configure 阶段直接报找不到生成器。CI 用的 `windows-2025-vs2026` runner 也是这个原因。

需要的东西：

| 组件 | 版本 | 用途 |
|---|---|---|
| Visual Studio 2026 | 18.x，x64 版即可（ARM 机器上走 x64 模拟） | 编译器 |
| MSVC ARM64 生成工具 | v143 / v144 | 编 ARM64 目标 |
| Windows 11 SDK | 10.0.26100 | CI 里 `-DCMAKE_SYSTEM_VERSION` 就写这个 |
| CMake | ≥ 3.28 | MAA 的 `cmake_minimum_required` |
| Python 3 | 任意 | `maadeps-download.py` |
| .NET SDK | 10.0.302 | 只编 WPF 界面时需要 |

依赖不用自己攒：`python tools/maadeps-download.py arm64-windows` 会从 MaaDeps 拉 `maa-arm64-windows` 的预编译包（OpenCV、onnxruntime 等），官方 CI 就是这么干的。

两台仓库的 ARM64 支持都是现成的，不是硬啃：

- MaaFramework：`MSVC 2022 ARM` 预设，CI 矩阵 `arch: [x86_64, aarch64]`
- MAA：`windows-publish-arm64` 预设，CI 矩阵 `arch: [arm64, x64]`，产出 `MAA-*-win-arm64.zip`

## 三、构建

### 一键脚本

把 `MaaFramework` 和 `MaaAssistantArknights` 放在同一父目录，然后把 `build-win-arm64.ps1` 放进去执行：

```powershell
.\build-win-arm64.ps1              # 完整：framework + MAA + WPF
.\build-win-arm64.ps1 -SkipGui     # 不要界面
.\build-win-arm64.ps1 -SkipFramework  # 复用已有 framework 产物
```

脚本做五件事：环境检查（架构 / cmake 版本 / VS 版本 / ARM64 工具集）→ 编 MaaFramework → 编 MAA → 拷 `MaaHarmonyOSControlUnit.dll` 进 `install` → 用 `dumpbin` 校验两个 DLL 是不是 ARM64、依赖是否齐。

### 手打命令

MaaFramework（先编，因为 MAA 只加载它的 DLL，不链接它）：

```powershell
cd MaaFramework
git submodule update --init --remote --depth 1 source/MaaUtils
python tools\maadeps-download.py arm64-windows
cmake --preset "MSVC 2022 ARM" -DMAADEPS_TRIPLET=maa-arm64-windows -DCMAKE_SYSTEM_VERSION=10.0.26100.0
cmake --build build --preset "MSVC 2022 ARM - RelWithDebInfo" --parallel
```

MAA：

```powershell
cd ..\MaaAssistantArknights
git submodule update --init --remote --depth 1 src/MaaUtils
git submodule update --init --remote --depth 1 3rdparty/EmulatorExtras
python tools\maadeps-download.py arm64-windows
cmake -B build --preset windows-publish-arm64
cmake --build build --preset windows-publish-arm64 --parallel
cmake --build build --target MAA.Updater --config RelWithDebInfo --parallel
cmake --install build --config RelWithDebInfo

echo '{"sdk":{"version":"10.0.302","rollForward":"disable"}}' > global.json
dotnet publish src\MaaWpfGui\MaaWpfGui.csproj -c Release -p:Platform=ARM64 -o install

copy ..\MaaFramework\build\bin\RelWithDebInfo\MaaHarmonyOSControlUnit.dll install\
```

最后一行路径按实际 build 输出目录调整（VS 多配置生成器一般落在 `build\bin\<Config>`）。

> 注意：官方 CI 从 MaaFramework release 里只拷 `*Win32ControlUnit*`，**没有**鸿蒙控制单元。所以官方的 `MAA-*-win-arm64.zip` 即使能在鸿蒙电脑上跑，也连不上鸿蒙设备——必须自己编 framework 并把这一个 DLL 放进去。

## 四、鸿蒙侧配置

`resource/config.json` 的 `connection` 数组里加一项，`configName` 必须是 `MaaFw`（`MaaFwController::connect` 里写死取 `Config.get_adb_cfg("MaaFw")`）：

```json
"connection": [
  { "configName": "General", "...": "已有内容不用动" },
  {
    "configName": "MaaFw",
    "extras": {
      "control_unit": "MaaHarmonyOSControlUnit",
      "hdc_path": "C:\\Program Files\\Huawei\\DevEco Studio\\sdk\\default\\openharmony\\toolchains\\hdc.exe",
      "hdc_serial": "FMR0223C13000649",
      "screencap_methods": 1,
      "input_methods": 1
    }
  }
]
```

- `hdc_path`：DevEco Studio 自带；新版 SDK 也可能在 `%LOCALAPPDATA%\OpenHarmony\Sdk\<版本>\toolchains\hdc.exe`。先用 `hdc list targets` 确认能列设备。
- `hdc_serial`：`hdc list targets` 输出的那一列。USB 直连是设备序列号，无线调试是 `ip:port`。
- 两个 `_methods` 都填 `1`（`SnapshotDisplayAndRecv` / `HdcShell`）。截图想加兜底就填 `3`（两个方式都开，优先前者）。

然后在 MAA 界面里 `设置 → 连接设置 → 触控模式` 选成 **MaaFw 控制单元（鸿蒙 HDC + uinput）**。
原版界面没有这一项，`0002` 补丁补的就是它；本包里的源码已经带上。

## 五、跑通验证顺序

1. `hdc list targets` 能看到设备
2. `hdc shell uinput -T -c 500 500`（随便点一下，看设备有没有反应）——这一步通，说明 uinput 权限没问题，不需要 root
3. MAA 日志里出现 `Creating MaaHarmonyOSControlUnit` 且 `hdc_path` / `hdc_serial` 的值正确
4. 出现 `LoadLibrary` / `MaaHarmonyOSControlUnitCreate function not found` 就是 DLL 没放对或架构不对
5. 截图能出图（日志有 screencap 耗时）→ 再点「开始唤醒」

## 六、已知限制

- **带暂停的滑动会退化成普通拖拽。** MAA 的 `swipe_with_pause` 要在滑动中途按键触发暂停，而 hdc 的执行模型是「一条 shell 命令一个进程」，`uinput -T -d/-m/-u` 分三次调用时虚拟输入设备随进程退出就销毁了，按下的状态保不住。所以输入层做的是「记账 + 抬起时用 `-T -g` 一次性重放整段拖拽」，结果正确，但中途插入按键的时机没了。
- **ESC 键码可能不对。** `press_esc` 在 Android 上用 111，鸿蒙的键码表不一定相同，需要按设备实测再定。
- **多指点击暂不支持**（`contact` 1/2 直接返回 false），`uinput -T -m` 的三指语法是留的口子，没实现。
- **画面必须是全屏的游戏渲染**。窗口化、悬浮窗、分屏下截图会带边框，MAA 的模板匹配会全线偏移。

## 七、关于编译验证

这套改动在 Linux 上只做了 C++ 语法与类型层面的校验（用 stub 编译新增的 case 和 config 解析段），**没有产出过 Windows 二进制**：ARM64 Windows 目标需要 MSVC + Windows SDK，Linux 上没有，libclang 交叉编译也过不去 MSVC ABI 的预编译依赖。真正的编译验证要在上面那套 Windows ARM64 环境里跑一次。

被依赖的那一侧已经验过了：MaaFramework 的 uinput 改造在 Linux x64 用 MaaDeps 的 clang + libc++ 真编了一遍，`ctest` 47 项全过（含 LongPress 真按住、ClickKey 拆 50ms、多指拒绝）。所以 MAA 这边剩下的是两处枚举与分支的接线，风险集中在 DLL 能否被 `LoadLibrary` 找到、`MaaHarmonyOSControlUnitCreate` 符号能否解析——这两点脚本里的 `dumpbin` 校验能直接看出来。
