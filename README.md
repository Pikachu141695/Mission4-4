# Mission4-4: 컴퓨터가 갑자기 느려지거나 멈췄을 때 원인 찾아 고치기

제공된 프로그램 `agent-app-leak`을 격리된 컨테이너에서 실행하고, 세 가지 장애(메모리 누수, CPU 과점유, 교착상태)의 원인을 관제 데이터와 로그로 추론한 기록입니다.
명세에 `agent-leak-app`으로 적힌 프로그램의 실제 파일 이름이 `agent-app-leak`이라, 로그와 `ps`에는 이 이름으로 나옵니다.

## 결과 한눈에

| 장애 | 결정적 로그 | 추론한 원인 | 조치 | Before → After | 리포트 |
|---|---|---|---|---|---|
| 메모리 누수 | `SELF-TERMINATED (Memory Limit Exceeded)` | 다 쓴 데이터를 놓아주지 않아 3초마다 25MB씩 쌓인다 | `MEMORY_LIMIT` 256 → 512 | 32.4초에 강제 종료 → 179.7초 이상 생존 | [issue-1](docs/issue-1-oom.md) |
| CPU 과점유 | `WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM)` | 허용 부하(80%)가 Watchdog 기준(약 50%)보다 높다 | `CPU_MAX_OCCUPY` 80 → 50 | 30.4초에 중단 → 179.7초 이상 생존 | [issue-2](docs/issue-2-cpu.md) |
| 교착상태 | `WAITING for [Socket_Pool_B]... (Status: BLOCKED)` | 두 스레드가 락을 반대 순서로 잡는다 | `MULTI_THREAD_ENABLE` true → false | 10회 중 10회 정지 → 10회 중 0회 | [issue-3](docs/issue-3-deadlock.md) |
| 보너스 | `Preempted` 기록 없이 A, B, C 순서로 완료 | 이 환경에서는 FCFS 패턴 | - | - | [analysis](docs/analysis-scheduling.md) |

## 요구사항과 증거

