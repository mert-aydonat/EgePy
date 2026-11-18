a, b = 5, 7
print(a < b, a == b, a != b, not a, a and b, 0 or "x", None or 0)
print(1 < 2 < 3, 3 > 2 > 2, "abc" < "abd", [1, 2] < [1, 3])
print(bool(""), bool("0"), bool([]), bool([0]), bool(0.0))
x = 4
print("even" if x % 2 == 0 else "odd")
