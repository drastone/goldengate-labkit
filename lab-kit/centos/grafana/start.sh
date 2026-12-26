#!/bin/sh
set -eu
box=${LABKIT_BIGDATA_CONTAINER:-demo_centos}
source=${LABKIT_SOURCE_CONTAINER:-demo_osrc_23ai}
pdb=${LABKIT_GRAFANA_PDB:-ORCLPDB1}
kafka=${LABKIT_GRAFANA_KAFKA_HOME:-/usr/local/kafka}
prefix=/opt/goldengate-grafana

fail() { printf 'ERROR: Grafana: %s\n' "$*" >&2; exit 1; }
case "$pdb" in ""|*[!A-Z0-9_]*) fail "Invalid Source PDB." ;; esac
case "$kafka" in ""|*[!a-zA-Z0-9/_.-]*) fail "Invalid Kafka directory." ;; esac
case "$source" in ""|*[!a-zA-Z0-9_.-]*) fail "Invalid Source container." ;; esac
root=$(docker exec "$box" readlink -f "$prefix/current")
case "$root" in "$prefix"/embedded) ;; *) fail "Build the CentOS service with sh create_docker.sh first." ;; esac
docker exec "$box" test -f "$root/ready" || fail "Build the CentOS service with sh create_docker.sh first."
case "${1:-start}" in
  login)
    printf 'User: lab-viewer\nPassword: '
    docker exec -u nobody "$box" cat "$root/state/viewer-password"
    printf '\n'
    exit
    ;;
  start) ;;
  *) fail "Usage: sh centos/grafana/start.sh [start|login]" ;;
esac

if docker exec -u nobody "$box" sh -c '
    test -s "$1/state/pid" && p=$(cat "$1/state/pid") &&
    tr "\0" "\n" < "/proc/$p/cmdline" | grep -Fx "$1/app/start_inside.py" >/dev/null' _ "$root"; then
  echo "INFO: Grafana is already running."
else
  dbhost=$(docker exec "$source" cat /etc/hostname)
  case "$dbhost" in ""|*[!a-zA-Z0-9_.-]*) fail "Could not identify the Source container." ;; esac
  docker exec "$box" test -x "$kafka/bin/kafka-get-offsets.sh" || fail "Complete Chapter 15 Kafka setup first."
  if ! docker exec "$box" test -s "$root/app/ojdbc11.jar"; then
    jar=$(mktemp)
    trap 'rm -f "$jar"' EXIT
    docker exec "$source" sh -c 'exec cat "$ORACLE_HOME/jdbc/lib/ojdbc11.jar"' > "$jar" ||
      fail "Source Oracle JDBC driver not found."
    docker exec -i "$box" sh -c 'umask 022; cat > "$1/app/ojdbc11.jar.new"; mv "$1/app/ojdbc11.jar.new" "$1/app/ojdbc11.jar"' _ "$root" < "$jar"
  fi
  printf '{"pdb":"%s","source":"%s","db_host_id":"%s","dsn":"jdbc:oracle:thin:@//oracle_src_23ai:1521/%s","kafka_home":"%s","api":"http://127.0.0.1:3000"}\n' "$pdb" "$source" "$dbhost" "$pdb" "$kafka" |
    docker exec -i -u nobody "$box" sh -c 'umask 077; cat > "$1/state/lab.json"' _ "$root"
  docker exec -u nobody "$box" rm -f "$root/state/latest-summary.json"
  docker exec -d -u nobody -e KAFKA_HEAP_OPTS='-Xms64m -Xmx192m' "$box" sh -c \
    'umask 077; exec "$1/python/bin/python3" -B -u "$1/app/start_inside.py" >> "$1/state/inside.log" 2>&1' _ "$root"
fi
i=0
while [ "$i" -lt 40 ]; do
  if docker exec -u nobody "$box" test -s "$root/state/latest-summary.json"; then
    echo "OK: Grafana Live and CDC bridge are ready inside $box."
    if docker port "$box" 3000/tcp 2>/dev/null | grep -q ':32300$'; then
      echo "Open locally: http://127.0.0.1:32300/d/book-cdc-reader-rules"
    fi
    echo "Viewer credentials: sh centos/grafana/start.sh login"
    exit 0
  fi
  i=$((i + 1))
  sleep 1
done
docker exec -u nobody "$box" tail -12 "$root/state/inside.log" || true
fail "Bridge did not become ready. Verify the Chapter 15 Source objects and Kafka topic."
