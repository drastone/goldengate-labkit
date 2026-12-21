#!/usr/bin/env bash
set -eu

LAB_HOME="${LAB_HOME:-$(cd "$(dirname "$0")/.." && pwd)}"
export LAB_HOME
export LAB12_ROLE=target TARGET_DB_CONTAINER=demo_otrg_23ai HOST_ORDS_PORT=36080
export LAB12_LOG_DIR="${LAB_HOME}/logs/lab13/target"
exec bash "${LAB_HOME}/labs/lab12/check_lab12.sh" "$@"
