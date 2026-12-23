# [Bug] CPU Spike / Latency - CPU_MAX_OCCUPY=80에서 부하가 50%를 넘자 Watchdog이 30초 만에 프로세스를 중단

| 육하원칙 | 내용 |
|---|---|
| 누가 | `agent-app-leak`의 작업 프로세스 (PID 947, 실행 계정 `agent-admin`) |
| 언제 | 2026-12-23 10:02:44.483 시작, 10:03:14.876 종료 (UTC). 생존 시간 30.4초 |
| 어디서 | Docker 컨테이너 `m44-case-cpu-before` (이미지 `ubuntu:24.04`, 호스트 CPU 4코어) |
| 무엇을 | 3.1초마다 도는 계산 구간의 CPU 사용률이 5.3%에서 58.4%까지 올랐고, 프로세스가 종료 코드 143으로 끝났다 |
| 어떻게 | 부하가 58.00%로 기록된 뒤 0.1초 만에 Watchdog이 SIGTERM을 보냈다 |
| 왜 | `CPU_MAX_OCCUPY=80`은 Watchdog 기준(약 50%로 추론)보다 큰 부하까지 허용하는 설정이었다 |

- 심각도: 높음. 재시작해도 같은 설정이면 24~43초 안에 다시 종료된다.
- 재현율: 51 이상으로 설정한 24회 모두 중단, 50 이하로 설정한 실행은 Watchdog에 한 번도 중단되지 않았다. ([evidence/repeats.txt](../evidence/repeats.txt))

## 1. Description (현상 설명)

**어떤 현상인가.** 실행 직후 5%이던 부하가 단계마다 커집니다. 50%를 넘는 순간 `WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM)` 메시지와 함께 프로세스가 끝납니다.

**어떤 조건인가.** `MEMORY_LIMIT=512 CPU_MAX_OCCUPY=80 MULTI_THREAD_ENABLE=false`입니다. 메모리는 20.7MB에서 변하지 않았으므로 메모리 문제가 아닙니다.

**재현 방법.**

```bash
AGENT_KEY_VALUE='<과제 명세 표의 시험 값>' bin/lab_up.sh m44-case-cpu-before <agent-app-leak 경로>
docker exec -u agent-admin m44-case-cpu-before bash -lc 'cd $AGENT_HOME && bin/run_case.sh cpu-before 512 80 false 180 0.1'
```

마지막 인자 `0.1`은 관제 간격입니다. 계산 구간이 0.1초보다 짧아서 1초 간격으로는 급상승이 보이지 않습니다(2.4절).

## 2. Evidence & Logs (증거 자료)

### 2.1 monitor.sh 관제 로그: 이 프로세스의 CPU만 올라갔다

0.1초 간격 기록에서 CPU가 4% 이상인 줄만 골랐습니다. 시작 점검이 끝난 뒤부터입니다.

```text
$ awk '$2 > "10:02:46" && substr($5, 5) + 0 >= 4' evidence/cpu-before/monitor.log | cut -d' ' -f2,4,5,7,13
10:02:46.935] PID:947 CPU:5.3% RSS:20.7MB SYS_CPU:2.5%
10:02:50.035] PID:947 CPU:13.0% RSS:20.7MB SYS_CPU:7.5%
10:02:53.135] PID:947 CPU:17.0% RSS:20.7MB SYS_CPU:5.1%
10:02:56.235] PID:947 CPU:23.1% RSS:20.7MB SYS_CPU:9.7%
10:02:59.335] PID:947 CPU:28.2% RSS:20.7MB SYS_CPU:14.2%
10:03:02.435] PID:947 CPU:29.8% RSS:20.7MB SYS_CPU:12.1%
10:03:05.535] PID:947 CPU:34.0% RSS:20.7MB SYS_CPU:14.2%
10:03:08.635] PID:947 CPU:40.8% RSS:20.7MB SYS_CPU:14.6%
10:03:11.734] PID:947 CPU:48.4% RSS:20.7MB SYS_CPU:15.0%
10:03:14.834] PID:947 CPU:58.4% RSS:20.7MB SYS_CPU:15.3%
```

- `CPU`는 이 프로세스가 쓴 양입니다. 코어 1개를 꽉 쓰면 100%입니다.
- `SYS_CPU`는 서버 전체(코어 4개)가 쓴 양입니다. 코어 1개의 58.4%는 서버 전체로는 58.4 ÷ 4 = 14.6%입니다.
- 마지막 줄의 서버 전체 사용량 15.3% 가운데 14.6%가 이 프로세스 몫입니다. **서버 전체 부하가 아니라 특정 프로세스의 부하**입니다.

