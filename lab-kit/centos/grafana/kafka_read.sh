#!/bin/sh
set -eu

usage() {
  echo "Usage: sh kafka_read.sh TOPIC START_OFFSET [--summary]" >&2
  exit 2
}
case "$#:${3:-}" in 2:|3:--summary) ;; *) usage ;; esac
case "$2" in ''|*[!0-9]*) usage ;; esac
summary=${3:-}

set -- /usr/local/kafka/bin/kafka-console-consumer.sh \
  --bootstrap-server 127.0.0.1:9092 --topic "$1" \
  --partition 0 --offset "$2" --max-messages 10 --timeout-ms 15000 \
  --property print.offset=true --consumer-property enable.auto.commit=false

if [ "$summary" = --summary ]; then
  script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
  exec docker exec -i demo_centos /opt/goldengate-grafana/embedded/python/bin/python3 \
    -B - "$@" < "$script_dir/kafka_read_summary.py"
fi
exec docker exec demo_centos "$@"
