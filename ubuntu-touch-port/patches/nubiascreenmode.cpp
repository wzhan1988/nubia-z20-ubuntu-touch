/*
 * Nubia Z20 (NX627J) dual-panel display mode support.
 *
 * The back panel (720x1520) is exposed by the Android platform as an external
 * DisplayPort output. When the screen mode is "front" or "back" the other
 * panel is marked unused so that Lomiri stays in its single-screen phone mode.
 */

#include "nubiascreenmode.h"

#include <mir/graphics/display.h>
#include <mir/graphics/display_configuration.h>
#include <mir/shell/display_configuration_controller.h>

#include <QByteArray>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QString>

namespace mg = mir::graphics;

namespace
{

float defaultScale()
{
    constexpr int defaultGridUnit = 8;
    bool ok;
    const float gridUnit = qgetenv("GRID_UNIT_PX").toFloat(&ok);
    return (ok && gridUnit > 0) ? gridUnit / defaultGridUnit : 1.f;
}

QString nubiaScreenMode()
{
    QByteArray envMode = qgetenv("NUBIA_SCREEN_MODE").trimmed().toLower();
    if (!envMode.isEmpty()) {
        return QString::fromLatin1(envMode);
    }

    QString modeFile = QString::fromLocal8Bit(qgetenv("NUBIA_SCREEN_MODE_FILE"));
    if (modeFile.isEmpty()) {
        modeFile = QDir::homePath() + QStringLiteral("/.config/nubia-screen-mode");
    }

    QFile file(modeFile);
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return QString::fromUtf8(file.readAll()).trimmed().toLower();
    }

    return QStringLiteral("auto");
}

bool isPanelOutput(mg::DisplayConfigurationOutput const& output)
{
    return output.type == mg::DisplayConfigurationOutputType::lvds ||
           output.type == mg::DisplayConfigurationOutputType::dsi;
}

int outputWidth(mg::DisplayConfigurationOutput const& output)
{
    if (output.modes.empty() || output.current_mode_index >= output.modes.size()) {
        return 0;
    }
    return output.modes[output.current_mode_index].size.width.as_int();
}

// 启动后第一次必须显式下发一次显示配置，否则 greeter 首帧可能是黑屏。
bool g_firstApplyDone = false;

} // namespace

