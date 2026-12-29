#!/bin/sh
set -eu
box=${LABKIT_BIGDATA_CONTAINER:-demo_centos}
source=${LABKIT_SOURCE_CONTAINER:-demo_osrc_23ai}
pdb=${LABKIT_GRAFANA_PDB:-ORCLPDB1}
kafka=${LABKIT_GRAFANA_KAFKA_HOME:-/usr/local/kafka}
prefix=/opt/goldengate-grafana

fail() { printf 'ERROR: Grafana: %s\n' "$*" >&2; exit 1; }

read_admin_password() (
  [ -t 0 ] || fail "First start requires a terminal to set the ggadmin password."
  tty_state=$(stty -g 2>/dev/null < /dev/tty) ||
    fail "First start requires a terminal to set the ggadmin password."
  trap 'stty "$tty_state" < /dev/tty' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  stty -echo < /dev/tty
  printf 'Set ggadmin password: ' >&2
  IFS= read -r value < /dev/tty || fail "No password was entered."
  printf '\nConfirm ggadmin password: ' >&2
  IFS= read -r confirmation < /dev/tty || fail "No confirmation was entered."
  printf '\n' >&2
  [ "${#value}" -ge 8 ] || fail "Use at least 8 characters."
  [ "$value" = "$confirmation" ] || fail "Passwords do not match; rerun start.sh."
  printf '%s\n' "$value"
)

require_local_port() {
  mappings=$(docker port "$box" 3000/tcp) ||
    fail "The Grafana administrator login needs a localhost-only port mapping."
  if [ -z "$mappings" ] || printf '%s\n' "$mappings" | grep -qvE '^127\.0\.0\.1:[0-9]+$'; then
    fail "Use a localhost-only port mapping for the Grafana administrator login."
  fi
}

case "$pdb" in ""|*[!A-Z0-9_]*) fail "Invalid Source PDB." ;; esac
case "$kafka" in ""|*[!a-zA-Z0-9/_.-]*) fail "Invalid Kafka directory." ;; esac
case "$source" in ""|*[!a-zA-Z0-9_.-]*) fail "Invalid Source container." ;; esac
root=$(docker exec "$box" readlink -f "$prefix/current")
case "$root" in "$prefix"/embedded) ;; *) fail "Build the CentOS service with sh create_docker.sh first." ;; esac
docker exec "$box" test -f "$root/ready" || fail "Build the CentOS service with sh create_docker.sh first."
case "${1:-start}" in
  login)
    docker exec -u nobody "$box" sh -ec '
      login=lab-viewer
      file=viewer-password
      if [ -s "$1/state/grafana-login" ]; then
        login=$(cat "$1/state/grafana-login")
        file=grafana-password
      elif [ -s "$1/state/viewer-login" ]; then
        login=$(cat "$1/state/viewer-login")
      fi
      test -s "$1/state/$file"
      printf "User: %s\nPassword: " "$login"
      cat "$1/state/$file"
      printf "\n"
    ' _ "$root" || fail "Run start.sh first to set the Grafana login."
    exit
    ;;
  start) ;;
  *) fail "Usage: sh centos/grafana/start.sh [start|login]" ;;
esac

if ! docker exec -u nobody "$box" test -s "$root/state/grafana-password" ||
    docker exec -u nobody "$box" test -s "$root/state/grafana-login"; then
  require_local_port
fi

if docker exec -u nobody "$box" sh -c '
    test -s "$1/state/pid" && p=$(cat "$1/state/pid") || exit 1
    case "$p" in ""|*[!0-9]*) exit 1 ;; esac
    cmdline="/proc/$p/cmdline"
    test -r "$cmdline" || exit 1
    tr "\0" "\n" 2>/dev/null < "$cmdline" | grep -Fxq "$1/app/start_inside.py"' _ "$root"; then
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
  admin_input=
  if ! docker exec -u nobody "$box" test -s "$root/state/grafana-password"; then
    admin_password=$(read_admin_password) || exit 1
    admin_input=$(printf '%s\n' "$admin_password" |
      docker exec -i -u nobody "$box" sh -ec '
        umask 077
        input=$(mktemp "$1/state/.admin-input.XXXXXX")
        if ! cat > "$input"; then rm -f "$input"; exit 1; fi
        printf "%s\n" "$input"
      ' _ "$root")
    unset admin_password
  fi
  docker exec -u nobody "$box" rm -f "$root/state/latest-summary.json"
  if ! docker exec -d -u nobody -e KAFKA_HEAP_OPTS='-Xms64m -Xmx192m' "$box" sh -ec '
      umask 077
      if [ -n "$2" ]; then
        exec 3< "$2"
        rm -f "$2"
      else
        exec 3< /dev/null
      fi
      exec "$1/python/bin/python3" -B -u "$1/app/start_inside.py" <&3 3<&- >> "$1/state/inside.log" 2>&1
    ' _ "$root" "$admin_input"; then
    [ -z "$admin_input" ] || docker exec -u nobody "$box" rm -f "$admin_input"
    fail "Could not start the Grafana and CDC processes."
  fi
fi
i=0
while [ "$i" -lt 40 ]; do
  if docker exec -u nobody "$box" test -s "$root/state/latest-summary.json"; then
    echo "OK: Grafana Live and CDC bridge are ready inside $box."
    if docker port "$box" 3000/tcp 2>/dev/null | grep -q ':32300$'; then
      echo "Open locally: http://127.0.0.1:32300/d/cdc"
    fi
    exit 0
  fi
  i=$((i + 1))
  sleep 1
done
docker exec -u nobody "$box" tail -12 "$root/state/inside.log" || true
fail "Bridge did not become ready. Verify the Chapter 15 Source objects and Kafka topic."
