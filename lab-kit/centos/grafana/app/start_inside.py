import base64
import fcntl
import json
import os
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request

from lab import ROOT, STATE, offsets, settings, sql


def api_call(base, path, *, body=None, auth=None):
    headers = {"Content-Type": "application/json"}
    if auth is not None:
        headers["Authorization"] = "Basic " + base64.b64encode(":".join(auth).encode()).decode()
    request = urllib.request.Request(base + path, json.dumps(body).encode() if body is not None else None, headers)
    with urllib.request.urlopen(request, timeout=4) as response:
        return response.read()


def get_or_create(base, get, post, data, auth):
    try:
        api_call(base, get, auth=auth)
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        api_call(base, post, body=data, auth=auth)


def install(base, auth):
    get_or_create(base, "/api/datasources/uid/book-cdc-alt", "/api/datasources",
                  {"name":"Book CDC","uid":"book-cdc-alt","type":"book-cdc-alt-datasource","access":"proxy"}, auth)
    dashboard = json.loads((ROOT / "dashboard.json").read_text())
    try:
        api_call(base, "/api/dashboards/uid/" + dashboard["uid"], auth=auth)
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        payload = {"dashboard": dashboard, "overwrite": False}
        try:
            previous = json.loads(api_call(base, "/api/dashboards/uid/book-cdc-reader-rules", auth=auth))
        except urllib.error.HTTPError as legacy_error:
            if legacy_error.code != 404:
                raise
        else:
            payload["dashboard"] = dict(previous["dashboard"], uid=dashboard["uid"])
            payload["folderUid"] = previous["meta"].get("folderUid", "")
        api_call(base, "/api/dashboards/db", body=payload, auth=auth)
    local_plugin = (ROOT / "plugins/book-cdc-alt-datasource/module.js").read_bytes()
    if api_call(base, "/public/plugins/book-cdc-alt-datasource/module.js") != local_plugin:
        raise RuntimeError("Grafana is not serving the validated lab plugin")
    token_path = STATE / "live-token"
    if token_path.is_file() and token_path.stat().st_size:
        return
    users = json.loads(api_call(base, "/api/serviceaccounts/search?query=book-cdc-publisher", auth=auth))
    user = next((row for row in users["serviceAccounts"] if row["name"] == "book-cdc-publisher"), None)
    if user is None:
        user = json.loads(api_call(base, "/api/serviceaccounts", auth=auth,
                                   body={"name":"book-cdc-publisher","role":"Editor"}))
    token = api_call(base, "/api/serviceaccounts/{}/tokens".format(user["id"]), auth=auth,
                     body={"name":"lab-{}".format(int(time.time())),"secondsToLive":0})
    token_path.write_text(json.loads(token)["key"])


def start():
    os.umask(0o077)
    values = settings()
    with (STATE / "process.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        password_file = STATE / "grafana-password"
        login_file = STATE / "grafana-login"
        if password_file.is_file():
            login = login_file.read_text().strip() if login_file.is_file() else "admin"
            password = password_file.read_text().strip()
        else:
            if (STATE / "grafana-data" / "grafana.db").exists():
                raise RuntimeError("The existing Grafana administrator settings are missing; restore them before starting.")
            login = "ggadmin"
            password = sys.stdin.readline().rstrip("\n")
            if len(password) < 8:
                raise RuntimeError("Set the ggadmin password using start.sh from a terminal.")
        if sql(values, "select user||'|'||sys_context('USERENV','CON_NAME') from dual;").strip() != "SOE|" + values["pdb"]:
            raise RuntimeError("Source JDBC preflight failed")
        print("Read-only SOE connection ready; Kafka offset " + offsets(values), flush=True)
        if not password_file.exists():
            login_file.write_text(login)
            password_file.write_text(password)
        home = ROOT.parent / "grafana"
        env = dict(os.environ, GF_PATHS_DATA=str(STATE/"grafana-data"), GF_PATHS_LOGS=str(STATE/"grafana-logs"),
                   GF_PATHS_PLUGINS=str(ROOT/"plugins"), GF_INSTALL_PLUGINS="", GF_SECURITY_ADMIN_USER=login,
                   GF_SECURITY_ADMIN_PASSWORD=password,
                   GF_SERVER_HTTP_ADDR="0.0.0.0", GF_SERVER_HTTP_PORT="3000", GF_AUTH_ANONYMOUS_ENABLED="false",
                   GF_USERS_AUTO_ASSIGN_ORG_ROLE="Viewer", GF_USERS_ALLOW_SIGN_UP="false",
                   GF_ANALYTICS_REPORTING_ENABLED="false", GF_ANALYTICS_CHECK_FOR_UPDATES="false",
                   GF_PLUGINS_ALLOW_LOADING_UNSIGNED_PLUGINS="book-cdc-alt-datasource",
                   GOMAXPROCS="2", GOMEMLIMIT="380MiB")
        summary = STATE / "latest-summary.json"
        summary.unlink(missing_ok=True)
        looping = True

        def stop(*_):
            nonlocal looping
            looping = False

        signal.signal(signal.SIGTERM, stop)
        children = []
        (STATE/"pid").write_text(str(os.getpid()))
        try:
            with (STATE/"grafana-console.log").open("a") as log:
                grafana = subprocess.Popen([str(home/"bin/grafana"), "server", "--homepath", str(home)],
                                           env=env, stdout=log, stderr=subprocess.STDOUT)
            children.append(grafana)
            until = time.monotonic() + 35
            while looping and grafana.poll() is None:
                try:
                    if json.loads(api_call(values["api"], "/api/health"))["database"] == "ok":
                        break
                except (OSError, urllib.error.URLError):
                    pass
                if time.monotonic() > until:
                    raise RuntimeError("Grafana did not start; see grafana-console.log")
                time.sleep(.4)
            else:
                raise RuntimeError("Grafana stopped during startup")
            install(values["api"], (login, password))
            children.append(subprocess.Popen([sys.executable, "-B", str(ROOT/"bridge.py")]))
            while looping and all(process.poll() is None for process in children):
                time.sleep(.35)
            if looping:
                raise RuntimeError("Grafana or its CDC bridge stopped")
        finally:
            for process in reversed(children):
                if process.poll() is not None:
                    continue
                process.terminate()
                try:
                    process.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=3)
            (STATE/"pid").unlink(missing_ok=True)


if __name__ == "__main__":
    start()
