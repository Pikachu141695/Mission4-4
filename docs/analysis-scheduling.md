# [Analysis] 로그 패턴 분석을 통한 스케줄링 알고리즘 추론

**결론:** 이 보고서의 실행 환경(`ubuntu:24.04` 컨테이너)에서 관찰된 패턴은 **FCFS(먼저 온 순서대로, 비선점)** 와 일치합니다.
다만 도구를 미리 설치한 다른 이미지의 컨테이너에서는 시작 순서가 B, C, A였습니다(4절). 그래서 이 결론은 이 환경의 로그에 대한 것입니다.

## 1. 로그 관찰 개요

세 설정이 모두 권장 범위이면 프로그램은 `Healthy System Monitoring`을 고르고, 작업 세 개(`Thread-A`, `Thread-B`, `Thread-C`)를 등록해 실행합니다.
작업마다 20%씩 다섯 단계이고, 한 단계는 약 50ms입니다. 이 로그의 순서와 시각으로 스케줄링 기법을 거꾸로 추론했습니다.

여기서 스케줄러는 커널의 CPU 스케줄러가 아니라 **프로그램 안에서 작업 순서를 정하는 부분**입니다.
작업 이름은 `Thread-`로 시작하지만, 이 구간 내내 `monitor.sh`에 찍힌 프로세스의 스레드는 1개였습니다. 아래 `monitor.sh` 줄은 시각, PID, `CPU`, `THREADS` 칸만 잘라 옮긴 것입니다.

```text
2026-12-23 10:02:46,860 [INFO] [Scheduler] Starting task execution...
2026-12-23 10:02:47,616 [INFO] [Scheduler] All tasks completed.
10:02:46.862] PID:956 CPU:0.6% THREADS:1
10:02:47.262] PID:956 CPU:0.5% THREADS:1
10:02:47.562] PID:956 CPU:0.5% THREADS:1
10:02:47.662] PID:956 CPU:12.2% THREADS:3
```

마지막 줄의 `THREADS:3`은 작업이 모두 끝난 뒤(47.616) `CpuWorker`와 `MemoryWorker`가 시작된 모습입니다.

## 2. 증거 자료

### 2.1 이 환경의 로그

```text
2026-12-23 10:02:46,804 [INFO] [Scheduler] Registered Tasks: ['Thread-A', 'Thread-B', 'Thread-C']
2026-12-23 10:02:46,804 [INFO] [Scheduler] Starting task execution...
2026-12-23 10:02:46,804 [INFO] [Thread-A] Task Started. Calculating... (20%)
2026-12-23 10:02:46,855 [INFO] [Thread-A] Calculating... (40%)
2026-12-23 10:02:46,905 [INFO] [Thread-A] Calculating... (60%)
2026-12-23 10:02:46,955 [INFO] [Thread-A] Calculating... (80%)
2026-12-23 10:02:47,006 [INFO] [Thread-A] Task Completed. (100%)
2026-12-23 10:02:47,056 [INFO] [Thread-B] Task Started. Calculating... (20%)
2026-12-23 10:02:47,106 [INFO] [Thread-B] Calculating... (40%)
2026-12-23 10:02:47,157 [INFO] [Thread-B] Calculating... (60%)
2026-12-23 10:02:47,207 [INFO] [Thread-B] Calculating... (80%)
2026-12-23 10:02:47,258 [INFO] [Thread-B] Task Completed. (100%)
2026-12-23 10:02:47,308 [INFO] [Thread-C] Task Started. Calculating... (20%)
2026-12-23 10:02:47,358 [INFO] [Thread-C] Calculating... (40%)
2026-12-23 10:02:47,409 [INFO] [Thread-C] Calculating... (60%)
2026-12-23 10:02:47,459 [INFO] [Thread-C] Calculating... (80%)
2026-12-23 10:02:47,509 [INFO] [Thread-C] Task Completed. (100%)
2026-12-23 10:02:47,560 [INFO] [Scheduler] All tasks completed.
```

### 2.2 실행 순서와 교체 주기

| 순서 | 작업 | 시작 | 완료 | 연속으로 실행한 단계 |
|---|---|---|---|---|
| 1 | Thread-A | 46,804 | 47,006 | 5단계 (20%에서 100%까지) |
| 2 | Thread-B | 47,056 | 47,258 | 5단계 |
| 3 | Thread-C | 47,308 | 47,509 | 5단계 |

