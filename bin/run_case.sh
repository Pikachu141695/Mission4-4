#!/bin/bash
# run_case.sh - 설정 한 조합으로 프로그램을 한 번 실행하고, 시작부터 종료까지의 증거를 한 폴더에 모은다.
#
# 사용법: run_case.sh <이름> <MEMORY_LIMIT> <CPU_MAX_OCCUPY> <MULTI_THREAD_ENABLE> <최대 관찰 초> [관제 간격 초]
# 결과:   ${EVIDENCE_DIR:-~/evidence}/<이름>/
#   run.txt        설정, PID, 시작/종료 시각, 생존 시간, 종료 코드, 끝난 방식
#   console.log    터미널에 찍힌 출력
#   agent_app.log  프로그램이 AGENT_LOG_DIR에 남긴 자체 로그
#   monitor.log    monitor.sh 기록
set -u
umask 022
export LC_ALL=C
[ $# -ge 5 ] || { sed -n '2,9p' "$0" | cut -c3-; exit 2; }

NAME=$1 MAX=$5 INTERVAL=${6:-1}
export MEMORY_LIMIT=$2 CPU_MAX_OCCUPY=$3 MULTI_THREAD_ENABLE=$4
HERE=$(cd "$(dirname "$0")" && pwd)
DIR="${EVIDENCE_DIR:-$HOME/evidence}/$NAME"
mkdir -p "$DIR"
rm -f "$DIR"/*
cd "$AGENT_HOME" || exit 1
rm -f "$AGENT_LOG_DIR/agent_app.log"        # 이전 실행의 기록과 섞이지 않게 한다

# 커널 OOM Killer가 이 컨테이너에서 프로세스를 죽인 횟수. cgroup v2와 v1은 파일 이름이 다르다.
oom_kills() {
    cat /sys/fs/cgroup/memory.events /sys/fs/cgroup/memory/memory.oom_control 2>/dev/null \
        | awk '$1 == "oom_kill" {print $2; exit}'
}
now() { printf '%(%F %T)T.%s' "${1%.*}" "$(cut -c1-3 <<< "${1#*.}")"; }

oom_before=$(oom_kills)
start=$EPOCHREALTIME
# script는 가짜 터미널을 만들어 그 안에서 명령을 실행한다. 출력을 파일로 바로 돌리면(>)
# 강제 종료 직전의 마지막 줄이 남지 않기 때문에, 터미널에서 실행한 것과 같은 조건을 만든다.
# -e는 실행한 명령의 종료 코드를 그대로 돌려준다.
(
    script -qefc ./agent-app-leak "$DIR/console.raw" >/dev/null 2>&1
    echo "$? $EPOCHREALTIME" > "$DIR/end.tmp"
) &

# 실제 작업을 하는 자식 프로세스가 뜰 때까지 기다린 뒤 관제를 붙인다.
# 부팅 점검에서 떨어지면 자식이 금방 사라지므로 찾지 못한 채 넘어갈 수 있다.
worker=""
for _ in $(seq 100); do
    worker=$("$HERE/monitor.sh" -w 2>/dev/null) && break
    [ -e "$DIR/end.tmp" ] && break
    sleep 0.05
done
[ -n "$worker" ] && "$HERE/monitor.sh" -i "$INTERVAL" -p "$worker" -o "$DIR/monitor.log" 2>/dev/null &

ended="프로그램이 스스로 끝났다"
deadline=$(( ${start%.*} + MAX ))
while [ ! -e "$DIR/end.tmp" ] && (( ${EPOCHREALTIME%.*} < deadline )); do sleep 0.2; done
if [ ! -e "$DIR/end.tmp" ]; then
    ended="관찰 시간 ${MAX}초가 지나 run_case.sh가 SIGTERM을 보냈다"
    kill -TERM "$worker"
    for _ in $(seq 50); do [ -e "$DIR/end.tmp" ] && break; sleep 0.1; done
    [ -e "$DIR/end.tmp" ] || { ended="$ended. 5초 동안 끝나지 않아 SIGKILL을 보냈다"; kill -KILL "$worker"; }
fi
wait

read -r code end < "$DIR/end.tmp"
rm -f "$DIR/end.tmp"
tr -d '\r' < "$DIR/console.raw" | grep -v '^Script ' > "$DIR/console.log"
rm -f "$DIR/console.raw"
cp "$AGENT_LOG_DIR/agent_app.log" "$DIR/" 2>/dev/null

{
    echo "case        : $NAME"
    echo "settings    : MEMORY_LIMIT=$MEMORY_LIMIT CPU_MAX_OCCUPY=$CPU_MAX_OCCUPY MULTI_THREAD_ENABLE=$MULTI_THREAD_ENABLE"
    echo "worker pid  : ${worker:-none}"
    echo "start       : $(now "$start")"
    echo "end         : $(now "$end")"
    awk -v s="$start" -v e="$end" 'BEGIN { printf "lifetime    : %.1f s\n", e - s }'
    if (( code > 128 )); then
        echo "exit code   : $code (128 + $(( code - 128 )) = SIG$(kill -l $(( code - 128 ))))"
    else
        echo "exit code   : $code"
    fi
    echo "ended by    : $ended"
    echo "kernel oom_kill count in this container: before=${oom_before:-unknown} after=$(oom_kills)"
} | tee "$DIR/run.txt"
