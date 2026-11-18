x, y = 3.14159, 1234567.891
name = "Ada"
print(f"{x:.2f} {x:8.3f}| {y:,.2f} {y:e}")
print(f"[{name:<8}] [{name:>8}] [{name:^8}] [{name:*^9}]")
print(f"{42:05d} {42:x} {42:o} {42:b} {255:#x}")
print(f"{0.25:%} {0.25:.0%} {name!r} {name=}")
print(f"{'nested ' + str(len(name))}")
