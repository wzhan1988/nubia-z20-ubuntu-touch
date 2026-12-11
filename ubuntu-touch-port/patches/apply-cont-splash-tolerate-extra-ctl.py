#!/usr/bin/env python3
"""Accept extra active CTL interfaces in continuous-splash init (NX627J dual panel).

The NX627J LK leaves two CTL interfaces driving the panel (dual-intf), while
SDE's logical dsi_display_count is 2 and num_splash_displays reports 1.  Stock
checks treat that as a mismatch and fall back to a full display init, which
power-cycles the DSI PLL that LK already locked.  Under CONFIG_NUBIA_SWITCH_LCD
tolerate the surplus interfaces and keep the splash data.
"""
import sys
import os

def patch(root):
    rm = os.path.join(root, "drivers/gpu/drm/msm/sde/sde_rm.c")
    kms = os.path.join(root, "drivers/gpu/drm/msm/sde/sde_kms.c")
    for p in (rm, kms):
        if not os.path.isfile(p):
            sys.exit("missing %s" % p)

    s = open(rm).read()
    old = """	if (index != splash_data->num_splash_displays
#ifdef CONFIG_NUBIA_SWITCH_LCD
		&& (index == 0 || index > splash_data->num_splash_displays)
#endif
		) {"""
    new = """#ifdef CONFIG_NUBIA_SWITCH_LCD
	if (index == 0) {
#else
	if (index != splash_data->num_splash_displays) {
#endif"""
    if old not in s:
        if new in s:
            print("sde_rm.c already patched")
        else:
            sys.exit("sde_rm.c anchor not found")
    else:
        s = s.replace(old, new, 1)
        open(rm, "w").write(s)
        print("patched sde_rm.c")

    s = open(kms).read()
    old = """	if (sde_kms->dsi_display_count !=
			sde_kms->splash_data.num_splash_displays) {
		SDE_ERROR("mismatch - displays:%d vs splash-displays:%d\\n",
				sde_kms->dsi_display_count,
				sde_kms->splash_data.num_splash_displays);
		return rc;
	}"""
    new = """#ifndef CONFIG_NUBIA_SWITCH_LCD
	if (sde_kms->dsi_display_count !=
			sde_kms->splash_data.num_splash_displays) {
		SDE_ERROR("mismatch - displays:%d vs splash-displays:%d\\n",
				sde_kms->dsi_display_count,
				sde_kms->splash_data.num_splash_displays);
		return rc;
	}
#endif"""
    if old not in s:
        if new in s:
            print("sde_kms.c mismatch check already relaxed")
        else:
            sys.exit("sde_kms.c mismatch anchor not found")
    else:
        s = s.replace(old, new, 1)
        print("relaxed sde_kms.c mismatch check")

    old = """	for (i = 0; i < sde_kms->dsi_display_count; ++i) {
		display = sde_kms->dsi_displays[i];"""
    new = """#ifdef CONFIG_NUBIA_SWITCH_LCD
	for (i = 0; i < sde_kms->dsi_display_count &&
			i < ARRAY_SIZE(sde_kms->splash_data.splash_display);
			++i) {
#else
	for (i = 0; i < sde_kms->dsi_display_count; ++i) {
#endif
		display = sde_kms->dsi_displays[i];"""
    if old not in s:
        if new in s:
            print("sde_kms.c loop already clamped")
        else:
            sys.exit("sde_kms.c loop anchor not found")
    else:
        s = s.replace(old, new, 1)
        open(kms, "w").write(s)
        print("clamped sde_kms.c splash loop")

if __name__ == "__main__":
    patch(sys.argv[1] if len(sys.argv) > 1 else ".")
