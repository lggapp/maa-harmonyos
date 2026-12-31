# 编译环境

顺序：先装 Visual Studio，再跑 `install-env.ps1` 核对，最后进 `..\scripts\build-win-arm64.ps1`。

## 1. Visual Studio 2026（唯一不可替代的一步）

**必须 2026，不能是 2022。** 因为 MAA 的 `CMakePresets.json` 里 Windows 预设写死：

```json
"generator": "Visual Studio 18 2026"
```

VS2022 是 17，装它会在 `cmake --preset` 阶段直接报找不到生成器，一行代码都编不出来。

装法：

1. 下载 Visual Studio 2026 Community（x64 版；ARM 机器上用 x64 模拟运行是微软官方支持的用法）
2. 安装器里「更多」→「导入配置」→ 选本目录的 `vs-components.vsconfig`
3. 确认这几个在工作负载列表里：

| 组件 | 作用 |
|---|---|
| MSVC v143/v144 - C++ ARM64 生成工具 | 编 ARM64 目标，缺了只能出 x64 产物 |
| Windows 11 SDK 10.0.26100 | 构建脚本传 `CMAKE_SYSTEM_VERSION=10.0.26100.0` |
| 使用 C++ 的桌面开发 | CMake 集成与基础工具链 |
| C++ CMake 工具 | VS 自带的 cmake 可作为备用 |

## 2. 命令行工具

`install-env.ps1` 会用 winget 装：

```
Git.Git                Git
Kitware.CMake          CMake（必须 ≥ 3.28，两个仓库的 cmake_minimum_required 都是 3.28）
Python.Python.3.12     Python 3（仅官方依赖脚本需要，默认流程不依赖）
Microsoft.DotNet.SDK.10  .NET SDK（只在编 WPF 界面时需要，MAA 的 global.json 要 10.0.302）
```

不想让它自动装就加 `-CheckOnly`，只做检查不 winget。

## 3. 依赖库（不是环境，是构建输入）

`MaaDeps-arm64-windows` 由 `..\scripts\download-maadeps.ps1` 直链拉取（约 123 MB），不走官方 `maadeps-download.py`——那条路会撞 `api.github.com` 的 403 无限重试。

## 核对清单

跑 `install-env.ps1`，末尾会打印阻断项。全通过时输出：

```
可以开始构建：..\scripts\build-win-arm64.ps1
```
