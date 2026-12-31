#pragma once

#include <array>
#include <chrono>
#include <map>
#include <string>

#include "Common/Conf.h"
#include "General/HdcConnection.h"
#include "MaaFramework/MaaDef.h"

MAA_CTRL_UNIT_NS_BEGIN

// HarmonyOS 输入注入。
//
// 底层走设备的 `uinput` 工具，而不是 `uitest uiInput`：
//   - uitest 只提供 click/swipe/keyEvent/text 这类"一步到位"的语义，
//     没有独立的按下/抬起原语，于是 TouchDown/TouchMove/TouchUp、
//     KeyDown/KeyUp 以及真正的长按在框架层无处落地。
//   - uinput 提供 -T -d/-m/-u、-T -g、-K -d/-u、-i 间隔等原语，
//     可以在单条命令内表达"按下 → 保持 → 抬起"。
//
// 设备端每次 uinput 调用都是独立进程，虚拟输入设备随进程退出而销毁，
// 跨进程维持按下状态不可靠。因此本类把按下/抬起做成
// "先记账、抬起时一次性提交"：整段手势压缩成一条 uinput 命令。
//
// 限制：只支持单指（contact 0）。uinput 的 -T -m 多指格式是三指定长参数，
// 双指语义无法可靠表达，contact 1/2 一律返回 false。
class HdcShellInput
{
public:
    HdcShellInput(const HdcConnection& connection, MaaHarmonyOSInputMethod input_methods);

    MaaControllerFeature get_features() const;

    bool click(int x, int y);
    bool swipe(int x1, int y1, int x2, int y2, int duration);

    bool touch_down(int contact, int x, int y, int pressure);
    bool touch_move(int contact, int x, int y, int pressure);
    bool touch_up(int contact);

    bool click_key(int key);
    bool input_text(const std::string& text);

    bool key_down(int key);
    bool key_up(int key);

private:
    bool run_command(const std::string& command) const;

    struct TouchSlot
    {
        bool active = false;
        bool moved = false;
        int start_x = 0;
        int start_y = 0;
        int x = 0;
        int y = 0;
        std::chrono::steady_clock::time_point started { };
    };

    struct KeySlot
    {
        bool active = false;
        std::chrono::steady_clock::time_point started { };
    };

private:
    const HdcConnection& connection_;
    const MaaHarmonyOSInputMethod input_methods_;

    std::array<TouchSlot, 3> touches_ { };
    std::map<int, KeySlot> keys_;
};

MAA_CTRL_UNIT_NS_END
