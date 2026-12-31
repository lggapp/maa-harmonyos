# MAA 鸿蒙完整包（源码 + 环境 + 脚本）

内含**已改好的源码**，不需要再打补丁，解压即可编。

```
maa-harmonyos-full/
├── MaaFramework/            已改：鸿蒙输入层 uitest → uinput，47 项测试通过
├── MaaAssistantArknights/   已改：接入 MaaHarmonyOSControlUnit + config.json extras
├── environment/             VS 组件清单、环境安装与核对脚本
├── scripts/                 编译脚本、依赖直链下载脚本
├── patches/                 改动以补丁形式留档（回退或对比用，正常流程不用）
└── docs/                    改造说明、接入说明
```

## 四步

```powershell
# 1. 装环境（VS 2026 必须手动装，见 environment\README.md）
.\environment\install-env.ps1

# 2. 拉依赖（两个仓库各一份，约 246 MB）
.\scripts\download-maadeps.ps1 -RepoDir .\MaaFramework -DepsPath source/MaaUtils/MaaDeps
.\scripts\download-maadeps.ps1 -RepoDir .\MaaAssistantArknights -DepsPath src/MaaUtils/MaaDeps

# 3. 编译（会跳过已下好的依赖）
.\scripts\build-win-arm64.ps1

# 4. 连设备：编辑 MaaAssistantArknights\resource\config.json
#    在 connection 数组加 { "configName": "MaaFw", "extras": { ... } }
#    MAA 界面触控模式选「MaaFw」
```

第 2 步也可以省略——`build-win-arm64.ps1` 默认会自己补依赖，单独跑只是为了先看到进度。

## 在 GitHub Actions 上构建

不想装 VS 就走这条路：runner 镜像 `windows-2025-vs2026` 自带 VS 2026，省掉最难的那一步。

```bash
git init && git add -A && git commit -m "MAA harmonyos"
git remote add origin git@github.com:<you>/<repo>.git && git push -u origin main
```

推上去后 `.github/workflows/build-harmonyos-arm64.yml` 自动跑，也可以在 Actions 页手动 `Run workflow`。产物在 run 页面的 artifact `MAA-harmonyos-win-arm64`。

流程要点：

1. 先编 MaaFramework（arm64），确认 `MaaHarmonyOSControlUnit.dll` 真的生成出来，否则直接红
2. 再编 MAA core 和 WPF 界面（`windows-publish-arm64` 预设，`-p:Platform=ARM64` 自包含发布）
3. 把 `MaaFramework/install/bin/*` 整目录并进 MAA 的 install——控制单元 dll 依赖 `MaaFramework.dll`
4. 打 zip 上传

依赖走 release 直链，不用 `GITHUB_TOKEN`，也不用官方那个会 403 重试的脚本。整轮 20–30 分钟。


## 和「纯脚本包」的区别

| | 本包 | 纯脚本包 |
|---|---|---|
| 源码 | 已含，约 393 MB | 由 `prepare.ps1` 按固定 commit 拉取 |
| 是否需要网络 | 只在拉依赖时 | clone + 拉依赖 |
| 打补丁 | 不需要 | 自动 |

## 环境硬要求

- **Visual Studio 2026**（18.x）：MAA 的 CMake 预设写死生成器 `Visual Studio 18 2026`，VS2022 会在 configure 阶段直接失败
- MSVC ARM64 生成工具 + Windows 11 SDK 10.0.26100
- CMake ≥ 3.28
- .NET SDK 10.0.302（仅编 WPF 界面）

`environment\install-env.ps1` 会逐条核对，缺什么直接点名。

## 验证状态

- MaaFramework 侧：Linux x64 真编译 + `ctest` **47/47 通过**（LongPress 实际按住 1500 ms、ClickKey 拆成 50 ms 短按、多指被拒绝）
- MAA 侧：3 处改动经语法与类型校验，Windows ARM64 二进制需要在上面这套环境里产出
- 两条都还没在真机上跑过明日方舟

## 已知限制

hdc 执行模型决定的，不是没写完：

1. 悬停（`only_hover`）无法表达，单元层不下发命令，框架记为跳过
2. 多指不可用，`touch_down(contact≥1)` 直接报错（不静默降级）
3. 长按墙钟约两倍 duration
4. 多段 swipe 退化成起点到终点的直线
5. 画面必须全屏游戏渲染，窗口化会导致模板匹配偏移

细节见 `docs/` 两份文档。
