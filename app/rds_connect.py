#!/usr/bin/env python3
"""
Containerized RDS connection demo. Connects to PostgreSQL using a dynamic URL.

Supports:
  - DATABASE_URL: full URL (postgresql://user:password@host:port/dbname)
  - Or individual env vars: DB_HOST, DB_PORT, DB_NAME, DB_USER, DB_PASSWORD

For Kubernetes Deployments: set LOOP_INTERVAL_SEC=60 to run continuously
(default: run once and exit).
"""

import os
import sys
import time

try:
    import psycopg2
except ImportError:
    print("Install dependencies: pip install -r requirements.txt", file=sys.stderr)
    sys.exit(1)


def _ensure_sslmode(conninfo: str, mode: str = "require") -> str:
    """Append sslmode to conninfo if not already present (needed for RDS via Istio waypoint)."""
    if "sslmode=" in conninfo.lower():
        return conninfo
    before, _, after = conninfo.partition("#")
    sep = "&" if "?" in before else "?"
    query = before + sep + f"sslmode={mode}"
    return query + ("#" + after if after else "")


def get_connection_params():
    """Read RDS connection from DATABASE_URL or from DB_* env vars."""
    database_url = os.environ.get("DATABASE_URL")
    if database_url:
        # postgresql://user:password@host:port/dbname (password may contain @)
        if database_url.startswith("postgresql://"):
            database_url = database_url
        elif database_url.startswith("postgres://"):
            database_url = "postgresql://" + database_url.split("://", 1)[1]
        else:
            database_url = "postgresql://" + database_url
        database_url = _ensure_sslmode(database_url)
        return {"conninfo": database_url, "use_url": True}

    host = os.environ.get("DB_HOST")
    port = os.environ.get("DB_PORT", "5432")
    dbname = os.environ.get("DB_NAME")
    user = os.environ.get("DB_USER")
    password = os.environ.get("DB_PASSWORD")

    missing = [
        k for k, v in [
            ("DB_HOST", host),
            ("DB_NAME", dbname),
            ("DB_USER", user),
            ("DB_PASSWORD", password),
        ]
        if not v
    ]
    if missing:
        print(
            "Set DATABASE_URL or DB_HOST, DB_NAME, DB_USER, DB_PASSWORD.",
            file=sys.stderr,
        )
        sys.exit(1)

    return {
        "host": host,
        "port": int(port),
        "dbname": dbname,
        "user": user,
        "password": password,
        "sslmode": "require",  # RDS expects TLS; required when routing via Istio waypoint
        "use_url": False,
    }


def run_once():
    """Connect to RDS, print version/time, insert demo row, then return."""
    params = get_connection_params()
    print("Connecting to RDS...", end=" ")
    try:
        if params.get("use_url"):
            conn = psycopg2.connect(params["conninfo"])
        else:
            conn = psycopg2.connect(
                host=params["host"],
                port=params["port"],
                dbname=params["dbname"],
                user=params["user"],
                password=params["password"],
                sslmode=params.get("sslmode", "require"),
            )
    except Exception as e:
        print("FAILED")
        print(f"Error: {e}", file=sys.stderr)
        return 1

    print("OK")

    with conn.cursor() as cur:
        cur.execute("SELECT version();")
        version = cur.fetchone()[0]
        cur.execute("SELECT current_timestamp;")
        now = cur.fetchone()[0]
    print(f"Server version: {version}")
    print(f"Server time:    {now}")

    with conn.cursor() as cur:
        cur.execute("""
            CREATE TABLE IF NOT EXISTS demo_connect (
                id SERIAL PRIMARY KEY,
                message TEXT,
                created_at TIMESTAMPTZ DEFAULT current_timestamp
            );
        """)
        conn.commit()
        cur.execute(
            "INSERT INTO demo_connect (message) VALUES (%s) RETURNING id, message, created_at;",
            ("Hello from EKS/RDS demo",),
        )
        row = cur.fetchone()
        conn.commit()
    print(f"Inserted row: id={row[0]}, message={row[1]}, created_at={row[2]}")

    conn.close()
    print("Connection closed.")
    return 0


def main():
    loop_sec = os.environ.get("LOOP_INTERVAL_SEC")
    if loop_sec:
        try:
            interval = int(loop_sec)
        except ValueError:
            interval = 60
        print(f"Running in loop mode (interval={interval}s). Ctrl+C to stop.")
        while True:
            run_once()
            time.sleep(interval)
    else:
        sys.exit(run_once() or 0)


if __name__ == "__main__":
    main()
