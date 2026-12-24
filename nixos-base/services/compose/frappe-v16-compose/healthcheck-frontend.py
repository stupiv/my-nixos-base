#!/usr/bin/env python3
import json
import urllib.request

with urllib.request.urlopen(
    "http://127.0.0.1:8080/api/method/ping", timeout=5
) as response:
    if response.status != 200:
        raise RuntimeError(f"Unexpected frontend health status: {response.status}")
    payload = json.loads(response.read())

if not isinstance(payload, dict) or payload.get("message") != "pong":
    raise RuntimeError("Unexpected Frappe frontend health response")
