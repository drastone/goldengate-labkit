#!/bin/sh
set -eu
container=${LABKIT_BIGDATA_CONTAINER:-demo_centos}
root=/opt/goldengate-grafana/current
case "${1:-}" in run_demo|set_rule) command="$1"; shift ;; *)
  echo "Usage: sh centos/grafana/lab.sh run_demo --yes | set_rule <rule> [value]" >&2
  exit 2 ;;
esac
exec docker exec -u nobody "$container" "$root/python/bin/python3" -B "$root/app/$command.py" "$@"
