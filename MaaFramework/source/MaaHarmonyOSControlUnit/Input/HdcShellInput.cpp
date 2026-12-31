#include "HdcShellInput.h"

#include <algorithm>
#include <cctype>
#include <format>

#include "Base/HdcOutput.h"
#include "HarmonyOSKeyMap.h"
#include "MaaUtils/Logger.h"

using namespace std::chrono_literals;

MAA_CTRL_UNIT_NS_BEGIN

namespace
{

constexpr auto kInputTimeout = 20s;

// 低于该时长的一次 down→up 视作点击，走更廉价的单击命令
constexpr int kTapThresholdMs = 300;
constexpr int kMinDurationMs = 1;
constexpr int kMaxDurationMs = 15000;

int clamp_ms(int64_t value)
{
    if (value < kMinDurationMs) {
        return kMinDurationMs;
    }
    if (value > kMaxDurationMs) {
        return kMaxDurationMs;
    }
    return static_cast<int>(value);
}

int64_t elapsed_ms(const std::chrono::steady_clock::time_point& started)
{
    return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - started).count();
}

} // namespace

HdcShellInput::HdcShellInput(const HdcConnection& connection, MaaHarmonyOSInputMethod input_methods)
    : connection_(connection)
    , input_methods_(input_methods)
{
}

MaaControllerFeature HdcShellInput::get_features() const
{
    // 有了按下/抬起原语后，框架会用 down → 保持 → up 合成 click 与 long_press，
    // 长按不再被降级成单击。
    return MaaControllerFeature_UseMouseDownAndUpInsteadOfClick | MaaControllerFeature_UseKeyboardDownAndUpInsteadOfClick;
}

bool HdcShellInput::run_command(const std::string& command) const
{
    if (input_methods_ != MaaHarmonyOSInputMethod_HdcShell) {
        LogError << "HdcShellInput requires exactly MaaHarmonyOSInputMethod_HdcShell" << VAR(input_methods_);
        return false;
    }

    std::string output;
    if (!connection_.run_shell(command, kInputTimeout, output)) {
        LogError << "HarmonyOS input command failed" << VAR(command);
        return false;
    }
    if (!hdc_output::input_ok(output)) {
        LogError << "HarmonyOS input command returned an error" << VAR(command) << VAR(output);
        return false;
    }
    return true;
}

bool HdcShellInput::click(int x, int y)
{
    LogInfo << VAR(x) << VAR(y);
    return run_command(std::format("uinput -T -c {} {}", x, y));
}

bool HdcShellInput::swipe(int x1, int y1, int x2, int y2, int duration)
{
    // uinput 的 smooth time 即整段移动耗时，直接对应框架的 duration
    const int smooth = clamp_ms(duration);
    LogInfo << VAR(x1) << VAR(y1) << VAR(x2) << VAR(y2) << VAR(duration) << VAR(smooth);
    return run_command(std::format("uinput -T -m {} {} {} {} {}", x1, y1, x2, y2, smooth));
}

bool HdcShellInput::touch_down(int contact, int x, int y, int pressure)
{
    if (contact != 0) {
        LogError << "HdcShellInput only supports single touch" << VAR(contact);
        return false;
    }

    auto& slot = touches_[contact];
    if (slot.active) {
        LogError << "touch slot is already active" << VAR(contact);
        return false;
    }

    slot = TouchSlot { .active = true,
                       .moved = false,
                       .start_x = x,
                       .start_y = y,
                       .x = x,
                       .y = y,
                       .started = std::chrono::steady_clock::now() };
    LogInfo << VAR(contact) << VAR(x) << VAR(y) << VAR(pressure);
    return true;
}

bool HdcShellInput::touch_move(int contact, int x, int y, int pressure)
{
    if (contact != 0) {
        LogError << "HdcShellInput only supports single touch" << VAR(contact);
        return false;
    }

    auto& slot = touches_[contact];
    if (!slot.active) {
        LogError << "touch slot is not active" << VAR(contact);
        return false;
    }

    slot.x = x;
    slot.y = y;
    slot.moved = true;
    LogInfo << VAR(contact) << VAR(x) << VAR(y) << VAR(pressure);
    return true;
}

