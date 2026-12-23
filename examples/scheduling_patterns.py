"""로그에 찍힌 작업 순서를 스케줄링 기법별 예상 순서와 비교한다.

기법마다 "이 기법이라면 로그가 이렇게 찍혀야 한다"를 먼저 계산해 두고, 실제 로그가 어느 것과 같은지 본다.
로그의 시각으로 첫 응답(시작까지 기다린 시간)과 완료 시각도 잰다.

사용법: python3 examples/scheduling_patterns.py <console.log> [console.log ...]
"""

import re
import sys
from collections import defaultdict, deque
from datetime import datetime

TASKS = ["A", "B", "C"]   # 로그의 "Registered Tasks: ['Thread-A', 'Thread-B', 'Thread-C']" 순서
STEPS = 5                 # 작업마다 20% -> 100% 다섯 단계
STAMP = r"^(\S+ \S+) \[INFO\] "
BEGIN = re.compile(STAMP + r"\[Scheduler\] Starting task execution")
# "Preempted. Progress saved" 줄은 일을 한 단계가 아니라 차례를 내놓은 기록이라 순서에 넣지 않는다
STEP = re.compile(STAMP + r"\[Thread-([A-Z])\] (?:Task Started|Calculating|Resumed|Task Completed)")


def fcfs(tasks):
    """먼저 온 것부터 하나를 끝까지 하고 다음으로 넘어간다."""
    return [t for t in tasks for _ in range(STEPS)]


def round_robin(tasks, quantum):
    """정해진 몫(quantum)만큼 하고, 남았으면 줄 맨 뒤로 간다."""
    queue, left, out = deque(tasks), {t: STEPS for t in tasks}, []
    while queue:
        t = queue.popleft()
        run = min(quantum, left[t])
        out += [t] * run
        left[t] -= run
        if left[t]:
            queue.append(t)
    return out


def priority(tasks, rank):
    """등록 순서와 상관없이 우선순위가 높은 것부터 하나씩 끝까지 한다(비선점)."""
    return fcfs(sorted(tasks, key=rank.index))


def switches(seq):
    return sum(a != b for a, b in zip(seq, seq[1:]))


def ms(stamp, begin):
    fmt = "%Y-%m-%d %H:%M:%S,%f"
    return (datetime.strptime(stamp, fmt) - datetime.strptime(begin, fmt)).total_seconds() * 1000


def observed(path):
    """로그 하나에서 (순서, 평균 첫 응답, 평균 완료)를 꺼낸다."""
    begin, seq, first, done = None, [], {}, {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            if m := BEGIN.match(line):
                begin = m[1]
            elif begin and (m := STEP.match(line)):
                seq.append(m[2])
                first.setdefault(m[2], ms(m[1], begin))
                done[m[2]] = ms(m[1], begin)
    if not seq:
        return None
    return "".join(seq), sum(first.values()) / len(first), sum(done.values()) / len(done)


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    expected = {
        "FCFS": fcfs(TASKS),
        "Round-Robin (2단계씩)": round_robin(TASKS, 2),
        "Priority (B > C > A)": priority(TASKS, ["B", "C", "A"]),
    }
    print("기법별 예상 (등록 순서 A, B, C)")
    for name, seq in expected.items():
        print(f"  {''.join(seq)}  교체 {switches(seq)}회  {name}")

    groups = defaultdict(list)
    for path in sys.argv[1:]:
        if result := observed(path):
            groups[result[0]].append(result[1:])
    print(f"실제 로그 {sum(map(len, groups.values()))}개")
    for seq, times in sorted(groups.items(), key=lambda g: -len(g[1])):
        same = [name for name, want in expected.items() if "".join(want) == seq]
        response, finish = (sum(col) / len(times) for col in zip(*times))
        print(
            f"  {seq}  {len(times)}개  일치: {', '.join(same) or '없음'}"
            f"  평균 첫 응답 {response:.0f}ms  평균 완료 {finish:.0f}ms"
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
