#!/bin/bash
# AppArmor rules for the create_alarm tool.
# Sourced by patch-apparmor.sh — do not run directly.

PATCH_RULES+='
  # create_alarm: read Evolution Data Server source configs to discover Alarms source
  owner @{HOME}/.config/evolution/sources/ r,
  owner @{HOME}/.config/evolution/sources/*.source r,

  # create_alarm: D-Bus access to Evolution Data Server CalendarFactory + Calendar
  dbus (send)
       bus=session
       path=/org/gnome/evolution/dataserver/CalendarFactory
       interface=org.gnome.evolution.dataserver.CalendarFactory
       member=OpenTaskList
       peer=(label=unconfined),
  dbus (send, receive)
       bus=session
       path=/org/gnome/evolution/dataserver/Subprocess/**
       interface=org.gnome.evolution.dataserver.Calendar
       peer=(label=unconfined),
'
