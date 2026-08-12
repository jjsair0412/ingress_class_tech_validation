#!/bin/bash
#
# Runs a single numbered playbook, or all of them in order, and rolls back
# whatever this run actually applied if a stage fails. The rollback itself
# is delegated to destroy.sh so install/uninstall logic isn't duplicated.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="$SCRIPT_DIR/ansible"
DESTROY_SH="$SCRIPT_DIR/destroy.sh"

declare -A STAGE_FILE=(
  [1]="01_setup_nodes.yml"
  [2]="02_deploy_rke2.yml"
  [3]="03_deploy_storage.yml"
  [4]="04_deploy_gateway.yml"
  [5]="05_do_test.yml"
  [6]="06_force_restart_rke2.yml"
  [all]="전체 실행 (1 -> 2 -> 3 -> 4)"
)
declare -A STAGE_DESC=(
  [1]="노드 초기 세팅 (common)"
  [2]="RKE2 부트스트랩 + helm CLI 설치 (rke2)"
  [3]="스토리지 클래스 설치 (local-path-provisioner)"
  [4]="Ingress Gateway 설치 (gateway)"
  [5]="테스트 실행 (test)"
  [6]="RKE2 강제 재시작 (rke2)"
  [all]="전체 실행 (1 -> 2 -> 3 -> 4 -> 5) # force restart 제외"
)
STAGE_ORDER=(1 2 3 4 5 6)

usage() {
  cat <<EOF
Usage: $(basename "$0") <stage>

  1     ${STAGE_DESC[1]}
  2     ${STAGE_DESC[2]}
  3     ${STAGE_DESC[3]}
  4     ${STAGE_DESC[4]}
  5     ${STAGE_DESC[5]}
  6     ${STAGE_DESC[6]}
  all   1 -> 2 -> 3 -> 4 -> 5 순서로 전체 실행 # force restart 제외

실패한 스테이지가 발생하면, 이번 실행에서 이미 적용된 스테이지를
역순으로 자동 롤백합니다 (destroy.sh 위임).
EOF
  exit 1
}

log() { echo "==> $*"; }
err() { echo "!! $*" >&2; }

run_stage() {
  local n="$1"
  log "[Stage $n] ${STAGE_DESC[$n]} 실행 (${STAGE_FILE[$n]})"
  (cd "$ANSIBLE_DIR" && ansible-playbook "playbooks/${STAGE_FILE[$n]}" --ask-pass)
}

rollback_stages() {
  # Rolls back the given stage numbers in reverse order.
  local -a stages=("$@")
  local i

  if [[ ${#stages[@]} -eq 0 ]]; then
    log "롤백할 스테이지가 없습니다 (Stage 1에서 바로 실패)."
    return
  fi

  for (( i=${#stages[@]}-1; i>=0; i-- )); do
    log "[Stage ${stages[$i]}] 롤백 실행"
    "$DESTROY_SH" "${stages[$i]}"
  done
}

run_sequence() {
  local -a targets=("$@")
  local -a applied=()
  local stage

  for stage in "${targets[@]}"; do
    if run_stage "$stage"; then
      applied+=("$stage")
    else
      applied+=("$stage") # 실패한 스테이지도 롤백 대상에 포함 (부분 적용 가능성)
      err "[Stage $stage] 실패. 이번 실행에서 적용된 스테이지(${applied[*]})를 역순으로 롤백합니다."
      rollback_stages "${applied[@]}"
      exit 1
    fi
  done

  log "완료: ${targets[*]}"
}

[[ $# -eq 1 ]] || usage
command -v ansible-playbook >/dev/null 2>&1 || { err "ansible-playbook을 찾을 수 없습니다."; exit 1; }

case "$1" in
  1|2|3|4|5|6)   run_sequence "$1" ;;
  all)       run_sequence "${STAGE_ORDER[@]}" ;;
  -h|--help) usage ;;
  *)         usage ;;
esac