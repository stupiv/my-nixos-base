#!/usr/bin/env python3
import os
import socket
import sys

import frappe
import redis

frappe_socket, site, sites_path, cache_socket, queue_socket = sys.argv[1:6]
required_apps = set(sys.argv[6:])
os.chdir(sites_path)

with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
    connection.settimeout(5)
    connection.connect(frappe_socket)

for socket_path in (cache_socket, queue_socket):
    redis.Redis(unix_socket_path=socket_path, socket_connect_timeout=5).ping()

frappe.init(site, sites_path=sites_path)
try:
    frappe.connect()
    frappe.db.sql("SELECT 1")
    missing_apps = required_apps - set(frappe.get_installed_apps())
    if missing_apps:
        raise RuntimeError("Site is missing configured apps: " + ", ".join(sorted(missing_apps)))
finally:
    frappe.destroy()
