#!/usr/bin/env python3
"""通过 uinput 注入一次短按电源键，用于测试锁屏链路。"""
import time
from evdev import UInput, ecodes

ui = UInput({ecodes.EV_KEY: [ecodes.KEY_POWER]}, name="z20-test-powerbtn", version=1)
time.sleep(1.5)
ui.write(ecodes.EV_KEY, ecodes.KEY_POWER, 1)
ui.syn()
time.sleep(0.15)
ui.write(ecodes.EV_KEY, ecodes.KEY_POWER, 0)
ui.syn()
time.sleep(4.0)
ui.close()
print("POWER_KEY_INJECTED")