### 2.2 프로그램 실행 로그: Watchdog이 중단했다는 기록

```text
 [ CPU    ] Limit: 80%  		[ WARNING: Recommend Under 50% ]
2026-12-23 10:02:46,849 [INFO] [CpuWorker] Started. Maximum CPU Limit: 80%
2026-12-23 10:02:46,850 [INFO] [CpuWorker] Current Load: 5.00%
2026-12-23 10:02:49,950 [INFO] [CpuWorker] Current Load: 12.67%
2026-12-23 10:02:53,051 [INFO] [CpuWorker] Current Load: 16.74%
2026-12-23 10:02:56,152 [INFO] [CpuWorker] Current Load: 22.80%
2026-12-23 10:02:59,252 [INFO] [CpuWorker] Current Load: 28.06%
2026-12-23 10:03:02,353 [INFO] [CpuWorker] Current Load: 29.56%
2026-12-23 10:03:05,454 [INFO] [CpuWorker] Current Load: 33.70%
2026-12-23 10:03:08,554 [INFO] [CpuWorker] Current Load: 40.58%
2026-12-23 10:03:11,655 [INFO] [CpuWorker] Current Load: 48.14%
2026-12-23 10:03:14,756 [INFO] [CpuWorker] Current Load: 58.00%
2026-12-23 10:03:14,856 [CRITICAL] [CpuWorker] CPU Threshold Violated! (58.00000000000001%).

>>> [SYSTEM] WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM) <<<

Terminated
```

프로그램이 스스로 적은 `Current Load`와 커널 기록으로 잰 `CPU`가 거의 같습니다. 로그가 실제 사용량을 말하고 있다는 뜻입니다.

| 로그 시각 | 로그의 `Current Load` | `monitor.sh`의 `CPU` |
|---|---|---|
| 10:02:46,850 | 5.00% | 5.3% |
| 10:02:59,252 | 28.06% | 28.2% |
| 10:03:11,655 | 48.14% | 48.4% |
| 10:03:14,756 | 58.00% | 58.4% |

### 2.3 top: 급상승 순간의 프로세스 목록

`top -b -d 0.1`로 기록한 화면 중 종료 직전 장면입니다. 20% 이상으로 오른 장면은 [top-spikes.txt](../evidence/cpu-before/top-spikes.txt)에 있습니다.

```text
Tasks:  14 total,   2 running,  12 sleeping,   0 stopped,   0 zombie
%Cpu(s):  0.0 us,  0.0 sy, 12.8 ni, 87.2 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st
MiB Mem :  16087.1 total,  12142.4 free,   1732.9 used,   2524.4 buff/cache
MiB Swap:      0.0 total,      0.0 free,      0.0 used.  14354.2 avail Mem

    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    947 agent-a+  30  10   26708  21280  11616 R  50.0   0.1   0:00.33 agent-app-leak
```

`%Cpu(s)` 줄은 서버 전체 기준이고, `12.8 ni`는 우선순위를 낮춘(nice) 프로세스들이 쓴 몫입니다. 코어 1개 기준으로 바꾸면 12.8 × 4 = 51.2%로, 이 프로세스의 50.0%와 거의 같습니다. 바쁜 시간의 대부분이 이 프로세스라는 뜻입니다.

같은 설정으로 따로 실행해 급상승 순간에 찍은 화면입니다. `agent-app-leak`이 50.0%로 맨 위에 있습니다.

![위는 Current Load가 57.31%까지 오른 프로그램 로그, 아래는 agent-app-leak이 CPU 50.0%로 1위인 top 화면](images/cpu.png)

### 2.4 측정 간격이 길면 급상승이 사라진다

이 프로세스는 약 3.1초마다 한 번, 0.1초 안에서만 계산하고 나머지 시간은 쉽니다. 같은 실행을 1초 평균으로 보면 최댓값이 한 자리 수입니다.

```text
$ awk '/CPU:/ {v = substr($5, 5); s += v; a[++n] = v; if (n > 10) s -= a[n-10]; if (n >= 10 && s / 10 > m) m = s / 10; if (v > p) p = v} END {printf "0.1초 간격의 최댓값 %.1f%%, 1초 평균의 최댓값 %.1f%%\n", p, m}' evidence/cpu-before/monitor.log
0.1초 간격의 최댓값 58.4%, 1초 평균의 최댓값 5.8%
```

같은 시간에 1초 간격으로 돌린 `top`의 최댓값도 4.0%였습니다. 짧게 튀는 부하는 관제 간격을 줄여야 잡힙니다.