- 순서를 글자로 줄이면 `AAAAABBBBBCCCCC`입니다. 교체는 2번뿐이고, 교체 주기는 약 252ms(한 작업이 끝날 때까지)입니다.
- `ubuntu:24.04` 컨테이너에서 순서를 기록한 54회가 모두 이 순서였습니다. ([order-runs.txt](../evidence/scheduling/order-runs.txt))

## 3. 패턴 분석 및 결론

기법마다 로그가 어떻게 찍혀야 하는지 먼저 정하고 실제와 비교했습니다.

| 기법 | 예상되는 로그 | 실제와 비교 |
|---|---|---|
| Round-Robin | 끝나기 전에 다른 작업이 끼어든다. `AABBCC...`처럼 교대로 나오고, 끊긴 작업이 나중에 이어서 실행된다 | 불일치. A가 100%가 된 뒤에야 B가 시작했고, 끊겼다가 이어지는 작업이 없다 |
| Priority | 우선순위가 높은 작업부터 나온다. 우선순위가 등록 순서와 다르면 순서가 뒤바뀐다 | 근거 없음. 로그에 우선순위 값이 없고 실행 순서가 등록 순서와 같다 |
| FCFS | 등록 순서대로 하나씩 끝까지 실행한다 | **일치.** 등록 순서 `['Thread-A', 'Thread-B', 'Thread-C']`와 실행 순서가 같다 |

**최종 결론: FCFS로 추론합니다.** 끼어들기가 없으므로 비선점이고, 순서는 등록 순서 그대로입니다.

이 로그만으로는 "우선순위가 A > B > C인 Priority"를 완전히 배제할 수 없습니다. 두 기법의 로그가 똑같이 나오기 때문입니다.
그래도 FCFS로 본 이유는, FCFS는 **등록 순서 하나로** 실행 순서가 설명되지만 Priority는 로그에 없는 우선순위 값을 따로 가정해야 하기 때문입니다.

## 4. 다른 이미지에서의 관찰

같은 시각(10:06:48)에 두 이미지의 컨테이너에서 실행한 프로그램 로그입니다. 등록 순서는 둘 다 A, B, C입니다.

```text
$ grep -E 'Registered|Task Started' evidence/scheduling/this-env.log
2026-12-23 10:06:48,027 [INFO] [Scheduler] Registered Tasks: ['Thread-A', 'Thread-B', 'Thread-C']
2026-12-23 10:06:48,027 [INFO] [Thread-A] Task Started. Calculating... (20%)
2026-12-23 10:06:48,279 [INFO] [Thread-B] Task Started. Calculating... (20%)
2026-12-23 10:06:48,531 [INFO] [Thread-C] Task Started. Calculating... (20%)
$ grep -E 'Registered|Task Started' evidence/scheduling/other-image.log
2026-12-23 10:06:48,445 [INFO] [Scheduler] Registered Tasks: ['Thread-A', 'Thread-B', 'Thread-C']
2026-12-23 10:06:48,445 [INFO] [Thread-B] Task Started. Calculating... (20%)
2026-12-23 10:06:48,697 [INFO] [Thread-C] Task Started. Calculating... (20%)
2026-12-23 10:06:48,949 [INFO] [Thread-A] Task Started. Calculating... (20%)
```

[examples/scheduling_patterns.py](../examples/scheduling_patterns.py)에 두 로그를 넣어 순서와 교체 주기를 정리한 결과입니다.

```text
$ python3 examples/scheduling_patterns.py evidence/scheduling/this-env.log evidence/scheduling/other-image.log
evidence/scheduling/this-env.log
  AAAAABBBBBCCCCC  교체 2회, 한 차례 5단계(평균 252ms)
  중간에 끊긴 작업 없음, 등록 순서 ABC, 실행 시작 순서 ABC
evidence/scheduling/other-image.log
  BBBBBCCCCCAAAAA  교체 2회, 한 차례 5단계(평균 252ms)
  중간에 끊긴 작업 없음, 등록 순서 ABC, 실행 시작 순서 BCA
```

- **같은 점:** 두 환경 모두 한 작업을 끝까지 하고 넘어갑니다. 끼어들기가 없습니다(비선점).
- **다른 점:** 시작 순서입니다. 도구를 미리 설치한 이미지에서 기록한 14회는 모두 B, C, A였습니다([order-runs.txt](../evidence/scheduling/order-runs.txt)).
- 프로그램이 이 순서를 어떤 규칙으로 정하는지는 내부를 분석하지 않아 알 수 없습니다. 컴퓨터가 다르면 순서나 방식이 다르게 나올 수 있으므로, "프로그램은 항상 등록 순서로 실행한다"고는 말할 수 없습니다.

