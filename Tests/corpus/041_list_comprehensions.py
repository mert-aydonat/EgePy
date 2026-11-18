sq = [x * x for x in range(10)]
ev = [x for x in sq if x % 2 == 0]
grid = [[r * 3 + c for c in range(3)] for r in range(3)]
flat = [v for row in grid for v in row]
print(sq, ev, grid, flat, sep="\n")
print([("even" if x % 2 == 0 else "odd") for x in range(4)])