### 2.5 종료 기록

이름이 `cpu-before-r1`인 것은 같은 설정으로 세 번 반복한 실행 중 첫 번째이기 때문입니다. 나머지 두 번도 36.4초와 42.6초에 같은 방식으로 중단됐습니다.

```text
case        : cpu-before-r1
settings    : MEMORY_LIMIT=512 CPU_MAX_OCCUPY=80 MULTI_THREAD_ENABLE=false
worker pid  : 947
start       : 2026-12-23 10:02:44.483
end         : 2026-12-23 10:03:14.876
lifetime    : 30.4 s
exit code   : 143 (128 + 15 = SIGTERM)
ended by    : 프로그램이 스스로 끝났다
kernel oom_kill count in this container: before=0 after=0
```

## 3. Root Cause Analysis (원인 분석)

### 3.1 오류가 아니라 보호 조치라는 근거

1. 로그가 `CPU Threshold Violated!` 다음에 `WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM)`을 남겼습니다. 이유와 수단을 스스로 밝힌 종료입니다.
2. 종료 코드 143은 128 + 15이고, 15번은 SIGTERM입니다. 로그에 적힌 시그널과 같습니다. 메모리 접근 오류였다면 139(SIGSEGV)가 나옵니다.
3. 로그에 `Traceback`이나 예외 메시지가 없습니다.
4. SIGTERM을 보낸 쪽은 관찰 스크립트가 아닙니다. `run.txt`에 `프로그램이 스스로 끝났다`로 남았습니다. `run_case.sh`가 보냈다면 그 사실이 적힙니다.

### 3.2 추론: Watchdog 기준은 CPU_MAX_OCCUPY가 아니라 약 50%다

중단된 24회의 부하를 모아 보면 설정이 51이든 100이든 모두 50%를 막 넘은 지점이었습니다.

| 관찰 | 부하 | 결과 |
|---|---|---|
| `CPU_MAX_OCCUPY=50`에서 도달한 최댓값 | 50.00% | 중단되지 않음 |
| 중단된 실행 중 가장 낮은 값 (설정 100) | 50.32% | 중단 |
| 설정 80의 이번 실행 | 58.00% | 중단 |

따라서 Watchdog 기준은 50.00% 이상 50.32% 미만의 어느 값이고, "50% 초과"로 보는 것이 가장 단순합니다.
`CPU_MAX_OCCUPY`는 Watchdog 기준이 아니라 **작업이 스스로 올릴 수 있는 부하의 상한**으로 보입니다. 50보다 크게 잡으면 부하가 Watchdog 기준을 넘을 수 있습니다.

소스를 볼 수 없으므로 부하가 왜 단계마다 커지는지는 확인하지 못했습니다.

### 3.3 과점유 방지 정책(Watchdog)의 동작 원리

Watchdog(감시견)은 상태를 주기적으로 재고, 정해 둔 기준을 넘으면 사람을 기다리지 않고 미리 정한 조치를 하는 장치입니다.
로그 순서로 보면 이 프로그램은 부하를 재고(`Current Load`), 기준과 비교하고(`Threshold Violated`), SIGTERM을 보냅니다(`EMERGENCY ABORT`). SIGTERM은 SIGKILL과 달리 받는 쪽이 정리 작업을 할 수 있는 종료 요청입니다.
서비스 하나를 희생해 같은 서버의 다른 작업을 지키는 선택입니다.

### 3.4 CPU 과점유가 시스템을 느리게 만드는 원리

코어 하나는 한순간에 한 스레드만 실행합니다. 실행할 준비가 된 스레드가 코어보다 많으면 줄(실행 대기열)을 서고, 커널이 짧은 시간씩 번갈아 실행합니다.
한 프로세스가 CPU를 계속 요구하면 다른 작업은 할 일이 그대로인데도 **차례를 기다리는 시간**이 늘어납니다. 이것이 사용자가 느끼는 지연입니다.

이번 실행에서는 실제 지연이 관측되지 않았습니다. 1초 평균이 5.8% 이하라 다른 작업이 기다릴 일이 없었기 때문입니다.
그래서 원리는 [examples/cpu_contention.py](../examples/cpu_contention.py)로 따로 쟀습니다. 코어 하나에 측정 작업과 부하 프로세스를 함께 묶었습니다.

