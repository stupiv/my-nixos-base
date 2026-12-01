#!/usr/bin/env python3
import json
import secrets
import string
import sys

import pymysql


def connect(mariadb_socket, user, password, database=None):
    return pymysql.connect(
        unix_socket=mariadb_socket,
        user=user,
        password=password,
        database=database,
        connect_timeout=5,
        cursorclass=pymysql.cursors.DictCursor,
    )


def probe_login(cur, mariadb_socket, password_length):
    user = "_frappe_diag_" + secrets.token_hex(4)
    password = "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(password_length))
    cur.execute(f"CREATE USER IF NOT EXISTS '{user}'@'localhost' IDENTIFIED BY '{password}'")
    try:
        connect(mariadb_socket, user, password).close()
        return "OK"
    except pymysql.MySQLError as exc:
        return f"FAILED ({exc})"
    finally:
        cur.execute(f"DROP USER IF EXISTS '{user}'@'localhost'")


def main():
    if len(sys.argv) != 4:
        sys.exit(f"usage: {sys.argv[0]} <site_config.json> <mariadb-socket> <root-password>")
    site_config_path, mariadb_socket, root_password = sys.argv[1:4]

    try:
        with open(site_config_path) as f:
            site_config = json.load(f)
    except (OSError, ValueError) as exc:
        print(f"cannot read {site_config_path}: {exc}")
        return 1

    db_name = site_config.get("db_name")
    db_user = site_config.get("db_user") or db_name
    db_password = site_config.get("db_password")
    print(
        f"site_config.json: db_name={db_name!r} db_user={db_user!r} "
        f"db_password={'set (' + str(len(db_password)) + ' chars)' if db_password else 'MISSING'}"
    )

    try:
        root = connect(mariadb_socket, "root", root_password)
    except pymysql.MySQLError as exc:
        print(f"cannot connect to MariaDB as root via {mariadb_socket}: {exc}")
        return 1

    with root.cursor() as cur:
        cur.execute("SELECT VERSION() AS version, @@old_passwords AS old_passwords")
        server = cur.fetchone()
        cur.execute(
            "SELECT PLUGIN_NAME AS name, PLUGIN_STATUS AS status FROM information_schema.PLUGINS "
            "WHERE PLUGIN_NAME IN ('mysql_native_password', 'mysql_old_password', 'unix_socket') ORDER BY name"
        )
        plugins = ", ".join(f"{plugin['name']}={plugin['status']}" for plugin in cur.fetchall())
        cur.execute(
            "SELECT Host, JSON_UNQUOTE(JSON_EXTRACT(Priv, '$.plugin')) AS plugin, "
            "JSON_EXTRACT(Priv, '$.account_locked') AS locked, "
            "LENGTH(JSON_UNQUOTE(JSON_EXTRACT(Priv, '$.authentication_string'))) AS hash_length, "
            "JSON_UNQUOTE(JSON_EXTRACT(Priv, '$.authentication_string')) = PASSWORD(%s) AS password_matches, "
            "JSON_UNQUOTE(JSON_EXTRACT(Priv, '$.authentication_string')) = PASSWORD(%s) AS password_is_root_password, "
            "JSON_UNQUOTE(JSON_EXTRACT(Priv, '$.password_last_changed')) AS password_last_changed "
            "FROM mysql.global_priv WHERE User = %s ORDER BY Host",
            (db_password, root_password, db_user),
        )
        accounts = cur.fetchall()
        cur.execute("SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = %s", (db_name,))
        database_exists = bool(cur.fetchall())
        probes = {length: probe_login(cur, mariadb_socket, length) for length in (12, 16)}
    root.close()

    print(f"server: {server['version']}  old_passwords={server['old_passwords']}  plugins: {plugins}")
    for length, result in probes.items():
        print(f"probe login as a fresh account with a {length}-char password: {result}")

    if not accounts:
        print(f"No MariaDB account for {db_user!r} exists; read the log lines above the 'bench new-site' traceback.")
        return 1

    print(f"MariaDB accounts for {db_user!r}:")
    for account in accounts:
        print(
            f"  {db_user}@{account['Host']}  plugin={account['plugin']}  locked={account['locked']}"
            f"  hash_length={account['hash_length']}  password_matches={account['password_matches']}"
            f"  password_is_root_password={account['password_is_root_password']}"
            f"  password_last_changed={account['password_last_changed']}"
        )
    print(f"database {db_name!r}: {'present' if database_exists else 'missing'}")

    drop_statements = ([f"DROP DATABASE `{db_name}`;"] if database_exists else []) + [
        f"DROP USER '{db_user}'@'{account['Host']}';" for account in accounts
    ]

    if not db_password:
        print("site_config.json has no db_password; remove the half-created site instead. As MariaDB root run:")
        print("  " + " ".join(drop_statements))
        return 1

    try:
        connect(mariadb_socket, db_user, db_password, db_name if database_exists else None).close()
    except pymysql.MySQLError as exc:
        print(f"login as {db_user!r} with the password from site_config.json: FAILED ({exc})")
        print("The account exists but rejects the recorded password; CREATE USER IF NOT EXISTS never updates it.")
        print("Keep the site: as MariaDB root run")
        print(f"  ALTER USER '{db_user}'@'<Host>' IDENTIFIED BY '<db_password from site_config.json>';")
        print("for each Host above, then re-run 'bench new-site ... --force'. Start over: as MariaDB root run")
        print("  " + " ".join(drop_statements))
        print("then remove sites/<site> and restart the create-site service.")
        return 1

    print(f"login as {db_user!r} with the password from site_config.json: OK")
    print("Re-run 'bench new-site ... --force', or remove sites/<site> and restart the create-site service.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
