def add(a, b): return a + b
def mul(a, b): return a * b
ops = {"+": add, "*": mul, "-": lambda a, b: a - b}
for sym in "+*-":
    print(6, sym, 3, "=", ops[sym](6, 3))
print(max([3, 9, 2], key=lambda v: -v))