int qtmir::applyNubiaScreenConfiguration(mg::DisplayConfiguration& conf, float defaultScale)
{
    const QString mode = nubiaScreenMode();
    if (mode != QLatin1String("front") && mode != QLatin1String("back")) {
        return 0;
    }

    // Pick the front panel (main DSI/LVDS panel) and the back panel (the other
    // connected output; if it is a DSI panel too, the smaller one). Only
    // identifiers are kept: for_each_output may hand out references to
    // temporary objects, so pointers must not be kept across passes.
    int frontPanelId = -1;
    int backPanelId = -1;
    int frontWidth = 0;
    int backWidth = 0;

    conf.for_each_output(
        [&](const mg::DisplayConfigurationOutput &output)
        {
            if (!output.connected) {
                return;
            }
            if (isPanelOutput(output)) {
                const int width = outputWidth(output);
                if (frontPanelId < 0 || width > frontWidth) {
                    frontPanelId = output.id.as_value();
                    frontWidth = width;
                }
            } else if (backPanelId < 0) {
                backPanelId = output.id.as_value();
                backWidth = outputWidth(output);
            }
        });

    if (backPanelId < 0) {
        conf.for_each_output(
            [&](const mg::DisplayConfigurationOutput &output)
            {
                if (!output.connected || !isPanelOutput(output) || output.id.as_value() == frontPanelId) {
                    return;
                }
                const int width = outputWidth(output);
                if (backPanelId < 0 || width < backWidth) {
                    backPanelId = output.id.as_value();
                    backWidth = width;
                }
            });
    }

    // Both panels have to be present; otherwise leave the configuration alone
    // so we never disable the only screen.
    if (frontPanelId < 0 || backPanelId < 0) {
        qWarning() << "Nubia screen mode" << mode << "requested but only one panel is present";
        return 0;
    }

    qWarning() << "Nubia screen mode:" << mode
               << "front panel:" << frontPanelId
               << "back panel:" << backPanelId;

    int nextTopLeftPosition = 0;
    const bool onlyFront = mode == QLatin1String("front");
    const bool onlyBack = mode == QLatin1String("back");

    // Idempotency guard: leave the configuration untouched when it already
    // matches the requested mode. Every Mir client connection re-runs this
    // policy; re-applying an identical configuration makes Mir recreate the
    // renderer and display buffers, which freezes the shell.
    bool alreadyApplied = true;
    conf.for_each_output(
        [&](const mg::DisplayConfigurationOutput &output)
        {
            if (!output.connected) {
                return;
            }
            const bool isFront = output.id.as_value() == frontPanelId;
            const bool isBack = output.id.as_value() == backPanelId;
            if (onlyFront) {
                if (isBack && (output.used || output.power_mode != mir_power_mode_off)) {
                    alreadyApplied = false;
                }
                if (isFront && (!output.used || output.power_mode != mir_power_mode_on
                                || output.form_factor != mir_form_factor_phone)) {
                    alreadyApplied = false;
                }
            } else if (onlyBack) {
                if (isFront && (output.used || output.power_mode != mir_power_mode_off)) {
                    alreadyApplied = false;
                }
                if (isBack && (!output.used || output.power_mode != mir_power_mode_on
                               || output.form_factor != mir_form_factor_phone)) {
                    alreadyApplied = false;
                }
            }
        });
    if (alreadyApplied) {
        // 2 = 已是目标状态且未修改 conf，调用方不得再下发配置
        return 2;
    }

    conf.for_each_output(
        [&](mg::UserDisplayConfigurationOutput &output)
        {
            if (!output.connected) {
                return;
            }

            const bool isFrontPanel = output.id.as_value() == frontPanelId;
            const bool isBackPanel = output.id.as_value() == backPanelId;

            if (onlyFront && isBackPanel) {
                output.used = false;
                output.power_mode = mir_power_mode_off;
                return;
            }
            if (onlyBack && isFrontPanel) {
                output.used = false;
                output.power_mode = mir_power_mode_off;
                return;
            }
            if (onlyBack && isBackPanel) {
                const int currentBackWidth = (output.modes.empty() || output.current_mode_index >= output.modes.size())
                    ? 0
                    : output.modes[output.current_mode_index].size.width.as_int();
                output.used = true;
                output.power_mode = mir_power_mode_on;
                output.form_factor = mir_form_factor_phone;
                output.scale = (frontWidth > 0 && currentBackWidth > 0)
                    ? defaultScale * static_cast<float>(currentBackWidth) / static_cast<float>(frontWidth)
                    : defaultScale;
                output.top_left = mir::geometry::Point{nextTopLeftPosition, 0};
                nextTopLeftPosition += output.extents().size.width.as_int();
                return;
            }
            if (onlyFront && isFrontPanel) {
                output.used = true;
                output.power_mode = mir_power_mode_on;
                output.form_factor = mir_form_factor_phone;
                output.scale = defaultScale;
                output.top_left = mir::geometry::Point{nextTopLeftPosition, 0};
                nextTopLeftPosition += output.extents().size.width.as_int();
            }
        });

    conf.for_each_output(
        [&](const mg::DisplayConfigurationOutput &output)
        {
            if (!output.connected) {
                return;
            }
            const int width = (output.modes.empty() || output.current_mode_index >= output.modes.size())
                ? 0 : output.modes[output.current_mode_index].size.width.as_int();
            qWarning() << "Nubia output" << output.id.as_value()
                       << "type" << static_cast<int>(output.type)
                       << "used" << output.used << "width" << width
                       << "scale" << output.scale;
        });

    // 1 = conf 已按目标模式修改，调用方应下发
    return 1;
}

void qtmir::applyNubiaScreenConfiguration(mg::Display& display,
                                          mir::shell::DisplayConfigurationController& controller)
{
    if (nubiaScreenMode() != QLatin1String("front") && nubiaScreenMode() != QLatin1String("back")) {
        return;
    }

    auto conf = display.configuration();
    const int result = applyNubiaScreenConfiguration(*conf, defaultScale());

    if (!g_firstApplyDone) {
        // 启动后第一次无条件下发，避免“看起来已一致”导致跳过而下发未生效（首帧黑屏）
        if (!conf->valid()) {
            qWarning() << "Nubia display configuration is not valid, keeping the default one";
            return;
        }
        controller.set_base_configuration(std::move(conf));
        g_firstApplyDone = true;
        qWarning() << "Nubia display configuration applied at session start (first)";
        return;
    }

    // 后续仅在确有差异（返回 1）时下发；0/2 表示未修改，下发会重建渲染器导致黑帧
    if (result != 1) {
        return;
    }

    if (!conf->valid()) {
        qWarning() << "Nubia display configuration is not valid, keeping the default one";
        return;
    }

    controller.set_base_configuration(std::move(conf));
    qWarning() << "Nubia display configuration applied at session start";
}
