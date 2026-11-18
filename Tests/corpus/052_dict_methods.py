d = {"a": 1, "b": 2}
d["c"] = 3
print(d, len(d), "a" in d, d.get("z"), d.get("z", 0))
print(list(d.keys()), list(d.values()), list(d.items()))
d.setdefault("d", 4); d.update({"a": 10})
print(d, d.pop("b"), d)
print({k: v for k, v in d.items() if v > 3})
