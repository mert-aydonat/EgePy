a = [3, 1, 4]
a.append(1); a.insert(0, 9); a.extend([5, 9])
print(a)
print(a.pop(), a.pop(0), a)
a.remove(1)
print(a, a.index(4), a.count(9))
a.reverse(); print(a)
a.sort(); print(a)
a.clear(); print(a, len(a))
