#!/usr/bin/env bash
set -eu

# Compatibility entry point for existing automation.
lab_home="${LAB_HOME:-$(cd "$(dirname "$0")/../.." && pwd)}"
export LAB12_LOG_DIR="${LAB12_LOG_DIR:-${lab_home}/logs/lab12}"
exec bash "${lab_home}/apex-ords/init_apex_ords.sh" "$@"
