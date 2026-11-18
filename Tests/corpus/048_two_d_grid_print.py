rows, cols = 3, 5
grid = [["." for _ in range(cols)] for _ in range(rows)]
grid[1][2] = "#"
grid[0][4] = "@"
for row in grid:
    print("".join(row))
print(sum(row.count(".") for row in grid))
