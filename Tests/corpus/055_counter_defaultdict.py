from collections import Counter, defaultdict
c = Counter("abracadabra")
print(c.most_common(3), c["a"], c["z"])
groups = defaultdict(list)
for w in ["apple", "avocado", "banana", "blueberry", "cherry"]:
    groups[w[0]].append(w)
print(dict(groups))
