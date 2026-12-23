#!/bin/bash
# setup_env.sh - 제공 프로그램이 부팅 점검을 통과할 수 있는 실행 환경을 만든다.
#
# 사용법: 컨테이너 안에서 root로 한 번 실행한다. 여러 번 실행해도 결과가 같다.
#   AGENT_KEY_VALUE='<과제 명세 표에 적힌 시험 값>' bash setup_env.sh <agent-app-leak 경로>
# 시험 키 값은 이 저장소에 적지 않으려고 환경변수로 받는다.
set -euo pipefail

BIN_SRC=${1:?사용법: AGENT_KEY_VALUE=... setup_env.sh <agent-app-leak 경로>}
: "${AGENT_KEY_VALUE:?AGENT_KEY_VALUE 에 과제 명세의 시험 키 값을 넣는다}"
[ "$(id -u)" -eq 0 ] || { echo "root로 실행한다" >&2; exit 1; }

RUN_USER=agent-admin
AGENT_HOME=/home/$RUN_USER/agent-app
AGENT_LOG_DIR=/var/log/agent-app
HERE=$(cd "$(dirname "$0")" && pwd)

echo "[1/5] 관제에 쓰는 표준 명령"
# 명령이 이미 있으면 설치하지 않는다 (ps/top=procps, pstree=psmisc, ss=iproute2, script=bsdutils)
need=()
command -v top     >/dev/null || need+=(procps)
command -v pstree  >/dev/null || need+=(psmisc)
command -v ss      >/dev/null || need+=(iproute2)
command -v script  >/dev/null || need+=(bsdutils)
command -v python3 >/dev/null || need+=(python3)
command -v ufw     >/dev/null || need+=(ufw)
if [ ${#need[@]} -gt 0 ]; then
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "${need[@]}" >/dev/null
fi

echo "[2/5] 일반 사용자 $RUN_USER"
id "$RUN_USER" >/dev/null 2>&1 || useradd -m -s /bin/bash "$RUN_USER"

echo "[3/5] 폴더, 키 파일, 실행 파일"
install -d -o $RUN_USER -g $RUN_USER -m 750 "$AGENT_HOME" "$AGENT_HOME/upload_files" "$AGENT_HOME/bin" "$AGENT_LOG_DIR"
install -d -o $RUN_USER -g $RUN_USER -m 700 "$AGENT_HOME/api_keys"
printf '%s\n' "$AGENT_KEY_VALUE" > "$AGENT_HOME/api_keys/secret.key"
chown $RUN_USER:$RUN_USER "$AGENT_HOME/api_keys/secret.key"
chmod 600 "$AGENT_HOME/api_keys/secret.key"
install -o $RUN_USER -g $RUN_USER -m 750 "$BIN_SRC" "$AGENT_HOME/agent-app-leak"
install -o $RUN_USER -g $RUN_USER -m 750 "$HERE"/*.sh "$AGENT_HOME/bin/"

echo "[4/5] 새 셸에서도 읽히는 환경변수 (/etc/profile.d/agent-env.sh)"
# 바뀌지 않는 5개만 고정한다. 실험마다 바꾸는 MEMORY_LIMIT, CPU_MAX_OCCUPY, MULTI_THREAD_ENABLE은 실행할 때 준다.
cat > /etc/profile.d/agent-env.sh <<ENV
export AGENT_HOME=$AGENT_HOME
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys
export AGENT_LOG_DIR=$AGENT_LOG_DIR
ENV

echo "[5/5] 방화벽: 들어오는 연결은 15034/tcp만 허용"
# 프로그램이 0.0.0.0으로 듣기 때문에 공유 네트워크에서는 막아 두는 편이 안전하다.
# 컨테이너는 --cap-add NET_ADMIN이 있어야 규칙을 넣을 수 있다.
if ufw default deny incoming >/dev/null 2>&1 && ufw allow 15034/tcp >/dev/null 2>&1 \
   && ufw --force enable >/dev/null 2>&1; then
    ufw status | head -n 1
else
    echo "  방화벽을 켤 수 없는 환경이다. 방화벽 없이 계속한다."
fi
echo "준비 끝"
