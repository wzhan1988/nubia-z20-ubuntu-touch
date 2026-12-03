#!/bin/bash
C=${1:-$HOME/utwork/downloads/KERNEL_OBJ/.config}
for k in FB DRM_FBDEV_EMULATION DUMMY_CONSOLE VT VT_CONSOLE VT_HW_CONSOLE_BINDING \
         FRAMEBUFFER_CONSOLE DRM DRM_KMS_HELPER DRM_MSM PANIC_TIMEOUT \
         PSTORE PSTORE_RAM PSTORE_CONSOLE SERIAL_MSM_GENI_CONSOLE; do
  line=$(grep -E "^(CONFIG_$k=|# CONFIG_$k is not set)" "$C" | head -1)
  printf "%-28s %s\n" "$k" "${line:-<MISSING>}"
done
