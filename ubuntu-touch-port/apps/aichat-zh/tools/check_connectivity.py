def run():
    """Check network connectivity: ping tests, connection info, device status, IP addresses, and nearby Wi-Fi networks."""
    import subprocess, json
    results = {}

    # Ping tests (3 packets each)
    for host in ["1.1.1.1", "google.com"]:
        try:
            r = subprocess.run(["ping", "-c", "3", host],
                               capture_output=True, text=True, timeout=15)
            results["ping_" + host] = {"reachable": r.returncode == 0, "output": r.stdout}
        except Exception as e:
            results["ping_" + host] = {"reachable": False, "error": str(e)}

    # nmcli connection show
    try:
        r = subprocess.run(["nmcli", "connection", "show"], capture_output=True, text=True, timeout=10)
        results["connections"] = r.stdout
    except Exception as e:
        results["connections"] = {"error": str(e)}

    # nmcli device status
    try:
        r = subprocess.run(["nmcli", "device", "status"], capture_output=True, text=True, timeout=10)
        results["device_status"] = r.stdout
    except Exception as e:
        results["device_status"] = {"error": str(e)}

    # ip a
    try:
        r = subprocess.run(["ip", "a"], capture_output=True, text=True, timeout=10)
        results["ip_addresses"] = r.stdout
    except Exception as e:
        results["ip_addresses"] = {"error": str(e)}

    # nmcli device wifi list
    try:
        r = subprocess.run(["nmcli", "device", "wifi", "list"], capture_output=True, text=True, timeout=10)
        results["wifi_networks"] = r.stdout
    except Exception as e:
        results["wifi_networks"] = {"error": str(e)}

    return json.dumps(results, indent=2)