## 5. 장단점 및 적합한 아키텍처

**아래 수치는 제공 프로그램이 아니라 예제 프로그램의 값입니다.** 같은 조건에서 세 기법을 비교하려고, 길이가 같은 작업 3개(50ms × 5단계)를 [examples/scheduling_patterns.py](../examples/scheduling_patterns.py)가 `ubuntu:24.04` 컨테이너에서 실제로 실행해 잰 것입니다.

```text
$ python3 examples/scheduling_patterns.py
작업 3개, 작업마다 5단계, 한 단계 50ms, 도착 순서 A B C
Round-Robin은 2단계씩, Priority는 C > B > A
FCFS         AAAAABBBBBCCCCC  교체 2회  평균 첫 응답 250ms  평균 완료 500ms  전체 750ms
             작업별 첫 응답/완료(ms)  A 0/250  B 250/500  C 500/750
Round-Robin  AABBCCAABBCCABC  교체 8회  평균 첫 응답 100ms  평균 완료 700ms  전체 750ms
             작업별 첫 응답/완료(ms)  A 0/650  B 100/700  C 200/750
Priority     CCCCCBBBBBAAAAA  교체 2회  평균 첫 응답 250ms  평균 완료 500ms  전체 750ms
             작업별 첫 응답/완료(ms)  A 500/750  B 250/500  C 0/250
```

첫 응답은 도착해서 처음 실행되기까지 기다린 시간, 완료는 도착해서 끝나기까지 걸린 시간입니다.

- **Round-Robin과 FCFS:** 첫 응답은 250ms에서 100ms로 빨라지고, 평균 완료는 500ms에서 700ms로 늦어집니다. 모두 조금씩 진행하다가 마지막에 몰려 끝나기 때문입니다.
- **Priority:** 작업 길이가 같으면 평균은 FCFS와 같고 **누가 먼저인지만** 바뀝니다. 급한 C는 500ms 대신 0ms에 시작하고, A는 그만큼 밀립니다.
- **전체 소요:** 예제는 작업을 바꾸는 데 시간이 거의 들지 않아 셋 다 750ms입니다. 실제 CPU 스케줄러는 바꿀 때마다 실행 상태를 저장하고 되살리며 캐시도 다시 채워야 해서, 교체가 많을수록 전체가 늦어집니다.

| 기법 | 장점 | 단점 | 어울리는 서비스 |
|---|---|---|---|
| FCFS (비선점) | 단순하다. 교체가 가장 적다. 순서를 예측할 수 있다 | 긴 작업이 앞에 있으면 뒤가 모두 기다린다(호위 효과) | 처리량이 중요한 배치 서버: 야간 정산, 로그 변환, 메시지 큐 소비자 |
| Round-Robin (선점) | 모두에게 빨리 첫 응답을 준다. 한 작업이 독점하지 못한다 | 교체 비용이 든다. 할당량이 너무 짧으면 교체만 하고, 너무 길면 FCFS와 같아진다 | 응답 시간이 중요한 서비스: 웹 서버, 여러 사용자가 쓰는 대화형 서버 |
| Priority | 급한 일을 먼저 처리한다 | 낮은 우선순위가 계속 밀릴 수 있다(기아). 오래 기다린 작업의 순위를 올리는 에이징이 필요하다 | 급한 일이 정해진 서비스: 장애 알림, 결제 승인. 늦으면 안 되는 제어 작업은 실행 중인 일을 끊는 선점형을 쓴다 |

**이 프로그램에 적용해 보면:** 작업 세 개의 길이가 같고, 시나리오 이름(`Healthy System Monitoring`)으로 보아 사용자가 응답을 기다리지 않는 점검 작업이므로 FCFS로 충분합니다.
같은 방식으로 웹 요청을 처리한다면 긴 요청 하나가 뒤의 요청을 모두 막으므로 Round-Robin이 낫습니다.

## 6. 추론의 한계

- 작업 세 개의 길이가 모두 같아, 짧은 작업을 먼저 하는 SJF(Shortest Job First)는 이 로그로 가려낼 수 없습니다.
- 작업이 한꺼번에 등록됩니다. 실행 도중 새 작업이 들어올 때의 동작은 보지 못했습니다.
- 소스를 볼 수 없으므로 "FCFS로 구현됐다"가 아니라 "이 환경에서 관찰한 로그가 FCFS와 일치한다"까지만 말할 수 있습니다.
- 다른 이미지에서는 시작 순서가 달랐습니다(4절). 다른 환경의 로그는 3절의 표로 다시 판단해야 합니다.
