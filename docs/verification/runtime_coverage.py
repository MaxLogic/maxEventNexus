"""Count linked EventNexus lines and x86-64 jump outcomes. See runtime-coverage.md."""
from collections import Counter
import re
import sys


def read_trace(trace):
    """Use only the main ELF. Library instruction offsets can overlap its addresses."""
    main = None
    active = False
    executed, taken = Counter(), Counter()
    headers = set()
    for row in trace:
        if row.startswith(("ob=", "cob=")):
            number, _, path = row.strip().partition(" ")
            obj = number.split("=")[1]
            if path.endswith("/MaxEventNexusTests"):
                main = obj
            if row.startswith("ob="):
                active = obj == main
        elif row.startswith(("positions:", "events:", "totals:")):
            headers.add(row.strip() if not row.startswith("totals:") else "totals:")
        elif active and row.startswith("jcnd="):
            count, total = map(int, row.split()[0][5:].split("/"))
            address = int(next(trace).strip(), 16)
            if not 0 <= count <= total:
                raise ValueError("Invalid jump counts")
            taken[address] += count
        elif active and row.startswith(("calls=", "jump=")):
            next(trace)  # inclusive callee cost or jump metadata, not instruction fetches
        elif active and row.startswith("0x"):
            address, cost = row.split()
            executed[int(address, 16)] += int(cost)
    if headers != {"positions: instr", "events: Ir", "totals:"} or not taken:
        raise ValueError("Expected complete uncompressed instruction and jump data for MaxEventNexusTests")
    return executed, taken


def measure(disassembly, trace):
    executed, taken = read_trace(trace)
    lines, branches = {}, {}
    location = None
    for row in disassembly:
        if not row.startswith(" "):
            source = re.fullmatch(r"\./(maxLogic\.EventNexus[\w.]*\.pas):([1-9]\d*)(?: \(discriminator \d+\))?", row.strip())
            location = (source[1], int(source[2])) if source else None
            continue
        if not location:
            continue
        instruction = re.match(r"\s+([0-9a-f]+):\s+(\w+)", row)
        if not instruction:
            continue
        pc = int(instruction[1], 16)
        hits = executed[pc]
        lines[location] = lines.get(location, False) or hits > 0
        op = instruction[2]
        if op.startswith("j") and not op.startswith("jmp"):
            if taken[pc] > hits:
                raise ValueError(f"Too many jumps at {pc:x}")
            branches[(*location, pc)] = (taken[pc] > 0, hits > taken[pc])
    if not any(lines.values()) or not any(hit for hit, _ in branches.values()):
        raise ValueError("No matching runtime instructions and jumps")
    return lines, branches


def report(lines, branches):
    units = sorted({unit for unit, _ in lines})
    print("unit lines_hit lines_total outcomes_hit outcomes_total")
    for name in units + ["total"]:
        flags = [hit for (unit, _), hit in lines.items() if name in (unit, "total")]
        edges = [hit for (unit, _, _), pair in branches.items() if name in (unit, "total") for hit in pair]
        print(name, sum(flags), len(flags), sum(edges), len(edges))
    for (unit, line), hit in sorted(lines.items()):
        if not hit:
            print(f"miss {unit}:{line}")
    for (unit, line, pc), (jump, fall) in sorted(branches.items()):
        if not (jump and fall):
            print(f"partial {unit}:{line} {pc:x} taken={jump} fallthrough={fall}")


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as code, open(sys.argv[2], encoding="utf-8") as data:
        report(*measure(code, data))