```text
$ python3 examples/cpu_contention.py 0
코어 0번 하나에 묶어서 측정 (같은 계산 6,000,000회)
걸린 시간  0.14초  CPU 시간 0.14초  대기 시간  0.01초  <- 부하 없음
걸린 시간  0.27초  CPU 시간 0.14초  대기 시간  0.14초  <- 부하 1개
걸린 시간  0.53초  CPU 시간 0.13초  대기 시간  0.40초  <- 부하 3개
걸린 시간  0.18초  CPU 시간 0.13초  대기 시간  0.05초  <- 부하 3개, nice=10
```

계산에 쓴 CPU 시간은 0.13~0.14초로 같습니다. 부하 3개와 나눠 쓰면 대기 시간이 0.40초 붙어 0.14초짜리 일이 0.53초가 됩니다.
부하 쪽의 우선순위를 낮추면(nice=10) 0.18초로 회복됩니다. 이 프로그램이 시작할 때 `Process priority lowered (nice=10)`을 하는 이유도 이것으로 설명됩니다.

## 4. Workaround & Verification (조치 및 검증)

### 4.1 조치

`CPU_MAX_OCCUPY`를 80에서 50으로 **낮췄습니다**. 시작 점검이 `WARNING: Recommend Under 50%`라고 알려 준 값입니다.

### 4.2 Before & After

두 실행은 같은 시각에 시작했고 관제 간격도 0.1초로 같습니다.

| 항목 | Before (`CPU_MAX_OCCUPY=80`) | After (`CPU_MAX_OCCUPY=50`) |
|---|---|---|
| 생존 시간 | 30.4초 | 179.7초 이상 (관찰을 끝내려고 중지) |
| 끝난 방식 | Watchdog이 중단 | `run_case.sh`가 관찰 종료 후 SIGTERM |
| 로그의 최대 부하 | 58.00% | 50.00% |
| `monitor.sh`의 최대 CPU (0.1초) | 58.4% | 50.3% |
| `WATCHDOG` 로그 | 있음 | 없음 |

After에서는 부하가 50%에 닿으면 스스로 내려갑니다.

```text
2026-12-23 10:03:08,327 [INFO] [CpuWorker] Peak reached (50.00%). Starting cooldown...
2026-12-23 10:03:45,535 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
2026-12-23 10:04:19,648 [INFO] [CpuWorker] Peak reached (50.00%). Starting cooldown...
2026-12-23 10:04:41,353 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
2026-12-23 10:05:18,562 [INFO] [CpuWorker] Peak reached (50.00%). Starting cooldown...
```

종료 코드는 둘 다 143입니다. Before는 Watchdog이, After는 관찰 스크립트가 SIGTERM을 보냈습니다. **종료 코드만으로는 구별되지 않고 로그를 함께 봐야 합니다.**

### 4.3 한도를 바꿔 가며 잰 결과

| `CPU_MAX_OCCUPY` | 실행 횟수 | Watchdog 중단 | 생존 시간 |
|---|---|---|---|
| 10 | 1 | 0 | 239.7초 이상 |
| 30 | 1 | 0 | 239.8초 이상 |
| 50 | 2 | 0 | 119.4초 이상, 179.7초 이상 |
| 51 | 5 | 5 | 27.1~39.5초 |
| 60 | 5 | 5 | 24.0~36.4초 |
| 80 | 9 | 9 | 24.0~42.6초 |
| 100 | 5 | 5 | 27.1~42.6초 |

50보다 크면 값을 더 올려도 오래 살지 않습니다. 생존 시간이 조금씩 다른 것은 단계마다 오르는 폭이 일정하지 않기 때문입니다.

### 4.4 왜 임시 조치이고, 근본 해결은 무엇인가

한도를 낮추면 중단은 피하지만 일을 덜 하게 만든 것입니다. 부하가 계속 커지는 원인은 남아 있고, 50%에서 쉬는 만큼 작업은 늦게 끝납니다.

1. **계산을 잘게 나눕니다.** 한 번에 몰아서 계산하지 않고 조금씩 나눠 쉬면 순간 부하가 낮아집니다.
2. **설정과 Watchdog 기준을 맞춥니다.** 80%를 허용하는 설정과 50%에서 끊는 감시가 함께 있으면 안 됩니다. 기준을 설정값에서 계산하거나, 51 이상을 시작 점검에서 거부합니다.
3. **단계를 둡니다.** 기준을 넘으면 경고하고 속도를 줄인 뒤, 그래도 넘을 때만 종료합니다. After의 cooldown 동작을 모든 설정에 적용하는 방법입니다.
4. **운영체제에서도 막습니다.** `docker run --cpus 0.5`처럼 cgroup 한도를 걸면 프로그램이 잘못돼도 다른 서비스가 쓸 CPU가 남습니다.
