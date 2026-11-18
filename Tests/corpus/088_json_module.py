import json
data = {"name": "EgePy", "version": [0, 6], "ok": True, "none": None}
with open("data.json", "w") as f:
    json.dump(data, f, indent=2, sort_keys=True)
with open("data.json") as f:
    print(f.read())
print(json.loads('{"a": [1, 2.5, "x"]}'))