bool HdcShellInput::touch_up(int contact)
{
    if (contact != 0) {
        LogError << "HdcShellInput only supports single touch" << VAR(contact);
        return false;
    }

    auto& slot = touches_[contact];
    if (!slot.active) {
        LogError << "touch slot is not active" << VAR(contact);
        return false;
    }

    const int start_x = slot.start_x;
    const int start_y = slot.start_y;
    const int end_x = slot.x;
    const int end_y = slot.y;
    const bool moved = slot.moved;
    const int hold = clamp_ms(elapsed_ms(slot.started));

    slot = TouchSlot { };

    if (moved) {
        // 拖动：按下点 → 终点，移动耗时取"按下到抬起"的真实时长
        LogInfo << "touch drag" << VAR(start_x) << VAR(start_y) << VAR(end_x) << VAR(end_y) << VAR(hold);
        return run_command(std::format("uinput -T -m {} {} {} {} {}", start_x, start_y, end_x, end_y, hold));
    }

    if (hold >= kTapThresholdMs) {
        // 长按：设备端按住 hold 毫秒后抬起
        LogInfo << "touch long press" << VAR(end_x) << VAR(end_y) << VAR(hold);
        return run_command(std::format("uinput -T -d {} {} -i {} -u {} {}", end_x, end_y, hold, end_x, end_y));
    }

    LogInfo << "touch tap" << VAR(end_x) << VAR(end_y);
    return run_command(std::format("uinput -T -c {} {}", end_x, end_y));
}

bool HdcShellInput::click_key(int key)
{
    const int harmonyos_key = android_to_harmonyos_keycode(key);
    if (harmonyos_key < 0) {
        LogError << "Android keycode has no HarmonyOS equivalent" << VAR(key);
        return false;
    }

    LogInfo << VAR(key) << VAR(harmonyos_key);
    return run_command(std::format("uinput -K -d {} -u {}", harmonyos_key, harmonyos_key));
}

bool HdcShellInput::input_text(const std::string& text)
{
    if (text.find('\0') != std::string::npos) {
        LogError << "HarmonyOS text input rejects embedded NUL characters";
        return false;
    }

    const bool has_control_character = std::ranges::any_of(text, [](unsigned char ch) { return std::iscntrl(ch) != 0; });
    if (has_control_character) {
        LogWarn << "HarmonyOS text input contains control characters; delivery is best-effort";
    }

    // uinput -K -t 只接受 ASCII，非 ASCII 仍走 uitest，避免中文输入退化
    LogInfo << VAR(text);
    return run_command(std::format("uitest uiInput text {}", hdc_output::shell_quote(text)));
}

bool HdcShellInput::key_down(int key)
{
    const int harmonyos_key = android_to_harmonyos_keycode(key);
    if (harmonyos_key < 0) {
        LogError << "Android keycode has no HarmonyOS equivalent" << VAR(key);
        return false;
    }

    auto& slot = keys_[key];
    if (slot.active) {
        LogError << "key slot is already active" << VAR(key);
        return false;
    }

    slot = KeySlot { .active = true, .started = std::chrono::steady_clock::now() };
    LogInfo << VAR(key) << VAR(harmonyos_key);
    return true;
}

bool HdcShellInput::key_up(int key)
{
    auto it = keys_.find(key);
    if (it == keys_.end() || !it->second.active) {
        LogError << "key slot is not active" << VAR(key);
        return false;
    }

    const int harmonyos_key = android_to_harmonyos_keycode(key);
    const int hold = clamp_ms(elapsed_ms(it->second.started));
    keys_.erase(it);

    if (harmonyos_key < 0) {
        LogError << "Android keycode has no HarmonyOS equivalent" << VAR(key);
        return false;
    }

    LogInfo << VAR(key) << VAR(harmonyos_key) << VAR(hold);
    return run_command(std::format("uinput -K -d {} -i {} -u {}", harmonyos_key, hold, harmonyos_key));
}

MAA_CTRL_UNIT_NS_END
