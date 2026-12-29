#!/bin/sh
set -eu

if [ "$#" -ne 2 ] || { [ "$2" != latest ] && [ "$2" != earliest ]; }; then
  echo "Usage: sh kafka_offsets.sh TOPIC <latest|earliest>" >&2
  exit 2
fi

exec docker exec demo_centos \
  /usr/local/kafka/bin/kafka-get-offsets.sh \
  --bootstrap-server 127.0.0.1:9092 --topic "$1" --time "$2"
