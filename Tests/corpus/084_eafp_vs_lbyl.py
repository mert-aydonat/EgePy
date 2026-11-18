d = {"x": 1}
print(d["x"] if "x" in d else "none")
try:
    print(d["y"])
except KeyError:
    print("no y")
values = ["3", "a", "7"]
ok = []
for v in values:
    try:
        ok.append(int(v))
    except ValueError:
        pass
print(ok)
