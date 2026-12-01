#!/usr/bin/env python3
import sys

import redis

redis.Redis(unix_socket_path=sys.argv[1], socket_connect_timeout=5).ping()
