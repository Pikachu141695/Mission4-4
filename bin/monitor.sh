#!/bin/bash
# monitor.sh - agent-app-leak 프로세스 하나의 상태를 일정 간격으로 한 줄씩 남기는 관제 스크립트
#
# 사용법: monitor.sh [-i 간격초] [-n 횟수] [-o 로그파일] [-p PID] [-w]
#   monitor.sh -i 1 -o "$AGENT_LOG_DIR/monitor.log"   1초마다, 대상이 사라질 때까지
#   monitor.sh -i 0.1 -n 600                          0.1초마다 600줄을 화면에
#   monitor.sh -w                                     대상 PID만 출력 (top -p, ps -L -p 에 넘길 때)
# 종료 코드: 0 횟수를 다 채움 / 1 대상이 없거나 도중에 사라짐 / 2 사용법 오류
#
# ps를 반복해서 부르지 않는 이유
#   ps의 %CPU는 "프로세스가 시작된 뒤의 평균"이라 0.1초짜리 급상승이 묻힌다.
#   0.1초마다 ps를 새로 띄우면 관제하는 쪽이 CPU를 쓴다.
#   그래서 ps가 읽는 원본인 /proc을 셸 내장 명령(read)으로 직접 읽고, 직전 값과의 차이로 계산한다.
set -u
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin

NAME=agent-app-leak
INTERVAL=1
COUNT=0
OUT=/dev/stdout
PID=""
FIND_ONLY=no
APP_LOG="${AGENT_LOG_DIR:-/var/log/agent-app}/agent_app.log"

usage() { sed -n '2,9p' "$0" | cut -c3-; exit 2; }
while getopts "i:n:o:p:w" opt; do
    case $opt in
        i) INTERVAL=$OPTARG ;;
        n) COUNT=$OPTARG ;;
        o) OUT=$OPTARG ;;
        p) PID=$OPTARG ;;
        w) FIND_ONLY=yes ;;
        *) usage ;;
    esac
done
[[ $INTERVAL =~ ^[0-9]+(\.[0-9]+)?$ && $COUNT =~ ^[0-9]+$ ]] || usage

# ---------------------------------------------------------------
# 1. 대상 찾기
#    이름이 같은 프로세스가 둘 뜬다. 부모는 RSS 2MB 정도로 자식이 끝나기만 기다리고,
#    메모리와 CPU를 쓰는 쪽은 자식이다. 그래서 "부모도 같은 이름인 프로세스"를 고른다.
# ---------------------------------------------------------------
find_worker() {
    local p parent
    for p in $(pgrep -x "$NAME"); do
        parent=$(ps -o ppid= -p "$p" | tr -d ' ')
        if [ "$(ps -o comm= -p "${parent:-0}" 2>/dev/null)" = "$NAME" ]; then
            echo "$p"
            return 0
        fi
    done
    return 1
}
if [ -z "$PID" ]; then
    PID=$(find_worker) || { echo "[ERROR] $NAME 프로세스가 없다" >&2; exit 1; }
fi
[ "$FIND_ONLY" = yes ] && { echo "$PID"; exit 0; }

# ---------------------------------------------------------------
# 2. 실행 중에 바뀌지 않는 값
# ---------------------------------------------------------------
PAGE=$(getconf PAGESIZE)
MEM_TOTAL_KB=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
LIMIT_MB=$(tr '\0' '\n' < "/proc/$PID/environ" 2>/dev/null | sed -n 's/^MEMORY_LIMIT=//p')
LIMIT_MB=${LIMIT_MB:-0}

