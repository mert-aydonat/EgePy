point = (3, 4)
x, y = point
first, *middle, last = [1, 2, 3, 4, 5]
print(x, y, first, middle, last)
a, b = 1, 2
a, b = b, a
print(a, b)
for (i, j), k in [((1, 2), 3), ((4, 5), 6)]:
    print(i + j + k, end=" ")
print()
