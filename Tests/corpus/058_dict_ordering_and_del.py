d = {}
for k in "zyxw":
    d[k] = ord(k)
del d["y"]
d["y"] = 0
print(d, list(d))
print(max(d, key=d.get), min(d.values()))
