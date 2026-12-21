#!/usr/bin/env bash

if [ -z "${BASH_VERSION:-}" ] || shopt -qo posix 2>/dev/null; then
  if command -v bash >/dev/null 2>&1; then
    exec bash "$0" "$@"
  fi
  echo "ERROR: init_apex_ords.sh requires bash." >&2
  exit 1
fi

set -Eeuo pipefail

LAB_HOME="${LAB_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export LAB_HOME
LAB12_DIR="${LAB_HOME}/labs/lab12"
LAB12_LOG_DIR="${LAB12_LOG_DIR:-${LAB_HOME}/logs/apex-ords}"
source "${LAB12_DIR}/lab12_common.sh"

lab12_begin_stage "apex-ords-init"

lab12_log "INFO: Prepare APEX/ORDS on both reader-lab databases."
lab12_log "INFO: Source business apps -> http://localhost:35080/ords/"
lab12_log "INFO: Target information apps and OGG Console -> http://localhost:36080/ords/"

bash "${LAB12_DIR}/lab12_setup_db.sh" source demo_osrc_23ai 35080
bash "${LAB12_DIR}/lab12_setup_db.sh" target demo_otrg_23ai 36080

lab12_log "OK: Source and Target APEX/ORDS environments are ready."
lab12_log "NEXT: open Source http://localhost:35080/ords/ or Target http://localhost:36080/ords/apex."
lab12_finish_stage
