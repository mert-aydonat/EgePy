def key(x):
    return x["age"]
people = [{"age": 3}, {"name": "x"}]
print(sorted(people, key=key))
