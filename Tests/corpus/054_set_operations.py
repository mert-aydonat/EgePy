a = {1, 2, 3, 4}
b = {3, 4, 5}
print(sorted(a | b), sorted(a & b), sorted(a - b), sorted(a ^ b))
print(a <= {1, 2, 3, 4, 5}, 2 in a, len(a))
a.add(9); a.discard(1)
print(sorted(a))
print(sorted(set("mississippi")))
