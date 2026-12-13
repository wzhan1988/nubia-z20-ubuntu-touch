def run(summary: str, hour: str, minute: str, repeat_days: str = "", sound: str = "Alarm clock.ogg"):
    """Create an alarm on Ubuntu Touch via Evolution Data Server D-Bus interface.

    The alarm will appear in the Clock app and be triggered by indicator-datetime.

    Args:
        summary (str): Label/name for the alarm (e.g. "Morning alarm")
        hour (str): Hour in 24h format (0-23)
        minute (str): Minute (0-59)
        repeat_days (str, optional): Comma-separated days to repeat: MO,TU,WE,TH,FR,SA,SU. Empty for one-time alarm.
        sound (str, optional): Alarm sound filename from /usr/share/sounds/lomiri/ringtones/. Defaults to "Alarm clock.ogg".
    """
    import dbus
    import hashlib
    import os
    import json
    import configparser
    from datetime import datetime, timedelta

    VALID_DAYS = {"MO", "TU", "WE", "TH", "FR", "SA", "SU"}
    RINGTONES_DIR = "/usr/share/sounds/lomiri/ringtones"
    EDS_BUS_NAME = "org.gnome.evolution.dataserver.Calendar8"
    FACTORY_PATH = "/org/gnome/evolution/dataserver/CalendarFactory"
    FACTORY_IFACE = "org.gnome.evolution.dataserver.CalendarFactory"
    CALENDAR_IFACE = "org.gnome.evolution.dataserver.Calendar"

    # -- Validate inputs --
    try:
        h = int(hour)
        m = int(minute)
    except (ValueError, TypeError):
        return json.dumps({"success": False, "error": f"Invalid hour ({hour}) or minute ({minute}). Must be integers."})

    if not (0 <= h <= 23) or not (0 <= m <= 59):
        return json.dumps({"success": False, "error": f"Hour must be 0-23, minute 0-59. Got hour={h}, minute={m}."})

    if not summary or not summary.strip():
        return json.dumps({"success": False, "error": "Summary/label is required."})
    summary = summary.strip()

    # Parse repeat days
    day_list = []
    if repeat_days and repeat_days.strip():
        day_list = [d.strip().upper() for d in repeat_days.split(",") if d.strip()]
        invalid = [d for d in day_list if d not in VALID_DAYS]
        if invalid:
            return json.dumps({"success": False, "error": f"Invalid repeat days: {invalid}. Use: MO,TU,WE,TH,FR,SA,SU"})

    # Validate sound file
    sound_path = os.path.join(RINGTONES_DIR, sound)
    if not os.path.exists(sound_path):
        # List available sounds for the error message
        try:
            available = sorted(os.listdir(RINGTONES_DIR))
        except Exception:
            available = []
        return json.dumps({"success": False, "error": f"Sound file not found: {sound}", "available_sounds": available})

    # -- Discover the "Alarms" EDS source --
    sources_dir = os.path.expanduser("~/.config/evolution/sources")
    alarm_source_uid = None

    if os.path.isdir(sources_dir):
        for fname in os.listdir(sources_dir):
            if not fname.endswith(".source"):
                continue
            fpath = os.path.join(sources_dir, fname)
            try:
                cp = configparser.ConfigParser()
                cp.read(fpath)
                display_name = cp.get("Data Source", "DisplayName", fallback="")
                has_task_list = cp.has_section("Task List")
                if display_name == "Alarms" and has_task_list:
                    alarm_source_uid = fname.replace(".source", "")
                    break
            except Exception:
                continue

    if not alarm_source_uid:
        return json.dumps({"success": False, "error": "Could not find the 'Alarms' task source in Evolution Data Server. Is the Clock app installed?"})

    # -- Build the VTODO iCal string --
    uid = hashlib.sha1(f"{summary}-{h}-{m}-{datetime.utcnow().isoformat()}".encode()).hexdigest()
    audio_alarm_uid = hashlib.sha1(f"audio-{uid}".encode()).hexdigest()
    display_alarm_uid = hashlib.sha1(f"display-{uid}".encode()).hexdigest()

    now_utc = datetime.utcnow()
    dtstamp = now_utc.strftime("%Y%m%dT%H%M%SZ")
    last_modified = dtstamp

    # DTSTART: next occurrence of the alarm time as floating (local) time
    # For a one-time alarm, pick today if the time hasn't passed, else tomorrow
    # For repeating, pick the next matching day
    today = datetime.now()
    alarm_today = today.replace(hour=h, minute=m, second=0, microsecond=0)

    if day_list:
        # Find the next matching weekday
        # Python weekday: 0=Mon..6=Sun; iCal: MO,TU,WE,TH,FR,SA,SU
        ical_to_py = {"MO": 0, "TU": 1, "WE": 2, "TH": 3, "FR": 4, "SA": 5, "SU": 6}
        target_weekdays = sorted(ical_to_py[d] for d in day_list)
        current_wd = today.weekday()
        # Find next day that matches
        found = False
        for offset in range(0, 8):
            candidate = today + timedelta(days=offset)
            cwd = candidate.weekday()
            if cwd in target_weekdays:
                candidate_alarm = candidate.replace(hour=h, minute=m, second=0, microsecond=0)
                if offset == 0 and candidate_alarm <= today:
                    continue  # already passed today
                dtstart_dt = candidate_alarm
                found = True
                break
        if not found:
            dtstart_dt = alarm_today + timedelta(days=1)
    else:
        # One-time alarm
        if alarm_today > today:
            dtstart_dt = alarm_today
        else:
            dtstart_dt = alarm_today + timedelta(days=1)

    # Floating time (no Z suffix) - this is what the clock app uses
    dtstart = dtstart_dt.strftime("%Y%m%dT%H%M%S")

    sound_uri = f"file://{sound_path}"

    lines = [
        "BEGIN:VTODO",
        f"UID:{uid}",
        f"DTSTAMP:{dtstamp}",
        f"DTSTART:{dtstart}",
    ]

    if day_list:
        lines.append(f"RRULE:FREQ=WEEKLY;BYDAY={','.join(day_list)}")

    lines.extend([
        "PRIORITY:0",
        f"SUMMARY:{summary}",
        "CATEGORIES:x-lomiri-alarm",
        "SEQUENCE:0",
        f"LAST-MODIFIED:{last_modified}",
        # Audio alarm
        "BEGIN:VALARM",
        f"X-EVOLUTION-ALARM-UID:{audio_alarm_uid}",
        "ACTION:AUDIO",
        "TRIGGER;RELATED=START:PT0S",
        "REPEAT:0",
        "DURATION:PT0S",
        f"ATTACH:{sound_uri}",
        "END:VALARM",
        # Display alarm
        "BEGIN:VALARM",
        f"X-EVOLUTION-ALARM-UID:{display_alarm_uid}",
        "ACTION:DISPLAY",
        f"DESCRIPTION:{summary}",
        "TRIGGER;RELATED=START:PT0S",
        "REPEAT:0",
        "DURATION:PT0S",
        "END:VALARM",
        "END:VTODO",
    ])

    vtodo_ics = "\r\n".join(lines)

    # -- Create the alarm via D-Bus --
    try:
        bus = dbus.SessionBus()

        # Step 1: Open the task list via CalendarFactory
        factory_proxy = bus.get_object(EDS_BUS_NAME, FACTORY_PATH)
        factory = dbus.Interface(factory_proxy, FACTORY_IFACE)

        result = factory.OpenTaskList(alarm_source_uid)
        obj_path = str(result[0])
        bus_name = str(result[1])

        # Step 2: Get the Calendar interface on the subprocess
        cal_proxy = bus.get_object(bus_name, obj_path)
        cal = dbus.Interface(cal_proxy, CALENDAR_IFACE)

        # Step 3: Open the calendar backend
        cal.Open()

        # Step 4: Create the VTODO object (opflags=0)
        uids = cal.CreateObjects([vtodo_ics], dbus.UInt32(0))

        created_uid = str(uids[0]) if uids else uid

        alarm_desc = f"{summary} at {h:02d}:{m:02d}"
        if day_list:
            alarm_desc += f" (repeating: {','.join(day_list)})"
        else:
            alarm_desc += f" on {dtstart_dt.strftime('%Y-%m-%d')}"

        return json.dumps({
            "success": True,
            "message": f"Alarm created: {alarm_desc}",
            "alarm_uid": created_uid,
            "details": {
                "summary": summary,
                "time": f"{h:02d}:{m:02d}",
                "repeat": ",".join(day_list) if day_list else "one-time",
                "sound": sound,
            }
        })

    except dbus.exceptions.DBusException as e:
        return json.dumps({"success": False, "error": f"D-Bus error: {str(e)}"})
    except Exception as e:
        return json.dumps({"success": False, "error": f"Unexpected error: {str(e)}"})
