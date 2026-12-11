/*
 * Nubia Z20 (NX627J) dual-panel display mode support.
 *
 * The device has two panels: the main front panel (DSI-1, 1080x2340) and a
 * secondary back panel (720x1520, exposed by the Android platform as an
 * external DisplayPort output). Lomiri treats any additional used output as a
 * convergence/external monitor, so only one panel may be used at a time.
 */

#ifndef QTMIR_NUBIASCREENMODE_H
#define QTMIR_NUBIASCREENMODE_H

namespace mir
{
namespace graphics
{
class Display;
class DisplayConfiguration;
}
namespace shell
{
class DisplayConfigurationController;
}
}

namespace qtmir
{

// Applies the configured Nubia screen mode ("front" or "back") to conf.
// Returns:
//   0 - not applicable (mode is neither front nor back, or only one panel present)
//   1 - conf was modified and must be pushed to the display
//   2 - conf already matches the requested mode and was NOT modified
// Callers must treat every non-zero value as "handled" (skip the default
// external-monitor policy), but must only push the configuration on 1.
int applyNubiaScreenConfiguration(mir::graphics::DisplayConfiguration& conf, float defaultScale);

// Applies the configured Nubia screen mode to a running display at session start.
void applyNubiaScreenConfiguration(mir::graphics::Display& display,
                                   mir::shell::DisplayConfigurationController& controller);

}

#endif // QTMIR_NUBIASCREENMODE_H
