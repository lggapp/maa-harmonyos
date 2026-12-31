# 鸿蒙输入层改造：uitest → uinput

分支 `feat/harmonyos-uinput`：`2c8b6471`（改造）+ `56442465`（测试修正），补丁 `0001` / `0002`。
**已在 Linux x64 真实编译并跑完 47 项测试，全绿。**

## 为什么改

`uitest uiInput` 只提供 click / swipe / keyEvent / text 这类"一步到位"的语义，没有独立的按下、抬起原语。框架里 `TouchDown` / `TouchMove` / `TouchUp` / `KeyDown` / `KeyUp` 因此无处分发，`LongPress` 与 `LongPressKey` 被 `ControllerAgent` 直接降级成单击。

设备侧的 `uinput` 提供完整原语：`-T -d/-m/-u`、`-T -g`、`-K -d/-u`、`-i` 事件间隔。环境要求只有"hdc 连上 + 进入 hdc shell"，不需要 root。

## 改了什么

| 文件 | 改动 |
|---|---|
| `source/MaaHarmonyOSControlUnit/Input/HdcShellInput.h` | 增加触摸槽、按键槽与计时状态；`run_ui_input` 更名 `run_command` |
| `source/MaaHarmonyOSControlUnit/Input/HdcShellInput.cpp` | 全部输入命令改走 `uinput`；实现 down/move/up 与 key_down/key_up |
| `test/harmonyos_test/fake_hdc.cpp` | 桩增加 `uinput ` 分支，返回 `No Error` |
| `test/harmonyos_test/main_fake.cpp` | `test_input` 断言改为 uinput 序列，触摸三段式改为期望成功 |
| `test/harmonyos_test/main_unit.cpp` | 特性断言与 down/move 记账语义同步 |
| `test/harmonyos_test/main_pipeline.cpp` | LongPress / LongPressKey / Swipe / ClickKey 断言同步，能力矩阵重排 |

## 行为对照

| 框架动作 | 改造前 | 改造后下发的命令 |
|---|---|---|
| Click | `uitest uiInput click x y` | `uinput -T -c x y` |
| LongPress | 降级为 Click | `uinput -T -d x y -i <hold> -u x y` |
| Swipe | `uitest uiInput swipe … <velocity>` | `uinput -T -m x1 y1 x2 y2 <hold>` |
| TouchDown/Move/Up | 全部 false | 单指可用，抬起时压成一条命令 |
| LongPressKey | 降级为 ClickKey | `uinput -K -d k -i <hold> -u k` |
| ClickKey | `uitest uiInput keyEvent k` | 框架拆成 down → 50ms → up |
| KeyDown/KeyUp | 全部 false | 单键可用 |
| InputText | `uitest uiInput text …` | 不变（`uinput -K -t` 只支持 ASCII，保留原路径以保住中文） |
| MultiSwipe | false | 单条等价单指可跑；多 contact 在 down 处直接报错 |

`get_features()` 现在返回 `UseMouseDownAndUpInsteadOfClick | UseKeyboardDownAndUpInsteadOfClick`，框架据此用 down → 保持 → up 合成 click 与 long_press。

## 设计约束

设备端每次 `uinput` 调用是独立进程，虚拟输入设备随进程退出销毁，跨进程维持按下状态不可靠。所以按下/抬起采用"先记账、抬起时一次性提交"：

- 当次 down→up 期间没有 move 且时长 < 300 ms → 提交 `-T -c`
- 有 move → 提交 `-T -m`，起点为按下点，终点为最后 move 点
- 没有 move 但时长 ≥ 300 ms → 提交 `-T -d … -i <时长> -u …`

副作用：框架的 `handle_long_press` 会在主机侧先 sleep 一个 duration，设备端再按 duration 保持，长按的实际墙钟耗时约为两倍 duration。语义正确，只是慢。

多段 Swipe（`end` 有多个点）只提交起点到最后一个终点，中间点被丢弃，属于直线近似。

## 编译与测试验证（Linux x64，2026-12-30）

不用系统 GCC 11 硬扛，改走 MaaDeps 自带的 clang + libc++ 交叉工具链，cmake 用 `pip install "cmake>=3.28"` 装到 4.5.2。

```
configure:  cmake --preset "NinjaMulti Linux x64" -DMAADEPS_TRIPLET=maa-x64-linux \
              -DWITH_LINUX_CONTROLLER=OFF -DWITH_BROWSER_CONTROLLER=OFF \
              -DWITH_IOS_CONTROLLER=OFF -DBUILD_HARMONYOS_TEST=ON
build:      cmake --build build --preset "NinjaMulti Linux x64 - RelWithDebInfo" --parallel 2
test:       ctest --test-dir build -C RelWithDebInfo -j 2
结果:       100% tests passed, 0 tests failed out of 47
```

踩到的坑（对 Windows 构建同样有参考价值）：

1. `maadeps-download.py` 走 `api.github.com` 拉 release 元数据，无 token 直接 403 并无限重试。绕法是直接下载 release 直链 `MaaDeps-x64-linux.tar.xz`（223 MB）解压到 `source/MaaUtils/MaaDeps`，里面有 `cmake/maa-x64-linux-toolchain.cmake`。
2. `WITH_LINUX_CONTROLLER` 要 PipeWire、`WITH_BROWSER_CONTROLLER` 要 IXWebSocket 子模块、`WITH_IOS_CONTROLLER` 要 XDeviceBridge。只验证鸿蒙时三个全关，configure 一次过。
3. **首次真编就抓到一个硬错误**：`main_fake.cpp` 的 `test_input` 末尾缺右花括号，导致其后的测试函数全部编不出来。纯静态检查发现不了这种问题。

## 测试确认的实际行为

pipeline 用例跑真任务链，抓下来的命令：

| 场景 | 实际下发 |
|---|---|
| LongPress 1500ms | `uinput -T -d 564 1222 -i 1500 -u 564 1222` |
| LongPressKey(4) | `uinput -K -d 2 -i 1500 -u 2`（Android 4 → 鸿蒙 2） |
| ClickKey(4) | 框架拆成 `uinput -K -d 2 -i 50 -u 2` |
| Swipe | `uinput -T -m 564 1802 564 705 <hold>` |
| down → move → up | 合并成一条 `-T -m` |
| touch_down(1, …) 多指 | 拒绝，返回 false |

两个需要单独说明的边界：

- **MultiSwipe**：单条 `swipes` 等价普通单指滑动，能跑通；多条并发时框架会给第 2、3 指分配 contact 1/2，单元在 `touch_down` 直接返回 false 并打日志，不会静默变串行。
- **Swipe(only_hover)**：hdc 一次调用一个进程，无法表达"只移动不按下"，单元层不下发命令，框架记为跳过、不产生可失败动作。MAA 的鸿蒙路径不使用 hover。

## 真机实测顺序

1. `hdc shell uinput -?` —— 确认工具存在且能打印帮助
2. `hdc shell uinput -T -c 500 1200` —— 确认触摸注入被前台窗口接受
3. 若第 2 步无反应（PC 无触摸屏时可能），改试 `uinput -M -m 500 1200` + `uinput -M -c 0`
4. 应用是否全屏、是否接收系统级注入，需要在鸿蒙电脑的全屏窗口上实测确认
