#!/bin/bash
#
# Rollback counterpart to deploy.sh. Called automatically on failure, but
# also usable standalone: ./destroy.sh <stage|all>.
#
# Stage 1 (node prep) and Stage 2 (RKE2 bootstrap) are not auto-rolled-back:
# stage 1 is OS-level config that's harmless to leave, and stage 2 tearing
# down means destroying the whole RKE2 cluster, which is destructive enough
# that it should never happen unattended just because a later stage failed.
# Stage 3/4 are plain Helm releases, so they're rolled back by re-running
# the same playbook with state=absent.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="$SCRIPT_DIR/ansible"

usage() {
  cat <<EOF
Usage: $(basename "$0") <stage>

  1     안내만 출력 (자동 롤백 없음)
  2     안내만 출력 (자동 롤백 없음 — RKE2 클러스터 파괴는 수동으로만)
  3     local-path-provisioner helm release 제거
  4     설치된 gateway helm release 전부 제거
  all   4 -> 3 -> 2 -> 1 순서로 롤백 시도
EOF
  exit 1
}

log() { echo "==> $*"; }

rollback_1() {
  log "[Stage 1] 자동 롤백 없음: hostname/sysctl/패키지 설치 같은 OS 레벨 변경이라 굳이 되돌릴 필요가 없습니다."
  log "           필요하면 해당 노드를 직접 확인하세요."
}

rollback_2() {
  log "[Stage 2] 자동 롤백 없음: helm CLI 설치는 그대로 둬도 무해합니다."
  log "           RKE2 클러스터 자체를 완전히 제거하려면 각 노드에서 아래를 직접 실행하세요:"
  log "             control_plane: /usr/local/bin/rke2-uninstall.sh"
  log "             workers:       /usr/local/bin/rke2-agent-uninstall.sh"
  log "           클러스터 전체를 파괴하는 동작이라 이 스크립트가 자동으로 실행하지 않습니다."
}

rollback_3() {
  log "[Stage 3] local-path-provisioner helm release 제거"
  (cd "$ANSIBLE_DIR" && ansible-playbook playbooks/03_deploy_storage.yml -e storage_state=absent)
}

rollback_4() {
  log "[Stage 4] gateway helm release 제거"
  (cd "$ANSIBLE_DIR" && ansible-playbook playbooks/04_deploy_gateway.yml -e gateway_state=absent)
}

[[ $# -eq 1 ]] || usage

case "$1" in
  1)         rollback_1 ;;
  2)         rollback_2 ;;
  3)         rollback_3 ;;
  4)         rollback_4 ;;
  all)
    rollback_4
    rollback_3
    rollback_2
    rollback_1
    ;;
  -h|--help) usage ;;
  *)         usage ;;
esac
