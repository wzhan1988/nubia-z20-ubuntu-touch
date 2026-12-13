#!/bin/bash
# AppArmor rules for the check_connectivity tool.
# Sourced by patch-apparmor.sh — do not run directly.

PATCH_RULES+='
  # check_connectivity: allow network diagnostic binaries
  /bin/ping ixr,
  /usr/bin/ping ixr,
  /usr/bin/nmcli ixr,
  /bin/ip ixr,
  /sbin/ip ixr,
  /usr/bin/ip ixr,
  /usr/sbin/ip ixr,
'
