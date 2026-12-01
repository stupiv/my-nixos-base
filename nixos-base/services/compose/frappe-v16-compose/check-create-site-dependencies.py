#!/usr/bin/env python3
import sys

import pymysql
import redis

mariadb_socket, db_password, cache_socket, queue_socket = sys.argv[1:]

connection = pymysql.connect(
    unix_socket=mariadb_socket,
    user="root",
    password=db_password,
    connect_timeout=5,
)
connection.close()

for socket_path in (cache_socket, queue_socket):
    redis.Redis(unix_socket_path=socket_path, socket_connect_timeout=5).ping()