# ---------------------------------------------------------------
# 3. 읽기 함수
# ---------------------------------------------------------------
# 대상 프로세스의 현재 값. 프로세스가 사라졌으면 1을 돌려준다.
read_process() {
    local line f run _
    { read -r line < "/proc/$PID/stat"; } 2>/dev/null || return 1
    # shellcheck disable=SC2086  # 공백으로 나누는 것이 목적이다
    set -- ${line##*) }                  # 이름에 공백이 있어도 되도록 마지막 ')' 뒤부터 쓴다
    STATE=$1 THREADS=${18}
    VSZ_KB=$(( ${21} / 1024 ))           # 예약한 주소 공간
    RSS_KB=$(( ${22} * PAGE / 1024 ))    # 실제 물리 메모리에 올라와 있는 크기
    [ "$STATE" = Z ] && return 1         # 이미 끝나고 부모가 거두기만 기다리는 상태
    CPU_NS=0                             # 모든 스레드가 CPU에서 실제로 돈 시간의 합(나노초)
    for f in /proc/"$PID"/task/*/schedstat; do
        { read -r run _ < "$f"; } 2>/dev/null && (( CPU_NS += run ))
    done
    return 0
}

# 서버 전체 값. 특정 프로세스 문제인지 서버 전체 부하인지 가르는 데 쓴다.
read_system() {
    local _ u n s i w q sq st key val
    read -r _ u n s i w q sq st _ < /proc/stat
    SYS_BUSY=$(( u + n + s + q + sq ))
    SYS_TOTAL=$(( SYS_BUSY + i + w + st ))
    while read -r key val _; do
        [ "$key" = MemAvailable: ] && { AVAIL_MB=$(( val / 1024 )); break; }
    done < /proc/meminfo
}

# 1초에 한 번이면 충분한 값: 프로그램 로그가 마지막으로 갱신된 뒤 지난 시간
read_log_idle() {
    local mtime
    mtime=$(stat -c %Y "$APP_LOG" 2>/dev/null) && LOG_IDLE="$(( $1 - mtime ))s" || LOG_IDLE=none
}

# 60초에 한 번이면 충분한 값: 디스크 여유와 방화벽
# ufw status는 root만 실행할 수 있어서 일반 계정도 읽을 수 있는 설정 파일을 본다.
read_slow() {
    DISK=$(df -h --output=avail / | tail -n 1 | tr -d ' ')
    if grep -qs '^ENABLED=yes' /etc/ufw/ufw.conf; then FIREWALL=active; else FIREWALL=inactive; fi
}

# 정수 연산만 있는 bash에서 소수 한 자리를 쓰기 위한 도우미: 594 -> 59.4
tenth() { printf -v "$1" '%d.%d' $(( $2 / 10 )) $(( $2 % 10 )); }

# ---------------------------------------------------------------
# 4. 반복 측정
# ---------------------------------------------------------------
exec 3>> "$OUT"
exec {TICK}<> <(:)                       # 아무것도 오지 않는 파이프. sleep을 새로 띄우지 않고 쉬는 데 쓴다.
step_us=$(awk -v i="$INTERVAL" 'BEGIN { printf "%d", i * 1000000 }')
LOG_IDLE=none last_idle=0 last_slow=0 lines=0

read_process || { echo "[ERROR] PID $PID 가 없다" >&2; exit 1; }
read_system
prev_us=${EPOCHREALTIME/./} prev_ns=$CPU_NS prev_busy=$SYS_BUSY prev_total=$SYS_TOTAL
next_us=$(( prev_us + step_us ))

while :; do
    # 다음 측정 시각까지 쉰다. "간격만큼 쉬기"가 아니라 "정해 둔 시각까지 쉬기"라서 오차가 쌓이지 않는다.
    wait_us=$(( next_us - ${EPOCHREALTIME/./} ))
    if (( wait_us > 0 )); then
        printf -v wait_s '%d.%06d' $(( wait_us / 1000000 )) $(( wait_us % 1000000 ))
        read -r -t "$wait_s" -u "$TICK" _
    fi
    (( next_us += step_us ))

    now=$EPOCHREALTIME
    now_s=${now%.*} now_us=${now/./}
    printf -v stamp '%(%F %T)T' "${now%.*}"
    ms=${now#*.} ms=${ms:0:3}

    if ! read_process; then
        echo "[$stamp.$ms] PROCESS:$NAME PID:$PID GONE" >&3
        exit 1
    fi
    read_system
    (( now_s != last_idle )) && { read_log_idle "$now_s"; last_idle=$now_s; }
    (( now_s - last_slow >= 60 )) && { read_slow; last_slow=$now_s; }

    # CPU%: 이번 구간에 CPU에서 돈 시간 / 구간 길이. 100%는 코어 1개를 꽉 쓴 것이다(top과 같은 기준).
    d_us=$(( now_us - prev_us )) d_ns=$(( CPU_NS - prev_ns ))
    (( d_ns < 0 )) && d_ns=0             # 스레드가 끝나면 합이 줄 수 있다
    tenth CPU $(( d_ns / d_us ))
    d_total=$(( SYS_TOTAL - prev_total ))
    (( d_total < 1 )) && d_total=1
    tenth SYS_CPU $(( (SYS_BUSY - prev_busy) * 1000 / d_total ))

    tenth MEM $(( RSS_KB * 1000 / MEM_TOTAL_KB ))
    tenth RSS $(( RSS_KB * 10 / 1024 ))
    tenth VSZ $(( VSZ_KB * 10 / 1024 ))
    if (( LIMIT_MB > 0 )); then tenth USE $(( RSS_KB * 1000 / 1024 / LIMIT_MB )); else USE=0.0; fi

    printf '[%s.%s] PROCESS:%s PID:%s CPU:%s%% MEM:%s%% RSS:%sMB VSZ:%sMB LIMIT_USE:%s%% THREADS:%s STATE:%s LOG_IDLE:%s SYS_CPU:%s%% SYS_AVAIL:%sMB DISK:%s FIREWALL:%s\n' \
        "$stamp" "$ms" "$NAME" "$PID" "$CPU" "$MEM" "$RSS" "$VSZ" "$USE" "$THREADS" "$STATE" \
        "$LOG_IDLE" "$SYS_CPU" "$AVAIL_MB" "$DISK" "$FIREWALL" >&3

    prev_us=$now_us prev_ns=$CPU_NS prev_busy=$SYS_BUSY prev_total=$SYS_TOTAL
    (( ++lines == COUNT )) && exit 0
done
