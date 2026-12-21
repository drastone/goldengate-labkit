#!/usr/bin/env bash

if [ -z "${BASH_VERSION:-}" ] || shopt -qo posix 2>/dev/null; then
  if command -v bash >/dev/null 2>&1; then
    exec bash "$0" "$@"
  fi
  echo "ERROR: lab10_init.sh requires bash." >&2
  exit 1
fi

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_HOME="${LAB_HOME:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"
LAKEHOUSE_INIT="${LAB_HOME}/iceberg/init_lakehouse.sh"

if [ ! -x "${LAKEHOUSE_INIT}" ]; then
  echo "ERROR: Lakehouse initialization helper missing or not executable: ${LAKEHOUSE_INIT}" >&2
  echo "Download and extract the Lab Kit matching this lab, then rerun sh lab10_init.sh." >&2
  exit 1
fi

LAB_HOME="${LAB_HOME}" LAB_LOG_NAME=lab10 LAB_LOG_STAGE=lab10-init \
  bash "${LAKEHOUSE_INIT}" "$@"
