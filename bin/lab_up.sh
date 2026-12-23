#!/bin/bash
# lab_up.sh - 실험용 컨테이너 하나를 만들고 실행 환경까지 준비한다. Docker가 있는 호스트에서 실행한다.
#
# 사용법: AGENT_KEY_VALUE='<과제 명세의 시험 값>' bin/lab_up.sh <컨테이너 이름> <agent-app-leak 경로> [docker run 추가 옵션...]
#
# --init              PID 1에 고아 프로세스를 거둬 주는 작은 init을 둔다. 없으면 끝난 프로세스가 좀비로 남는다.
# --cap-add NET_ADMIN 컨테이너 안에서 UFW 규칙을 넣을 수 있게 한다.
# -p 를 쓰지 않음     15034 포트를 호스트 밖으로 열지 않는다.
set -euo pipefail
NAME=${1:?컨테이너 이름} APP=$(realpath "${2:?agent-app-leak 경로}")
: "${AGENT_KEY_VALUE:?AGENT_KEY_VALUE 에 과제 명세의 시험 키 값을 넣는다}"
shift 2
HERE=$(cd "$(dirname "$0")" && pwd)

docker run -d --init --cap-add NET_ADMIN --name "$NAME" --hostname "$NAME" \
    -v "$APP:/materials/agent-app-leak:ro" -v "$HERE:/repo-bin:ro" "$@" \
    "${IMAGE:-ubuntu:24.04}" sleep infinity >/dev/null
docker exec -e AGENT_KEY_VALUE "$NAME" bash /repo-bin/setup_env.sh /materials/agent-app-leak
