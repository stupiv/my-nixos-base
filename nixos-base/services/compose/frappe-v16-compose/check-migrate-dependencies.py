#!/usr/bin/env python3
import os
import sys

import frappe
import redis

site, cache_socket, queue_socket = sys.argv[1:]
os.chdir("sites")
frappe.init(site)

try:
    frappe.connect()
    frappe.db.sql("SELECT 1")
    for socket_path in (cache_socket, queue_socket):
        redis.Redis(unix_socket_path=socket_path, socket_connect_timeout=5).ping()
finally:
    frappe.destroy()
