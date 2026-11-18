a = [1, [2, 3]]
b = a
c = a[:]
import copy
d = copy.deepcopy(a)
a[0] = 100
a[1].append(4)
print(a, b, c, d)
print(a is b, a is c, a == b, c == [1, [2, 3, 4]])
