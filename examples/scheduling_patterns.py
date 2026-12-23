"""스케줄링 기법 세 가지를 같은 작업으로 실제 돌려 재고, 프로그램 로그의 실행 순서를 정리한다.

1) 인자 없이 실행: 길이가 같은 작업 3개(작업마다 50ms짜리 5단계)를 FCFS, Round-Robin(2단계씩),
   Priority(C > B > A)로 실행해 평균 첫 응답, 평균 완료, 교체 횟수, 전체 소요를 잰다.
   여기서 나오는 수치는 이 예제의 값이며 제공 프로그램의 값이 아니다.
2) 로그 파일을 주면: 로그의 시각으로 실행 순서, 교체 횟수, 한 번에 이어서 한 단계 수와 교체 주기를 정리한다.

사용법: python3 examples/scheduling_patterns.py [로그파일 ...]
"""

import re
import sys
import time
from collections import deque
from datetime import datetime
from itertools import groupby

TASKS = ["A", "B", "C"]   # 도착 순서
STEPS = 5                 # 작업마다 단계 수
STEP_SEC = 0.05           # 한 단계의 길이

STAMP = r"^(\S+ \S+) \[INFO\] "
REGISTERED = re.compile(STAMP + r"\[Scheduler\] Registered Tasks: (.*)")
BEGIN = re.compile(STAMP + r"\[Scheduler\] Starting task execution")
END = re.compile(STAMP + r"\[Scheduler\] All tasks completed")
STEP = re.compile(STAMP + r"\[Thread-([A-Z])\] (?:Task Started|Calculating|Resumed|Task Completed)")


def work():
    """한 단계 분량의 계산. 정해진 길이만큼 CPU를 붙잡는다."""
    end = time.perf_counter() + STEP_SEC
    while time.perf_counter() < end:
        pass


def run(tasks, quantum):
    """줄 맨 앞 작업을 quantum 단계까지 실행하고, 남았으면 줄 맨 뒤로 보낸다.

    quantum이 STEPS와 같으면 한 번 잡은 작업을 끝까지 하므로 끼어들기가 없다.
    """
    queue, left = deque(tasks), {t: STEPS for t in tasks}
    order, first, done = [], {}, {}
    start = time.perf_counter()
    while queue:
        task = queue.popleft()
        first.setdefault(task, (time.perf_counter() - start) * 1000)
        for _ in range(min(quantum, left[task])):
            work()
            left[task] -= 1
            order.append(task)
        if left[task]:
            queue.append(task)
        else:
            done[task] = (time.perf_counter() - start) * 1000
    return "".join(order), first, done


def switches(order):
    return sum(a != b for a, b in zip(order, order[1:]))


def measure():
    rank = ["C", "B", "A"]   # 앞에 있을수록 급한 작업이라고 정한 예
    policies = {
        "FCFS": (TASKS, STEPS),                                      # 도착 순서대로, 끝까지
        "Round-Robin": (TASKS, 2),                                   # 도착 순서대로, 2단계씩 돌아가며
        "Priority": (sorted(TASKS, key=rank.index), STEPS),          # 급한 것부터, 끝까지
    }
    print(f"작업 {len(TASKS)}개, 작업마다 {STEPS}단계, 한 단계 {STEP_SEC * 1000:.0f}ms, 도착 순서 A B C")
    print("Round-Robin은 2단계씩, Priority는 C > B > A")
    for name, (tasks, quantum) in policies.items():
        order, first, done = run(tasks, quantum)
        print(
            f"{name:<12} {order}  교체 {switches(order)}회"
            f"  평균 첫 응답 {sum(first.values()) / len(first):.0f}ms"
            f"  평균 완료 {sum(done.values()) / len(done):.0f}ms"
            f"  전체 {max(done.values()):.0f}ms"
        )
        print(
            "             작업별 첫 응답/완료(ms)  "
            + "  ".join(f"{t} {first[t]:.0f}/{done[t]:.0f}" for t in TASKS)
        )


def parse_time(stamp):
    return datetime.strptime(stamp, "%Y-%m-%d %H:%M:%S,%f")


def read_log(path):
    """로그의 스케줄러 구간에서 (등록 순서, 단계별 (작업, 시각), 끝난 시각)을 꺼낸다."""
    registered, steps, running = [], [], False
    with open(path, encoding="utf-8") as f:
        for line in f:
            if m := REGISTERED.match(line):
                registered = re.findall(r"Thread-([A-Z])", m[2])
            elif BEGIN.match(line):
                running = True
            elif running and (m := STEP.match(line)):
                steps.append((m[2], parse_time(m[1])))
            elif running and (m := END.match(line)):
                return registered, steps, parse_time(m[1])
    return None


def describe(path):
    result = read_log(path)
    if not result or not result[1]:
        print(f"{path}\n  스케줄러 구간이 없다")
        return
    registered, steps, end = result
    order = "".join(task for task, _ in steps)
    # 같은 작업이 이어지는 구간 하나가 '한 차례'다. 다음 차례가 시작할 때까지를 교체 주기로 본다
    turns = [list(group) for _, group in groupby(steps, key=lambda s: s[0])]
    starts = [turn[0][1] for turn in turns] + [end]
    periods = [(b - a).total_seconds() * 1000 for a, b in zip(starts, starts[1:])]
    lengths = sorted({len(turn) for turn in turns})
    seen = list(dict.fromkeys(order))
    print(path)
    print(
        f"  {order}  교체 {switches(order)}회, 한 차례 {'~'.join(map(str, lengths))}단계"
        f"(평균 {sum(periods) / len(periods):.0f}ms)"
    )
    print(
        f"  중간에 끊긴 작업 {'있음' if len(turns) > len(seen) else '없음'}, "
        f"등록 순서 {''.join(registered)}, 실행 시작 순서 {''.join(seen)}"
    )


if __name__ == "__main__":
    if len(sys.argv) > 1:
        for log in sys.argv[1:]:
            describe(log)
    else:
        measure()