| 요구사항 | 위치 | 결정적인 실제 출력 |
|---|---|---|
| 이슈 리포트 3건 (현상, 재현과 증거, 원인, 조치, 결과 확인) | [docs/](docs) 세 파일의 1~4절 | 세 파일 모두 명세의 템플릿 4개 절을 따름 |
| OOM: 물리 메모리 상승을 `monitor.sh`로 관측 | [핵심 증거 1](#핵심-증거-1-oom), [issue-1 2.1](docs/issue-1-oom.md#21-monitorsh-관제-로그-rss가-줄지-않고-계속-늘었다) | `RSS:20.6MB` → `RSS:270.6MB`, `늘어난 횟수 10, 줄어든 횟수 0` |
| OOM: 종료 직전과 직후의 핵심 로그 | [핵심 증거 1](#핵심-증거-1-oom) | `[MemoryGuard] Memory limit exceeded (275MB >= 256MB)` |
| OOM: `MEMORY_LIMIT` 전후 비교 (최소 2회) | [issue-1 4.2~4.3](docs/issue-1-oom.md#42-before--after) | 256: `exit code   : 137`, 512: 179.7초 생존. 값 9개로 비교 |
| CPU: 특정 프로세스의 급상승 구간 | [핵심 증거 2](#핵심-증거-2-cpu), [issue-2 2.1~2.3](docs/issue-2-cpu.md#21-monitorsh-관제-로그-이-프로세스의-cpu만-올라갔다) | `CPU:58.4%` (서버 전체 `SYS_CPU:15.3%` 중 14.6%) |
| CPU: 오류가 아니라 Watchdog의 보호 조치임을 입증 | [issue-2 3.1](docs/issue-2-cpu.md#31-오류가-아니라-보호-조치라는-근거) | `CPU Threshold Violated! (58.00000000000001%)`, `exit code   : 143` |
| CPU: `CPU_MAX_OCCUPY` 전후 비교 | [issue-2 4.2~4.3](docs/issue-2-cpu.md#42-before--after) | 80: 30.4초 중단, 50: 179.7초 생존. 값 7개, 28회 실행 |
| Deadlock: PID 존재 | [핵심 증거 3](#핵심-증거-3-deadlock) | `ps -ef`에 PID 898 |
| Deadlock: CPU와 메모리 정체 (`top -H`, `ps -L`) | [issue-3 2.2~2.3](docs/issue-3-deadlock.md#22-스레드별-상태-30초-간격으로-봐도-cpu와-메모리가-그대로다) | `169 CPU:0.0% RSS:20.5MB VSZ:170.1MB THREADS:3 STATE:S` |
| Deadlock: 마지막 로그 지점 | [핵심 증거 3](#핵심-증거-3-deadlock) | `WAITING for [Shared_Memory_A]... (Status: BLOCKED)` |
| Deadlock: 스레드와 락 대기의 논리적 증명 | [3-3](#3-3-교착상태-4대-조건과-로그), [issue-3 3.1](docs/issue-3-deadlock.md#31-로그로-증명하기) | 세 스레드 모두 `futex`, `TIMEOUT` `none`, `15->15` |
| Deadlock: `MULTI_THREAD_ENABLE` 비교 | [issue-3 4.2](docs/issue-3-deadlock.md#42-before--after) | true 10/10 정지, false 0/10 |
| 보너스: 스케줄링 추론 | [5](#5-스케줄링-기법의-징후-보너스), [analysis](docs/analysis-scheduling.md) | `AAAAABBBBBCCCCC  교체 2회` |
| 사전 준비 조건 | [실행 환경](#실행-환경과-사전-조건) | `All Boot Checks Passed!` |
| 목표 1 메모리 구조와 누수의 영향 | [1-1 ~ 1-4](#1-1-메모리-구조-rss와-vsz) | 이웃 작업의 읽기 시간 16ms → 156ms |
| 목표 2 CPU 과점유와 지연의 원리 | [2-1 ~ 2-3](#2-1-cpu-과점유가-지연을-만드는-원리) | 같은 일이 0.14초 → 0.53초 |
| 목표 3 교착상태의 개념과 진단 | [3-1 ~ 3-5](#3-1-프로세스와-스레드) | `판정: 진행 없음` |
| 목표 4 육하원칙과 이슈로 소통 | [4](#4-육하원칙과-github-issue) | 리포트마다 육하원칙 표 |
| 장애가 겹칠 때의 우선순위와 판단 근거 | [7](#7-장애가-겹칠-때의-판정-순서) | 셋을 겹치면 OOM만 나타남: `LOCK ACQUIRED` 0줄 |
| 재수행 시 바꾼 절차와 배운 점 | [8](#8-다시-실행하면서-바꾼-절차와-배운-점) | 위험 설정 두 개 동시 실행 → 케이스마다 하나씩 |

## 실행 환경과 사전 조건

- **실습 서버:** 리눅스 가상 머신(CPU 4코어, 메모리 16GB, 스왑 없음) 위의 Docker 컨테이너. 케이스마다 컨테이너를 하나씩 썼습니다.
- **이미지:** `ubuntu:24.04`. `ubuntu:22.04`에서는 ``version `GLIBC_2.38' not found`` 오류로 실행되지 않습니다. 반복 실행([repeats.txt](evidence/repeats.txt))과 스케줄링 비교의 일부만 같은 이미지에 `ps`, `top` 같은 도구를 미리 넣은 것을 썼습니다.
- **격리:** 15034 포트를 컨테이너 밖으로 열지 않았고, 컨테이너 안의 방화벽(UFW)도 15034/tcp만 허용합니다.
- **지킨 제약:** 프로그램은 실행하고 관찰하기만 했습니다. 디컴파일이나 내부 분석은 하지 않았습니다. 프로그램 파일과 시험 키 값은 저장소에 넣지 않았습니다.

준비는 [bin/setup_env.sh](bin/setup_env.sh)가 합니다. 조건을 하나씩 어겨 실행한 결과가 오른쪽 칸입니다. 모두 종료 코드 1로 거부됐습니다([boot-checks.txt](evidence/boot-checks.txt)).

| 항목 | 맞춘 값 | 통과 또는 거부 로그 |
|---|---|---|
| 실행 계정 | `agent-admin` (uid 1001) | root로 실행: `Running as 'root' is forbidden.` |
| `AGENT_HOME` | `/home/agent-admin/agent-app` | 없으면: `Critical Env 'AGENT_HOME' is missing.` |
| `AGENT_PORT` | 15034 | 8080이면: `Port mismatch (Expected 15034, Got 8080)` |
| `AGENT_UPLOAD_DIR` | `$AGENT_HOME/upload_files` | 다른 경로면: `Upload Path Mismatch.` |
| `AGENT_KEY_PATH`, `secret.key` | `$AGENT_HOME/api_keys` | 통과: `Verified 'secret.key' with correct key string.` |
| `AGENT_LOG_DIR` | `/var/log/agent-app` | 통과: `Log directory is writable: /var/log/agent-app` |
| `MEMORY_LIMIT` | 50~512, 실행할 때 지정 | 600이면: `MEMORY_LIMIT too high (600MB). Maximum: 512MB` |
| `CPU_MAX_OCCUPY` | 10~100, 실행할 때 지정 | 5이면: `CPU_MAX_OCCUPY too low (5%). Minimum: 10%` |
| `MULTI_THREAD_ENABLE` | true 또는 false | 통과: `MULTI_THREAD_ENABLE=False` |
| 네트워크 | `0.0.0.0:15034` | 통과: `Port 15034 is available.` |

## 재현 방법

```bash
# 1) 실험용 컨테이너 만들기. 키 값은 과제 명세의 사전 준비 표에 있다 (약 20초)
export AGENT_KEY_VALUE='<과제 명세 표의 시험 값>'
bin/lab_up.sh m44-lab <agent-app-leak 경로>

# 2) 한 조합 실행: 이름, MEMORY_LIMIT, CPU_MAX_OCCUPY, MULTI_THREAD_ENABLE, 최대 관찰 초, 관제 간격 초
run() { docker exec -u agent-admin m44-lab bash -lc 'cd $AGENT_HOME && bin/run_case.sh "$@"' _ "$@"; }
run oom-before      256 50 false 180 1
run oom-after       512 50 false 180 1
run cpu-before      512 80 false 180 0.1
run cpu-after       512 50 false 180 0.1
run deadlock-before 512 50 true  180 1
run deadlock-after  512 50 false 180 1

# 3) 기록 꺼내기: 케이스마다 run.txt, console.log, agent_app.log, monitor.log
docker cp m44-lab:/home/agent-admin/evidence/. ./my-evidence/
```

`monitor.sh`는 1초(CPU 케이스는 0.1초)마다 한 줄을 남깁니다.

| 항목 | 뜻 |
|---|---|
| `CPU` / `SYS_CPU` | 이 프로세스의 CPU 사용률(코어 1개 = 100%) / 서버 전체 사용률 |
| `RSS` / `VSZ` | 실제로 쓰는 물리 메모리 / 예약한 주소 공간 |
| `MEM` / `LIMIT_USE` | RSS ÷ 서버 메모리 / RSS ÷ `MEMORY_LIMIT` |
| `STATE`, `THREADS`, `LOG_IDLE` | 프로세스 상태, 스레드 수, 프로그램 로그가 멈춘 지 몇 초인지 |

## 핵심 증거 1: OOM

`MEMORY_LIMIT=256`에서 RSS가 계속 늘다가 프로세스가 사라졌습니다. 전체 분석은 [issue-1](docs/issue-1-oom.md)에 있습니다.
아래의 `monitor.sh` 줄은 `PROCESS` 칸과 `STATE` 이후 칸을 잘라 옮긴 것입니다.

```text
[2026-12-23 10:02:46.781] PID:927 CPU:0.0% MEM:0.1% RSS:20.6MB VSZ:26.0MB LIMIT_USE:8.0% THREADS:1
[2026-12-23 10:02:55.781] PID:927 CPU:0.0% MEM:0.5% RSS:95.6MB VSZ:101.0MB LIMIT_USE:37.3% THREADS:1
[2026-12-23 10:03:04.781] PID:927 CPU:0.0% MEM:1.0% RSS:170.6MB VSZ:176.1MB LIMIT_USE:66.6% THREADS:1
[2026-12-23 10:03:16.781] PID:927 CPU:0.0% MEM:1.6% RSS:270.6MB VSZ:276.1MB LIMIT_USE:105.7% THREADS:1
[2026-12-23 10:03:17.781] PID:927 GONE
...
2026-12-23 10:03:16,867 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)
2026-12-23 10:03:16,868 [CRITICAL] [MemoryGuard] Self-terminating process 927 to prevent system instability.
>>> [SYSTEM] SELF-TERMINATED (Memory Limit Exceeded) <<<
Killed
exit code   : 137 (128 + 9 = SIGKILL)
kernel oom_kill count in this container: before=0 after=0
```

`MEMORY_LIMIT=512`로 올리자 한도에 닿을 때 종료하지 않고 캐시를 비웠습니다.

```text
2026-12-23 10:03:47,684 [WARNING] [MemoryWorker] Memory Usage Reached Limit (525MB). Starting cleanup...
2026-12-23 10:03:47,694 [INFO] [System] Memory Cache Flushed. Process Stabilized.

>>> [SYSTEM] MEMORY RECOVERED (Cache Cleared) <<<
[2026-12-23 10:03:47.794] PID:926 CPU:1.5% MEM:0.1% RSS:20.7MB VSZ:170.1MB LIMIT_USE:4.0% THREADS:3
[2026-12-23 10:03:48.794] PID:926 CPU:0.0% MEM:0.1% RSS:20.7MB VSZ:170.1MB LIMIT_USE:4.0% THREADS:3
lifetime    : 179.7 s
exit code   : 143 (128 + 15 = SIGTERM)
ended by    : 관찰 시간 180초가 지나 run_case.sh가 SIGTERM을 보냈다
```

## 핵심 증거 2: CPU

`CPU_MAX_OCCUPY=80`에서 부하가 단계마다 커지다가 50%를 넘자 Watchdog이 중단했습니다. 전체 분석은 [issue-2](docs/issue-2-cpu.md)에 있습니다.

```text
10:03:05.535] PID:947 CPU:34.0% RSS:20.7MB SYS_CPU:14.2%
10:03:08.635] PID:947 CPU:40.8% RSS:20.7MB SYS_CPU:14.6%
10:03:11.734] PID:947 CPU:48.4% RSS:20.7MB SYS_CPU:15.0%
10:03:14.834] PID:947 CPU:58.4% RSS:20.7MB SYS_CPU:15.3%
2026-12-23 10:03:14,756 [INFO] [CpuWorker] Current Load: 58.00%
2026-12-23 10:03:14,856 [CRITICAL] [CpuWorker] CPU Threshold Violated! (58.00000000000001%).

>>> [SYSTEM] WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM) <<<
exit code   : 143 (128 + 15 = SIGTERM)
ended by    : 프로그램이 스스로 끝났다
```

`CPU_MAX_OCCUPY=50`에서는 50%에 닿으면 스스로 내려갔고 중단되지 않았습니다.

```text
2026-12-23 10:03:08,327 [INFO] [CpuWorker] Peak reached (50.00%). Starting cooldown...
2026-12-23 10:03:45,535 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
lifetime    : 179.7 s
ended by    : 관찰 시간 180초가 지나 run_case.sh가 SIGTERM을 보냈다
```

## 핵심 증거 3: Deadlock

프로세스는 살아 있는데 로그가 `BLOCKED` 두 줄에서 멈췄습니다. 전체 분석은 [issue-3](docs/issue-3-deadlock.md)에 있습니다.

```text
agent-a+     878     877  0 10:02 pts/0    00:00:00 ./agent-app-leak
agent-a+     898     878  0 10:02 pts/0    00:00:00 ./agent-app-leak
2026-12-23 10:02:51,731 [INFO] [AgentWorker][Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)
2026-12-23 10:02:51,732 [INFO] [AgentWorker][Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)
2026-12-23 10:02:53,734 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
2026-12-23 10:02:53,734 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
TID     STATE WCHAN                SYSCALL    FUTEX_ADDR       TIMEOUT  CTXSW(1st->2nd)    CPU_us(1st->2nd)
898     S     __futex_wait         futex      0x7f49e4000b70   none     42->42             50803->50803
975     S     __futex_wait         futex      0x21be5b80       none     15->15             1513->1513
976     S     __futex_wait         futex      0x21bccc80       none     22->22             1145->1145
판정: 진행 없음. 30초 동안 어느 스레드도 CPU를 받지 않았다.
```

## 1-1 메모리 구조, RSS와 VSZ

프로세스의 메모리는 용도에 따라 나뉩니다. `oom-before`에서 실행 5초 뒤와 26초 뒤를 비교하면 어디가 새는지 보입니다.

| 영역 | 담는 것 | 5초 뒤 → 26초 뒤 |
|---|---|---|
| 코드와 라이브러리 | 실행할 명령 | `VmExe` 60 kB, `VmLib` 9,148 kB로 그대로 |
| 스택 | 함수 호출과 지역 변수. 함수가 끝나면 저절로 정리된다 | `VmStk` 132 kB로 그대로 |
| 힙(익명 메모리) | 실행 중에 요청한 데이터. 프로그램이 놓아줄 때까지 남는다 | `RssAnon` 60,832 → **240,060 kB** |

**메모리 누수**는 다시 쓰지 않을 데이터를 프로그램이 놓아주지 않아 사용량이 계속 늘어나는 결함입니다. 파이썬처럼 자동으로 회수하는 언어에서도, 목록이나 캐시가 계속 가리키고 있으면 회수되지 않습니다.

- **VSZ**는 예약한 주소 공간의 크기, **RSS**는 그중 실제 물리 메모리에 올라온 크기입니다. 식당에 비유하면 VSZ는 예약석, RSS는 실제로 앉은 손님입니다.
- 커널은 주소를 먼저 내주고, 프로그램이 처음 쓸 때 물리 메모리를 붙입니다. [examples/leak_fix.py](examples/leak_fix.py)로 확인한 결과입니다.

```text
200MB 예약 직후    VSZ +200.0MB  RSS +0.0MB
50MB만 쓴 뒤       VSZ +200.0MB  RSS +50.0MB
```

- 교착상태 실행에서도 스레드 두 개가 생길 때 `VSZ`만 26.0MB에서 170.1MB로 늘고 `RSS`는 20.5MB 그대로였습니다. 스레드를 만들 때 스택 등의 주소 공간을 미리 예약하기 때문으로 봅니다. 그래서 누수는 VSZ가 아니라 **RSS로 판단**합니다.

### 누수인가, 원래 커지는 캐시인가

늘어난다는 것만으로는 누수가 아닙니다. 캐시도 일부러 커집니다. 갈리는 점은 **상한이 있고, 스스로 놓아주는가**입니다.

| 확인할 것 | 정상 캐시 | 누수 | 이번 관찰 |
|---|---|---|---|
| 요청이 없을 때 | 대개 늘지 않는다 | 계속 늘 수 있다 | 외부 요청 없이 3초마다 25MB |
| 상한 | 정해진 크기에서 멈춘다 | 끝없이 늘어난다 | 256 이하: 죽을 때까지 증가. 257 이상: 한도에서 비움 |
| 회수 | 차면 오래된 것을 버린다 | 놓아주지 않는다 | 512: `Memory Cache Flushed` 뒤 520.7MB → 20.7MB |

`MEMORY_LIMIT` 256 이하에서는 한 번도 놓지 않고 종료됐으므로 과제의 장애 유형대로 **누수로 판단**했습니다.
다만 257 이상의 톱니 모양만 보면 "한도까지 채우고 비우는 캐시"와도 일치합니다. 소스를 볼 수 없어 둘을 확정해서 가를 수는 없습니다. 실서비스라면 요청량을 바꿔 가며 상한이 유지되는지, 쌓인 데이터를 다시 읽는지(캐시 적중)를 확인합니다.

## 1-2 메모리 누수가 시스템 전체에 미치는 영향

누수는 그 프로세스만의 문제로 끝나지 않습니다. 메모리를 200MB로 제한한 컨테이너에서 누수 프로그램을 돌리고, 옆에서 100MB 파일을 반복해서 읽었습니다([examples/memory_pressure.sh](examples/memory_pressure.sh)).

```text
컨테이너 메모리 상한 200MB, 읽는 파일 100MB, 누수 프로세스 PID 947
TIME       process mem(MB)   file cache(MB)     read 100MB(ms)
10:02:45                11              172                 16
10:02:51                62              123                 15
10:02:57               112               76                 44
10:03:00               137               51                 50
10:03:03               162               26                157
10:03:08               187                7                156
PID 947 가 사라졌다. 커널 OOM Killer가 이 컨테이너에서 프로세스를 죽인 횟수: 1
```

1초 간격 기록([memory_pressure.txt](evidence/kernel-oom/memory_pressure.txt))에서 일부 줄만 옮겼습니다. 읽기 시간은 줄마다 흔들리지만 캐시가 줄수록 길어집니다.

1. **캐시가 밀려납니다.** 커널은 남는 메모리에 파일 내용을 보관해 둡니다(파일 캐시). 누수가 자리를 차지하자 캐시가 172MB에서 7MB로 줄었습니다.
2. **다른 작업이 느려집니다.** 캐시가 없으니 매번 디스크에서 읽습니다. 같은 파일 읽기가 16ms에서 156ms로 늘었습니다. 누수 프로세스와 상관없는 작업인데도 약 10배 느려졌습니다.
3. **결국 누군가 강제 종료됩니다.** 더 비울 캐시가 없으면 커널이 프로세스를 하나 골라 죽입니다(OOM Killer). 다음 절의 기록입니다.

메인 실행에서도 같은 프로그램 네 개가 동시에 250MB씩 늘어나는 32초 동안, 서버의 여유 메모리(`SYS_AVAIL`)가 15,273MB에서 14,288MB로 985MB 줄었습니다.
이 서버에는 스왑이 없습니다. 스왑이 있으면 메모리 내용을 디스크로 옮기며 버티지만, 디스크가 훨씬 느려 서버 전체가 멈춘 것처럼 느려집니다.

## 1-3 프로그램의 MemoryGuard와 커널 OOM Killer 구별하기

둘 다 `Killed`와 종료 코드 137을 남깁니다. 숫자만 보면 구별되지 않으므로 다른 기록을 함께 봅니다. 비교하려고 커널이 죽이는 경우도 따로 만들었습니다([evidence/kernel-oom](evidence/kernel-oom)).

| 비교 | MemoryGuard (`oom-before`) | 커널 OOM Killer (`kernel-oom`) |
|---|---|---|
| 설정 | `MEMORY_LIMIT=256` | `MEMORY_LIMIT=512`, 컨테이너 메모리 200MB |
| 판단하는 쪽 | 프로그램 안의 코드 | 커널 |
| 판단 기준 | 프로그램이 센 힙이 `MEMORY_LIMIT` 이상 | 줄 수 있는 물리 메모리가 없음 |
| 프로그램의 마지막 로그 | `[MemoryGuard] Self-terminating process 927 to prevent system instability.` | `Current Load: 36.28%`. 종료 이유가 없다 |
| `oom_kill` 횟수 | `before=0 after=0` | `before=0 after=1` |
| 커널 로그(`dmesg`) | 없음 | `Memory cgroup out of memory: Killed process` |
| 당시 여유 메모리 | 14,288MB | 상한 200MB 중 프로세스가 187MB |

커널 로그의 원문입니다. PID는 호스트에서 본 번호라 컨테이너 안의 947과 다릅니다.

```text
[Wed Dec 23 10:03:08 2026] monitor.sh invoked oom-killer: gfp_mask=0xcc0(GFP_KERNEL), order=0, oom_score_adj=0
[Wed Dec 23 10:03:08 2026] Memory cgroup out of memory: Killed process 25128 (agent-app-leak) total-vm:379036kB, anon-rss:197288kB, file-rss:2500kB, shmem-rss:0kB, UID:1001 pgtables:484kB oom_score_adj:0
```

첫 줄을 보면 메모리를 요청하다 막힌 쪽은 `monitor.sh`였습니다. 그런데 죽은 쪽은 메모리를 가장 많이 쓰던 `agent-app-leak`입니다. 커널은 요청한 쪽이 아니라 점수(`oom_score`, 주로 메모리 사용량)가 높은 쪽을 고릅니다.

MemoryGuard를 두는 이유가 여기에 있습니다. 커널에 맡기면 이유 없이 죽고, 때로는 엉뚱한 프로세스가 희생됩니다. 스스로 끝내면 이유를 로그로 남길 수 있습니다.

## 1-4 종료 코드와 시그널

시그널은 커널이나 다른 프로세스가 프로세스에 보내는 알림입니다. 시그널로 죽으면 셸은 종료 코드를 128 + 시그널 번호로 알려 줍니다.

| 종료 코드 | 시그널 | 뜻 | 이 저장소에서 나온 곳 |
|---|---|---|---|
| 137 = 128 + 9 | SIGKILL | 받는 쪽이 막거나 정리할 수 없는 강제 종료 | `oom-before`(스스로), `kernel-oom`(커널) |
| 143 = 128 + 15 | SIGTERM | 정리할 기회를 주는 종료 요청 | `cpu-before`(Watchdog), After 실행(관찰 종료) |
| 1 | 없음 | 프로그램이 오류를 알리고 스스로 끝냄 | 시작 점검 실패 |

종료 코드는 **어떻게** 끝났는지만 알려 줍니다. **누가, 왜** 끝냈는지는 로그로 확인해야 합니다. 그래서 `run_case.sh`는 자신이 SIGTERM을 보냈는지를 `ended by`에 따로 적습니다.

## 2-1 CPU 과점유가 지연을 만드는 원리

코어 하나는 한순간에 한 스레드만 실행합니다. 실행할 준비가 된 스레드가 코어보다 많으면 줄(실행 대기열)을 서고, 커널이 짧은 시간씩 번갈아 실행합니다.
한 프로세스가 CPU를 계속 요구하면 다른 작업은 할 일이 그대로여도 차례를 기다리는 시간이 늘어납니다. 계산대가 하나인 가게에 물건이 산더미인 손님이 끼어든 것과 같습니다.

코어 하나에 측정 작업과 부하 프로세스를 묶어 잰 결과입니다([examples/cpu_contention.py](examples/cpu_contention.py)).

```text
코어 0번 하나에 묶어서 측정 (같은 계산 6,000,000회)
걸린 시간  0.14초  CPU 시간 0.14초  대기 시간  0.01초  <- 부하 없음
걸린 시간  0.27초  CPU 시간 0.14초  대기 시간  0.14초  <- 부하 1개
걸린 시간  0.53초  CPU 시간 0.13초  대기 시간  0.40초  <- 부하 3개
걸린 시간  0.18초  CPU 시간 0.13초  대기 시간  0.05초  <- 부하 3개, nice=10
```

계산량은 같으므로 `CPU 시간`은 그대로이고 `대기 시간`만 늘었습니다. 지연의 정체는 계산이 아니라 **대기**입니다. 부하 쪽의 우선순위를 낮추면(nice=10) 대부분 회복됩니다.

이 프로그램의 CPU 케이스에서는 실제 지연이 관측되지 않았습니다. 부하가 3.1초에 한 번, 0.1초 안에서만 튀어 1초 평균이 5.8% 이하였기 때문입니다. 코어 수보다 많은 스레드가 계속 바쁘면 위 표처럼 지연이 커집니다.

## 2-2 CPU Watchdog

Watchdog은 상태를 계속 재다가 기준을 넘으면 사람 대신 정해 둔 조치를 하는 감시 장치입니다. 이 프로그램은 부하가 기준을 넘으면 SIGTERM으로 실행을 중단합니다.

- 24회 중단 기록을 모아 보면 기준은 `CPU_MAX_OCCUPY`가 아니라 약 50%입니다(추론). 50.00%에서는 한 번도 중단되지 않았고, 가장 낮은 중단 지점은 50.32%였습니다.
- 그래서 `CPU_MAX_OCCUPY`를 80에서 100으로 **올려도** 효과가 없고, 50 이하로 **내려야** 살아남습니다.
- **오류(크래시)가 아니라 보호 조치인 근거:** 종료 직전에 `CPU Threshold Violated!`와 `WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM)`을 남겼고, 종료 코드 143이 그 SIGTERM과 맞고, `Traceback`이 없습니다. 크래시라면 예외 메시지나 `SIGSEGV`(139) 같은 흔적이 남습니다. 관찰 스크립트가 끝낸 것도 아닙니다(`ended by : 프로그램이 스스로 끝났다`).
- 장점은 서버 전체를 지킨다는 것이고, 단점은 잠깐 튄 정상 부하에도 서비스가 끊긴다는 것입니다. 그래서 보통은 "몇 초 이상 계속 넘을 때"라는 조건과 경고 단계를 함께 둡니다.

## 2-3 측정 간격

같은 실행을 0.1초 간격으로 보면 최대 58.4%, 1초 평균으로 보면 최대 5.8%입니다. `ps`의 `%CPU`는 시작부터의 평균이라 더 낮게 나옵니다.
관제에서 급상승이 안 보인다고 없는 것이 아닙니다. 튀는 시간보다 짧은 간격으로 재야 합니다. 대신 간격이 짧을수록 기록이 많아지고 관제 자체도 CPU를 쓰므로, 평소에는 1초로 보고 의심될 때만 줄이는 편이 낫습니다.

## 3-1 프로세스와 스레드

| 구분 | 프로세스 | 스레드 |
|---|---|---|
| 정의 | 실행 중인 프로그램. 자기만의 메모리를 가진다 | 프로세스 안에서 실행되는 흐름 |
| 메모리 | 서로 분리된다 | 같은 프로세스의 스레드끼리 공유한다 |
| 하나가 죽으면 | 다른 프로세스는 남는다 | 프로세스 전체가 함께 멈추거나 끝날 수 있다 |
| 이번 실행 | 878(부모)과 898(작업) | 898 안의 898, 975, 976 |

```text
agent-app-leak(878)---agent-app-leak(898)-+-{agent-app-leak}(975)
                                          `-{agent-app-leak}(976)
    PID     TID  NI STAT WCHAN                %CPU %MEM   RSS    VSZ     TIME     ELAPSED COMMAND
    898     898  10 SNl+ futex_wait            0.0  0.1 21132 174204 00:00:00       00:59 agent-app-leak
    898     975  10 SNl+ futex_wait            0.0  0.1 21132 174204 00:00:00       00:52 agent-app-leak
    898     976  10 SNl+ futex_wait            0.0  0.1 21132 174204 00:00:00       00:52 agent-app-leak
```

`{ }`로 묶인 것이 스레드입니다. 세 스레드의 `RSS`와 `VSZ`가 똑같은 이유는 같은 메모리를 함께 쓰기 때문입니다. 메모리를 공유하니 빠르게 협력할 수 있지만, 동시에 건드리면 값이 망가질 수 있어 락이 필요합니다.

## 3-2 경쟁 상태(race condition)

두 스레드가 같은 값을 동시에 읽고 쓰면, 실행 순서에 따라 결과가 달라집니다. 2000번씩 더하는 스레드 두 개를 돌린 결과입니다([examples/race_and_deadlock.py](examples/race_and_deadlock.py)).

```text
$ python3 examples/race_and_deadlock.py race
락 없음: 기대값 4000, 실제값 2001
락 있음: 기대값 4000, 실제값 4000
```

한 스레드가 값을 읽고 아직 쓰기 전에 다른 스레드가 같은 값을 읽으면, 나중에 쓴 쪽이 앞의 결과를 덮어씁니다. 그래서 1999번이 사라졌습니다.
락(lock)은 한 번에 한 스레드만 들어가게 하는 잠금장치입니다. 경쟁 상태를 막아 주지만, 락이 두 개 이상이면 잡는 순서에 따라 교착상태라는 새 문제가 생깁니다.

## 3-3 교착상태 4대 조건과 로그

**교착상태(deadlock)** 는 둘 이상의 스레드가 서로가 쥔 자원을 기다리느라 아무도 진행하지 못하는 상태입니다. 아래 네 조건이 모두 성립할 때만 생깁니다.

| 조건 | 뜻 | `deadlock-before` 로그의 근거 |
|---|---|---|
| 상호 배제 | 자원을 한 번에 하나만 쓴다 | `CAUTION: Strict resource locking is enabled.` |
| 점유 대기 | 하나를 쥔 채 다른 것을 기다린다 | `LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)` 뒤에 `WAITING for [Socket_Pool_B]` |
| 비선점 | 쥔 것을 강제로 빼앗을 수 없다 | 170초 동안 회수나 시간 초과 기록이 없고 `futex` 대기의 `TIMEOUT`이 `none` (추론) |
| 순환 대기 | 기다림이 고리를 이룬다 | `Worker-Thread-1`은 A를 쥐고 B를, `Worker-Thread-2`는 B를 쥐고 A를 기다린다 (`BLOCKED` 두 줄) |

식사하는 철학자 문제에서 모두가 왼쪽 포크를 집고 오른쪽 포크를 기다리는 상황과 같습니다. 단계별 증명은 [issue-3 3.1](docs/issue-3-deadlock.md#31-로그로-증명하기)에 있습니다.

## 3-4 멈춘 프로세스를 시스템 도구로 진단하기

| 확인할 것 | 명령 | 교착상태 (PID 898) | 정상 실행 (PID 899) |
|---|---|---|---|
| 살아 있나 | `ps -ef` | 있음 | 있음 |
| CPU를 쓰나 | `top -H` 두 번 | `TIME+` 그대로 | 늘어남 |
| 어디서 기다리나 | `ps -L`의 `WCHAN` | 세 스레드 모두 `futex_wait` | 작업 스레드는 `hrtimer_nanosleep` |
| 진행하나 | `bin/thread_state.sh -w 30` | `CTXSW` 15→15, 22→22 | 41→56, 104→134 |
| 로그가 늘어나나 | `stat agent_app.log` | 10:02:53에서 멈춤 | 계속 갱신 |

`futex_wait` 하나만 보고 교착상태라고 하면 안 됩니다. 정상 실행에서도 주 스레드는 같은 자리에서 잠들어 있습니다. **여러 번 재어 진행이 없다는 것**을 확인해야 합니다.
교착상태인 스레드는 잠들어 있어 CPU를 쓰지 않습니다. CPU나 메모리 경보로는 잡히지 않으므로, 로그나 처리 건수가 일정 시간 그대로인지 감시해야 합니다.

### 교착상태, 느림, 유휴, 라이브락 구별

| 상태 | CPU | 로그 | 스레드 카운터(`CTXSW`, CPU 시간) | 가르는 근거 |
|---|---|---|---|---|
| 교착상태 | 0% | 멈춤 | 그대로 | 락을 쥔 채 서로 `WAITING`, `TIMEOUT` `none` |
| 느림 | 낮거나 높음 | 드물게라도 진행 | 늘어남 | 기다리면 다음 단계가 나온다 |
| 유휴(일이 없음) | 0%에 가까움 | 조용함 | 거의 그대로일 수 있음 | 쥔 락과 밀린 일이 없고, 요청을 보내면 반응한다 |
| 라이브락 | 보통 사용함 | 같은 시도가 반복 | 늘어남 | 상태는 바뀌는데 완료가 없다 |

유휴 상태도 CPU가 0%일 수 있으므로 수치만으로 판정하지 않습니다. 여기서는 `BLOCKED` 두 줄이 "할 일이 남은 채 서로 기다린다"는 근거입니다. 느림, 유휴, 라이브락 행은 일반 원리이며 이번에 재현한 것은 교착상태와 정상 실행입니다.

## 3-5 교착상태 예방: 락 순서와 제한 시간

네 조건 중 하나만 깨면 됩니다. 제공 프로그램의 락 이름과 순서를 옮긴 예제로 비교했습니다.

| 방법 | 깨는 조건 | 결과 |
|---|---|---|
| 그대로 (A→B, B→A) | - | `5초가 지나도 끝나지 않은 스레드 ['Worker-Thread-1', 'Worker-Thread-2']` |
| 모두 같은 순서 (A→B) | 순환 대기 | `1.0초 만에 모두 완료` |
| 두 번째 락에 제한 시간 1초 | 점유 대기 | `2.9초 만에 모두 완료` |

같은 순서로 잡는 방법을 먼저 권합니다. 규칙 하나로 교착상태가 아예 생기지 않고 재시도가 없습니다. 제한 시간은 외부 라이브러리의 락처럼 순서를 정할 수 없을 때 쓰고, 재시도 때문에 더 오래 걸립니다.

## 4 육하원칙과 GitHub Issue

세 리포트는 동료가 앞뒤 사정을 몰라도 판단할 수 있게 썼습니다.

- **제목**은 `[Bug] 장애 유형 - 한 줄 요약`입니다. 목록에서 제목만 읽어도 조건과 결과를 알 수 있습니다.
- **첫머리의 육하원칙 표**에 누가(PID와 계정), 언제(시작과 종료 시각), 어디서(컨테이너와 이미지), 무엇을, 어떻게, 왜를 적었습니다. "왜"는 추론이면 추론이라고 밝혔습니다.
- **재현 명령**을 그대로 붙여 넣을 수 있게 적었습니다. 재현되지 않는 이슈는 고쳐졌는지도 확인할 수 없습니다.
- **관찰과 추론을 나눴습니다.** 동료가 결론에 동의하지 않아도 관찰은 다시 쓸 수 있습니다.
- **Before & After 표**로 조치의 효과와 한계를 함께 보여 줍니다.

## 5 스케줄링 기법의 징후 (보너스)

| 기법 | 규칙 | 로그에서 찾을 징후 |
|---|---|---|
| FCFS | 먼저 온 순서대로, 끝날 때까지 | 등록 순서와 실행 순서가 같고 끼어들기가 없다 |
| Round-Robin | 정해진 시간만큼 돌아가며 | 100%가 되기 전에 `Preempted`, 나중에 `Resumed`가 나온다 |
| Priority | 우선순위가 높은 것부터 | 등록 순서와 다른 순서가 되풀이된다 |

이 환경의 로그는 등록 순서 A, B, C 그대로 하나씩 끝났으므로 **FCFS로 추론**합니다. 순서를 기록한 54회가 모두 같았습니다.
다만 도구를 미리 설치한 다른 이미지에서는 시작 순서가 B, C, A였습니다. 두 환경의 로그를 정리한 결과입니다.

```text
$ python3 examples/scheduling_patterns.py evidence/scheduling/this-env.log evidence/scheduling/other-image.log
evidence/scheduling/this-env.log
  AAAAABBBBBCCCCC  교체 2회, 한 차례 5단계(평균 252ms)
  중간에 끊긴 작업 없음, 등록 순서 ABC, 실행 시작 순서 ABC
evidence/scheduling/other-image.log
  BBBBBCCCCCAAAAA  교체 2회, 한 차례 5단계(평균 252ms)
  중간에 끊긴 작업 없음, 등록 순서 ABC, 실행 시작 순서 BCA
```

장단점은 제공 프로그램이 아니라 예제 프로그램으로 비교했습니다. 길이가 같은 작업 3개를 세 기법으로 실행한 결과입니다.

| 기법 | 평균 첫 응답 | 평균 완료 | 교체 | 어울리는 서비스 |
|---|---|---|---|---|
| FCFS | 250ms | 500ms | 2회 | 처리량이 중요한 배치 서버 |
| Round-Robin (2단계씩) | 100ms | 700ms | 8회 | 응답이 중요한 웹 서버 |
| Priority | 250ms | 500ms | 2회 | 급한 일이 정해진 알림, 결제 승인 |

근거와 한계는 [analysis-scheduling.md](docs/analysis-scheduling.md)에 있습니다.

## 6 설정 변경이 임시 조치인 이유와 근본 해결

세 조치 모두 증상은 없앴지만 결함을 고치지는 않았습니다.

| 장애 | 설정이 실제로 바꾼 것 | 그대로 남은 문제 | 코드에서 고칠 것 | 예제로 확인한 효과 |
|---|---|---|---|---|
| OOM | 한도에 닿으면 종료하는 대신 캐시를 비운다 (257MB부터) | 3초에 25MB씩 쌓이는 동작. 최대 사용량은 270.6MB → 520.7MB로 증가 | 보관량에 상한을 둔다 | 요청 32개 뒤 `154.9MB` → `24.9MB` |
| CPU | 작업이 올릴 수 있는 부하의 상한 | 부하가 커지는 원인, 설정과 감시 기준의 불일치 | 계산을 나누고 기준을 하나로 맞춘다 | 코드 수정은 예제로 확인하지 않음 (참고: 우선순위를 낮추면 이웃 작업 0.53초 → 0.18초) |
| Deadlock | 락 두 개를 잡는 작업을 실행하지 않는다 | 서로 반대인 락 순서 | 락 순서를 통일한다 | 영구 정지 → `1.0초 만에 모두 완료` |

그래도 임시 조치는 필요합니다. 서비스를 바로 살려 원인을 고칠 시간을 벌기 때문입니다. 다만 이슈에 "임시"라고 적고 근본 해결을 남겨 두어야 같은 장애가 되풀이되지 않습니다.

## 7 장애가 겹칠 때의 판정 순서

설정이 여러 개 위험해도 화면에는 장애가 하나만 보일 수 있습니다. 위험 설정을 겹쳐 네 번 실행한 결과입니다([evidence/overlap](evidence/overlap)).

| 겹친 설정 (`MEMORY_LIMIT` / `CPU_MAX_OCCUPY` / `MULTI_THREAD_ENABLE`) | 나타난 장애 | 나타나지 않은 것 |
|---|---|---|
| 256 / 80 / true (셋 모두) | OOM, 32.4초, 코드 137 | `Current Load` 0줄, `LOCK ACQUIRED` 0줄 |
| 256 / 80 / false | OOM, 32.4초, 코드 137 | `Current Load` 0줄 |
| 256 / 50 / true | OOM, 32.4초, 코드 137 | `LOCK ACQUIRED` 0줄 |
| 512 / 80 / true | CPU Watchdog, 24.0초, 코드 143 | `LOCK ACQUIRED` 0줄 |

이 프로그램에서는 메모리, CPU, 교착상태 순으로 하나만 드러났습니다. 앞의 장애를 고치면 뒤의 장애가 새로 보일 수 있으므로, **하나를 고친 뒤 처음부터 다시 판정**해야 합니다. 프로그램이 왜 하나만 고르는지는 확인하지 않았습니다.

실제 서버에서 세 징후가 한꺼번에 보일 때는 아래 순서로 판정합니다.

| 순서 | 확인할 것 | 이 순서인 근거 | 먼저 할 조치 |
|---|---|---|---|
| 0 | 종료 코드, 마지막 로그, `ps -L`, `top` 출력을 저장 | 재시작하면 스레드 상태와 메모리 내용이 사라진다 | 기록부터 남긴다. 남은 메모리가 몇 초 분량이면 1번을 먼저 한다 |
| 1 | 메모리: RSS가 계속 느는가, 서버의 남은 메모리는 얼마인가 | 바닥나면 커널이 **다른 프로세스까지** 죽일 수 있고, 되돌릴 수 없다 | 원인 프로세스를 멈추거나 cgroup 한도를 건다 |
| 2 | CPU: 한 프로세스가 계속 차지하는가 | 이웃이 느려지지만 죽지는 않는다. 진단 명령도 느려지므로 교착상태보다 먼저 푼다 | `nice`나 CPU 한도로 낮춘다 |
| 3 | 교착상태: PID는 있는데 로그와 `CTXSW`가 그대로인가 | 멈춘 스레드는 CPU를 쓰지 않고 메모리도 늘리지 않아 피해가 그 프로그램 안에 머문다 | 증거를 모은 뒤 재시작한다 |

- **예외:** 멈춘 프로그램이 결제처럼 서비스의 핵심이고 메모리와 CPU에 여유가 있으면 3번을 먼저 합니다. 기준은 "지금 더 번지는 피해가 무엇인가"입니다.
- **서로 원인일 때:** 교착상태로 처리가 멈추면 밀린 요청이 쌓여 메모리가 늘 수 있습니다. 이때 급한 조치는 메모리지만 근본 원인은 교착상태입니다. 어느 징후가 **먼저 시작됐는지** 로그와 관제 기록의 시각으로 가립니다.
- **숫자만 보고 단정하지 않기:** CPU 0%는 교착상태일 수도, 일이 없는 것일 수도 있습니다([3-4](#3-4-멈춘-프로세스를-시스템-도구로-진단하기)).

## 8 다시 실행하면서 바꾼 절차와 배운 점

첫 실행(08:28)부터 최종 기록(10:02)까지 실제로 바꾼 것입니다.

| 처음 방식 | 드러난 문제 | 바꾼 방식 | 배운 점 |
|---|---|---|---|
| 첫 실행을 `256 / 50 / true`로, 위험 설정 두 개를 켠 채 시작 ([first-probe.txt](evidence/overlap/first-probe.txt)) | OOM으로 끝나 교착상태는 로그에 나오지 않았다 | 케이스마다 위험 설정을 하나만 둔다 | 한 번에 변수 하나만 바꿔야 원인을 말할 수 있다 |
| 프로그램 출력을 파일로 바로 돌림(`>`) ([first-round-cpu.txt](evidence/overlap/first-round-cpu.txt)) | 강제 종료 직전의 `WATCHDOG` 줄이 파일에 남지 않았다 | `run_case.sh`가 가짜 터미널(`script`) 안에서 실행해 끝까지 기록한다 | 기록 방법 때문에 증거가 사라질 수 있다. 마지막 줄까지 남았는지 확인한다 |
| `ps`를 1초마다 찍어 CPU 관찰 (같은 기록) | 프로그램 로그의 부하는 58.16%인데 `ps`의 `%CPU`는 1.0%였다 | `monitor.sh`를 만들어 CPU 케이스는 0.1초 간격으로 잰다 | `ps`는 시작부터의 평균이다. 짧은 급상승은 짧은 간격의 순간값으로 봐야 한다 |
| 조치 후를 119.4초 관찰 (`cpu-after-fine`) | 캐시를 비우는 동작을 1회만 봤다 | 180초로 늘려 2회 확인(`oom-after`) | "살아남았다"에는 관찰 시간을 함께 적는다 |
| 설정마다 한 번 실행 | `80`의 생존 시간이 24.0초부터 42.6초까지 달라졌다 | CPU와 교착상태는 여러 번 되풀이해 [repeats.txt](evidence/repeats.txt)에 모은다 | 한 번의 수치로 효과를 단정하지 않는다 |

다시 처음부터 한다면 이 순서로 진행합니다.

1. 환경 준비와 부팅 점검을 스크립트로 끝내고 버전을 기록합니다.
2. 안전한 설정(`512 / 50 / false`)을 먼저 실행해 정상일 때의 수치를 확보합니다. 이번에는 위험한 설정부터 실행해 비교할 기준이 늦게 생겼습니다.
3. 위험 설정을 하나씩 켜고, 되풀이할 횟수와 관찰 시간을 실행 전에 정합니다.
4. 마지막에 설정을 겹쳐 실행해 가려지는 장애가 있는지 봅니다. 이번에는 이 확인이 가장 늦었습니다.

## 관찰과 추론의 경계

- 소스를 볼 수 없으므로 원인은 모두 로그와 관제 수치에서 추론한 것입니다. 각 리포트의 3절에서 관찰과 추론을 나눠 적었습니다.
- 세 설정이 모두 권장 범위이면 프로그램은 `Scenario Selected: [Healthy System Monitoring]`을 남기고 다른 일을 합니다. Before와 After는 설정만이 아니라 실행하는 코드도 다를 수 있습니다.
- After의 "생존"은 180초 관찰 안에서 확인한 것입니다. 더 긴 관찰은 671초까지입니다.
- `SYS_CPU`와 `SYS_AVAIL`은 서버 전체 값이라 같은 서버에서 동시에 돌던 다른 컨테이너의 몫도 들어 있습니다.
- 스케줄링 순서는 이미지에 따라 달랐습니다. 다른 컴퓨터에서는 다른 결과가 나올 수 있습니다.

## 파일 안내

| 경로 | 내용 |
|---|---|
| [docs/issue-1-oom.md](docs/issue-1-oom.md), [issue-2-cpu.md](docs/issue-2-cpu.md), [issue-3-deadlock.md](docs/issue-3-deadlock.md) | GitHub Issue 형식의 장애 리포트 3건 |
| [docs/analysis-scheduling.md](docs/analysis-scheduling.md) | 보너스: 스케줄링 알고리즘 추론 |
| [bin/monitor.sh](bin/monitor.sh), [bin/thread_state.sh](bin/thread_state.sh) | 관제 스크립트, 스레드 진행 여부 판정 |
| [bin/lab_up.sh](bin/lab_up.sh), [bin/setup_env.sh](bin/setup_env.sh), [bin/run_case.sh](bin/run_case.sh) | 컨테이너 생성, 실행 환경 준비, 한 케이스 실행과 기록 |
| [examples/](examples) | 원리와 해결 방법을 확인하는 예제 5개 |
| [evidence/](evidence) | 케이스별 원본 기록. [repeats.txt](evidence/repeats.txt)는 반복 실행 61회의 한 줄 요약, [examples.txt](evidence/examples.txt)는 예제 출력 |
